// =============================================================================
//  Mugen Visualizer — interface gráfica para macOS (Cocoa + Metal)
//  Made by Mugen — versão 0.0.14
//
//  Estrutura:
//    MacVisualView (C++, IPlugView do VST3)
//      └── MugenVis019MainView (NSView)
//            ├── MTKView  ← desenhado pela GPU pelo MugenVis019Renderer
//            ├── etiqueta de informação (cena / BPM / sem sinal)
//            └── painel de controlos (menus, caixas, sliders, botão Palco)
//
//            ├── faixa de cena "‹ 3 · Órbita ›" (canto inferior esquerdo)
//            └── MugenVis019Gallery (galeria de cenas, abre com Tab)
//                  └── 5 × MugenVis019SceneTile (pré-visualização ao vivo)
//
//    MugenVis019Stage (janela "Palco")
//      └── MugenVis019StageView (MTKView) ← o seu próprio renderer
//          Só visuais; F ou duplo-clique = ecrã inteiro; Esc sai.
//
//    MugenVis019GPU: shaders e pipelines compilados UMA vez por placa
//    gráfica e partilhados por todas as vistas (editor, Palco, galeria).
//
//  Os nomes das classes Objective-C têm o prefixo "MugenVis019" (muda a cada
//  versão) para nunca colidirem com outra versão ou outro plugin carregado.
//  Compilado com ARC (-fobjc-arc).
// =============================================================================
#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>

#include "ui/visualview.h"
#include "plugin.h"
#include "params.h"
#include "version.h"
#include "shader_source.h"
#include "presets.h"
#include "imagepalette.h"
#include "geometry.h"
#include "randomizer.h"

#include "public.sdk/source/vst/vsteditcontroller.h"

#include <algorithm>
#include <atomic>
#include <climits>
#include <cmath>
#include <cstring>
#include <fstream>
#include <sstream>
#include <string>

#if !__has_feature(objc_arc)
#error "visualview_mac.mm tem de ser compilado com -fobjc-arc"
#endif

using Mugen::MugenVisualizer;
using Mugen::ParamId;
using Mugen::ParamKind;
using Mugen::ParamSpec;
using Mugen::VisualFrame;

// Índices do array de uniforms (iguais aos de resource/visuals.metal)
enum UniformIndex
{
	kUTime = 0, kUDt, kUWidth, kUHeight,
	kURms, kUPeak, kULow, kUMid,
	kUHigh, kUCentroid, kUFlux, kUBeat,
	kUScene, kUPalette, kUSymmetry, kUFeedback,
	kUZoom, kURotation, kUWarp, kUGlitch,
	kUBeatReact, kUHue, kUBrightness, kUStereo,
	kUBeatCount, kUBassPhase, kUActive, kUAccentSeed,
	kUAccentPulse, kUSpin, kUSafe, kULens,
	kULensAmount, kUGrain, kUFrame, kUSceneB,
	kUSceneMix, kUPaletteB, kUPaletteMix, kUInkCount,
	kUImgAspect, kUImgMode, kUHasImage, kUImageWeight, kUImgAngle,
	kUImgZoom, kUImgTint, kULineStyle, kUTilt,
	kUCalm,
	kUPerc, kUHats, kUMelody, kUAir,                      // 0.0.15: elementos do som (50..53)
	kUBloom,                                               // 0.0.11
	kUPerformance,                                         // 0.0.12: 0 Eco · 1 Equilibrado · 2 Máximo
	kUImgSpeed, kUImgScale, kUImgDetail, kUImgFlow,        // 0.0.14: imagem líquida
	kUImgContrast, kUImgMix, kUImgMirror, kUImgTime,
	kUDracoFormA, kUDracoFormB, kUDracoMix, kUPercSeed,    // 0.0.15: Draco (formas) + semente da percussão
	kUAstraDensity, kUAstraChroma, kUAstraSpeed, kUAstraTravel, // 0.0.15: Astra
	kURoll,                                                // 0.0.16: ângulo de rolar (integrado; a Rotação é a velocidade)
	kUSymmetryB, kUSymmetryMix,                            // 0.0.18: simetria de destino e progresso da mudança
	kUImgModeB,                                            // 0.0.18: efeito de imagem de destino (transição)
	kUCount = 76
};
static_assert (kUPerc == 50 && kUDracoFormA == 64 && kUAstraTravel == 71 && kURoll == 72, "os índices têm de bater certo com visuals.metal");

constexpr int kLensDoubleExposure = 4; // índice de "Dupla exposição" em kLensNames

constexpr int kNumRipples = 8;

static NSColor* MVColor (CGFloat r, CGFloat g, CGFloat b, CGFloat a = 1.0)
{
	return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:a];
}

static NSString* MVString (const char* utf8)
{
	return utf8 ? [NSString stringWithUTF8String:utf8] : @"";
}

// 0.0.15: a cena tem uma secção própria no painel? (devolve a cena ou -1)
static int MVSectionSceneFor (int scene)
{
	for (int i = 0; i < (int)Mugen::kNumParams; ++i)
		if (Mugen::paramSceneOwner ((ParamId)i) == scene)
			return scene;
	return -1;
}

// =============================================================================
#pragma mark - Imagens: arrastar, colar, escolher ficheiro
// =============================================================================
constexpr size_t kMaxImageSide = 3840; // a imagem guardada no projeto tem no máximo 4K

// Vai buscar a imagem com mais píxeis (as NSImage podem ter várias versões)
static CGImageRef MVBestCGImage (NSImage* image)
{
	CGImageRef best = nullptr;
	NSInteger bestPixels = 0;
	for (NSImageRep* rep in image.representations)
	{
		if (![rep isKindOfClass:[NSBitmapImageRep class]])
			continue;
		NSBitmapImageRep* bmp = (NSBitmapImageRep*)rep;
		const NSInteger px = bmp.pixelsWide * bmp.pixelsHigh;
		if (px > bestPixels && bmp.CGImage)
		{
			bestPixels = px;
			best = bmp.CGImage;
		}
	}
	if (best)
		return best;
	// imagens vetoriais (PDF, SVG): desenhar ao dobro do tamanho
	NSRect r = NSMakeRect (0, 0, image.size.width * 2.0, image.size.height * 2.0);
	return [image CGImageForProposedRect:&r context:nil hints:nil];
}

// Desenha a imagem num bitmap RGBA de w×h (fundo preto se opaque)
static CGImageRef MVRedraw (CGImageRef src, size_t w, size_t h, bool opaque, std::vector<uint8_t>* pixelsOut)
{
	CGColorSpaceRef cs = CGColorSpaceCreateWithName (kCGColorSpaceSRGB);
	CGContextRef ctx = CGBitmapContextCreate (nullptr, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
	CGColorSpaceRelease (cs);
	if (!ctx)
		return nullptr;
	if (opaque)
	{
		CGContextSetRGBFillColor (ctx, 0, 0, 0, 1);
		CGContextFillRect (ctx, CGRectMake (0, 0, w, h));
	}
	CGContextSetInterpolationQuality (ctx, kCGInterpolationHigh);
	CGContextDrawImage (ctx, CGRectMake (0, 0, w, h), src);
	if (pixelsOut)
	{
		const uint8_t* data = (const uint8_t*)CGBitmapContextGetData (ctx);
		if (data)
			pixelsOut->assign (data, data + w * h * 4);
	}
	CGImageRef out = CGBitmapContextCreateImage (ctx);
	CGContextRelease (ctx);
	return out;
}

// Lê uma imagem do clipboard ou de um arrastar (ficheiro primeiro: tem mais resolução)
static NSImage* MVImageFromPasteboard (NSPasteboard* pb)
{
	if (!pb)
		return nil;
	NSArray* urls = [pb readObjectsForClasses:@[ [NSURL class] ]
	                                  options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES}];
	for (NSURL* url in urls)
	{
		NSImage* img = [[NSImage alloc] initWithContentsOfURL:url];
		if (img && img.isValid)
			return img;
	}
	if ([NSImage canInitWithPasteboard:pb])
	{
		NSImage* img = [[NSImage alloc] initWithPasteboard:pb];
		if (img && img.isValid)
			return img;
	}
	return nil;
}

// Tira as 4 cores principais e põe-nas na paleta Personalizada
static bool MVApplyPaletteFrom (MugenVisualizer* plugin, CGImageRef cg)
{
	std::vector<uint8_t> small;
	CGImageRef tiny = MVRedraw (cg, 64, 64, false, &small);
	if (tiny)
		CGImageRelease (tiny);
	uint32_t colors[Mugen::kNumCustomColors];
	if (small.empty () || !Mugen::extractPalette (small.data (), 64, 64, colors))
		return false;
	for (int k = 0; k < Mugen::kNumCustomColors; ++k)
		plugin->uiSetCustomColor (k, colors[k]);
	const double custom = Mugen::indexToNorm (Mugen::kPaletteCustom, Mugen::kNumPalettes);
	if (Mugen::normToIndex (plugin->uiParam (Mugen::kParamPalette), Mugen::kNumPalettes) != Mugen::kPaletteCustom)
	{
		plugin->uiBeginEdit (Mugen::kParamPalette);
		plugin->uiPerformEdit (Mugen::kParamPalette, custom);
		plugin->uiEndEdit (Mugen::kParamPalette);
	}
	return true;
}

// Reduz a 4K no máximo, guarda como JPEG no projeto, tira as cores e muda
// para a cena Imagem. Devolve a mensagem para mostrar.
static NSString* MVIngestImage (MugenVisualizer* plugin, NSImage* image)
{
	if (!plugin || !image)
		return @"Não encontrei nenhuma imagem";
	CGImageRef src = MVBestCGImage (image);
	if (!src)
		return @"Não foi possível ler essa imagem";

	const size_t sw = CGImageGetWidth (src);
	const size_t sh = CGImageGetHeight (src);
	if (sw < 2 || sh < 2)
		return @"Essa imagem é demasiado pequena";
	const double scale = std::min (1.0, (double)kMaxImageSide / (double)std::max (sw, sh));
	const size_t w = std::max<size_t> (2, (size_t)std::lround (sw * scale));
	const size_t h = std::max<size_t> (2, (size_t)std::lround (sh * scale));

	CGImageRef flat = MVRedraw (src, w, h, true, nullptr);
	if (!flat)
		return @"Sem memória para essa imagem";
	NSBitmapImageRep* rep = [[NSBitmapImageRep alloc] initWithCGImage:flat];
	NSData* jpeg = [rep representationUsingType:NSBitmapImageFileTypeJPEG
	                                 properties:@{NSImageCompressionFactor : @0.92}];
	CGImageRelease (flat);
	if (!jpeg || jpeg.length == 0 || jpeg.length > MugenVisualizer::kMaxImageBytes)
		return @"Não foi possível guardar essa imagem";

	const uint8_t* bytes = (const uint8_t*)jpeg.bytes;
	plugin->uiSetImage (std::vector<uint8_t> (bytes, bytes + jpeg.length), (int)w, (int)h);
	MVApplyPaletteFrom (plugin, src);
	plugin->uiSetSceneMorph (Mugen::kSceneImage);
	return [NSString stringWithFormat:@"Imagem %zu×%zu carregada · cores na paleta Personalizada", w, h];
}

// =============================================================================
#pragma mark - GPU partilhada (shaders compilados uma só vez)
// =============================================================================
// Todas as vistas usam este formato de cor (ver MVConfigureMetalView)
static const MTLPixelFormat kMVViewPixelFormat = MTLPixelFormatBGRA8Unorm;

@interface MugenVis019GPU : NSObject
+ (MugenVis019GPU*)sharedForDevice:(id<MTLDevice>)device;
@property (nonatomic, readonly) id<MTLDevice> device;
@property (nonatomic, readonly) id<MTLCommandQueue> queue;
@property (nonatomic, readonly) id<MTLRenderPipelineState> feedbackPSO;
@property (nonatomic, readonly) id<MTLRenderPipelineState> postPSO;
@property (nonatomic, readonly) id<MTLSamplerState> sampler;
@property (nonatomic, readonly) id<MTLTexture> blackTex;   // 1×1 preto (sem imagem)
@property (nonatomic, readonly) MTKTextureLoader* loader;
@property (nonatomic, readonly) NSString* error;           // nil = tudo bem
@end

@implementation MugenVis019GPU

// Um objeto por placa gráfica. Só é usado na thread principal (UI).
+ (MugenVis019GPU*)sharedForDevice:(id<MTLDevice>)device
{
	static NSMutableDictionary<NSNumber*, MugenVis019GPU*>* cache = nil;
	if (!device)
		return nil;
	if (!cache)
		cache = [NSMutableDictionary dictionary];
	NSNumber* key = @(device.registryID);
	MugenVis019GPU* gpu = cache[key];
	if (!gpu)
	{
		gpu = [[MugenVis019GPU alloc] initWithDevice:device];
		if (gpu)
			cache[key] = gpu;
	}
	return gpu;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device
{
	self = [super init];
	if (!self)
		return nil;
	_device = device;
	_queue = [device newCommandQueue];

	// Compilar os shaders (texto embutido no plugin)
	NSError* err = nil;
	NSString* src = [NSString stringWithUTF8String:kMugenMetalShaderSource];
	MTLCompileOptions* opts = [[MTLCompileOptions alloc] init];
	id<MTLLibrary> lib = [device newLibraryWithSource:src options:opts error:&err];
	if (!lib)
	{
		_error = [NSString stringWithFormat:@"Erro nos shaders:\n%@", err.localizedDescription ?: @"(desconhecido)"];
		return self;
	}

	id<MTLFunction> vfn = [lib newFunctionWithName:@"mv_vertex"];
	id<MTLFunction> ffb = [lib newFunctionWithName:@"mv_feedback"];
	id<MTLFunction> fpost = [lib newFunctionWithName:@"mv_post"];
	if (!vfn || !ffb || !fpost)
	{
		_error = @"Erro: funções dos shaders não encontradas.";
		return self;
	}

	MTLRenderPipelineDescriptor* d1 = [[MTLRenderPipelineDescriptor alloc] init];
	d1.label = @"MugenVisualizer.feedback";
	d1.vertexFunction = vfn;
	d1.fragmentFunction = ffb;
	d1.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA16Float;
	_feedbackPSO = [device newRenderPipelineStateWithDescriptor:d1 error:&err];

	MTLRenderPipelineDescriptor* d2 = [[MTLRenderPipelineDescriptor alloc] init];
	d2.label = @"MugenVisualizer.post";
	d2.vertexFunction = vfn;
	d2.fragmentFunction = fpost;
	d2.colorAttachments[0].pixelFormat = kMVViewPixelFormat;
	_postPSO = [device newRenderPipelineStateWithDescriptor:d2 error:&err];

	if (!_feedbackPSO || !_postPSO)
	{
		_error = [NSString stringWithFormat:@"Erro no pipeline:\n%@", err.localizedDescription ?: @"(desconhecido)"];
		_feedbackPSO = nil;
		_postPSO = nil;
		return self;
	}

	MTLSamplerDescriptor* sd = [[MTLSamplerDescriptor alloc] init];
	sd.minFilter = MTLSamplerMinMagFilterLinear;
	sd.magFilter = MTLSamplerMinMagFilterLinear;
	sd.sAddressMode = MTLSamplerAddressModeMirrorRepeat;
	sd.tAddressMode = MTLSamplerAddressModeMirrorRepeat;
	_sampler = [device newSamplerStateWithDescriptor:sd];

	// imagem: carregador de texturas e um píxel preto de reserva
	_loader = [[MTKTextureLoader alloc] initWithDevice:device];
	MTLTextureDescriptor* bd = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
	                                                                              width:1
	                                                                             height:1
	                                                                          mipmapped:NO];
	bd.usage = MTLTextureUsageShaderRead;
	_blackTex = [device newTextureWithDescriptor:bd];
	const uint8_t blackPx[4] = {0, 0, 0, 255};
	[_blackTex replaceRegion:MTLRegionMake2D (0, 0, 1, 1) mipmapLevel:0 withBytes:blackPx bytesPerRow:4];
	return self;
}

@end

// =============================================================================
#pragma mark - Renderer (um por vista)
// =============================================================================
@interface MugenVis019Renderer : NSObject <MTKViewDelegate>
- (instancetype)initWithPlugin:(MugenVisualizer*)plugin view:(MTKView*)view;
- (void)detach;
- (NSString*)errorText;
- (BOOL)hasSignal;
- (NSString*)statusText;
- (int)displayedScene;   // a cena que está mesmo a ser desenhada (com a cena automática)
// Pré-visualização (galeria): desenha sempre esta cena, ignora a cena
// automática, as transições de cena e o pincel. -1 = desligado (normal).
@property (nonatomic) int forcedScene;
@end

@implementation MugenVis019Renderer
{
	MugenVisualizer* _plugin; // não é dono: o EditorView mantém o plugin vivo
	MugenVis019GPU* _gpu;     // partilhado
	id<MTLDevice> _device;
	id<MTLCommandQueue> _queue;
	id<MTLRenderPipelineState> _feedbackPSO;
	id<MTLRenderPipelineState> _postPSO;
	id<MTLSamplerState> _sampler;
	id<MTLTexture> _texA; // frame anterior (lido)
	id<MTLTexture> _texB; // frame novo (escrito)
	id<MTLTexture> _ghost; // instante congelado para a Dupla exposição
	id<MTLTexture> _imageTex;  // imagem arrastada/colada (nil = nenhuma)
	id<MTLTexture> _blackTex;  // 1×1 preto, usado quando não há imagem
	MTKTextureLoader* _loader;
	uint32_t _imageVersion;
	float _imageAspect;
	float _imgAngle;   // rotação acumulada da imagem (controlo Rotação)
	BOOL _ghostWanted;     // capturar no próximo frame
	int _lastLens;
	uint32_t _pulseCount;
	uint32_t _frameCounter;
	NSUInteger _texWidth;
	NSUInteger _texHeight;
	// resolução dinâmica: as texturas de feedback são desenhadas a uma fração
	// do ecrã que se ajusta ao tempo que a GPU demora em cada frame
	float _renderScale;
	float _imgFlowTime;      // tempo próprio do fluxo da imagem (a Velocidade muda o passo, sem saltos)
	double _gpuAvgMs;
	double _lastScaleChange;
	std::atomic<double> _gpuMs;

	VisualFrame _frame;
	double _startTime;
	double _lastTime;
	float _beatTarget;      // pulso "pedido" pelos beats
	float _beatPulse;       // pulso efetivo (no Modo seguro sobe devagar)
	uint32_t _lastBeatCount;
	uint32_t _lastAccentCount;
	float _accentSeed;
	float _accentSeedSmooth;   // 0.0.19: segue a semente devagar (sem saltos nas fugas de luz)
	float _accentPulse;
	// 0.0.15: graves/médios/agudos suavizados (acabou o tremer) e os outros elementos do som
	float _sLow, _sMid, _sHigh;
	float _percTarget, _percPulse;   // percussão (caixa, palmas, toms)
	float _hatTarget, _hatPulse;     // hi-hats, shakers
	uint32_t _lastPercCount;
	uint32_t _lastHatCount;
	float _percSeed;
	float _astraTravel;              // distância voada na Astra (integrada: sem saltos)
	float _roll;                     // 0.0.16: ângulo de rolar (a Rotação muda a velocidade sem saltos)
	int _dracoFormA, _dracoFormB;    // metamorfose do Draco: forma atual → próxima
	float _dracoMix;
	long _lastGridBeat;
	double _lastPulseTime;
	uint32_t _midiSeq;
	float _bassPhase;
	BOOL _active;
	BOOL _syncRunning;
	int _scene;
	float _ripples[kNumRipples * 4]; // x, y, nascimento, força
	int _rippleIndex;
	uint32_t _rng;
	NSString* _error;
}

- (instancetype)initWithPlugin:(MugenVisualizer*)plugin view:(MTKView*)view
{
	self = [super init];
	if (!self)
		return nil;

	_plugin = plugin;
	_device = view.device;
	_startTime = CACurrentMediaTime ();
	_lastTime = _startTime;
	_beatTarget = 0.f;
	_beatPulse = 0.f;
	_lastBeatCount = 0;
	_lastAccentCount = 0;
	_accentSeed = 0.f;
	_accentSeedSmooth = 0.f;
	_accentPulse = 0.f;
	_sLow = _sMid = _sHigh = 0.f;
	_percTarget = _percPulse = 0.f;
	_hatTarget = _hatPulse = 0.f;
	_lastPercCount = 0;
	_lastHatCount = 0;
	_percSeed = 0.f;
	_astraTravel = 0.f;
	_roll = 0.f;
	_dracoFormA = _dracoFormB = 0;
	_dracoMix = 0.f;
	_lastGridBeat = LONG_MIN;
	_lastPulseTime = -10.0;
	_midiSeq = 0;
	_bassPhase = 0.f;
	_active = NO;
	_syncRunning = NO;
	_scene = 0;
	_rippleIndex = 0;
	_rng = 0x9E3779B9u;
	_ghostWanted = YES;
	_lastLens = -1;
	_imageVersion = 0;
	_imageAspect = 1.f;
	_imgAngle = 0.f;
	_pulseCount = 0;
	_frameCounter = 0;
	std::memset (_ripples, 0, sizeof (_ripples));
	_texWidth = 0;
	_texHeight = 0;
	_renderScale = 1.f;
	_imgFlowTime = 0.f;
	_gpuAvgMs = 0.0;
	_lastScaleChange = 0.0;
	_gpuMs.store (0.0);
	_forcedScene = -1;

	if (plugin)
	{
		// começar a contar a partir do estado atual (sem "beats fantasma" ao abrir)
		plugin->fetchVisualFrame (_frame);
		_lastBeatCount = _frame.beatCount;
		_lastAccentCount = _frame.accentCount;
		_lastPercCount = _frame.percCount;
		_lastHatCount = _frame.hatCount;
		float v = 0.f;
		plugin->uiMidiPulse (_midiSeq, v); // ignorar notas antigas
	}

	if (!_device)
	{
		_error = @"Metal não está disponível neste Mac.";
		return self;
	}

	// shaders, pipelines e afins: compilados uma vez e partilhados
	_gpu = [MugenVis019GPU sharedForDevice:_device];
	if (!_gpu || _gpu.error)
	{
		_error = _gpu ? _gpu.error : @"Metal não está disponível neste Mac.";
		return self;
	}
	_queue = _gpu.queue;
	_feedbackPSO = _gpu.feedbackPSO;
	_postPSO = _gpu.postPSO;
	_sampler = _gpu.sampler;
	_loader = _gpu.loader;
	_blackTex = _gpu.blackTex;
	return self;
}

- (void)detach
{
	_plugin = nullptr;
}

- (NSString*)errorText { return _error; }
- (int)displayedScene { return _scene; }

// Chamado quando a GPU acaba um frame (noutra thread)
- (void)reportGPUTime:(double)ms
{
	_gpuMs.store (ms, std::memory_order_relaxed);
}

// Ajusta a escala de resolução: se a GPU não acompanha, baixa; se sobra
// tempo, sobe. Nunca passa de ~1.6 megapíxeis nem desce abaixo de metade.
- (void)updateRenderScaleForWidth:(NSUInteger)dw height:(NSUInteger)dh fps:(NSInteger)fps now:(double)now
{
	// Desempenho: Eco ≤ 0,7 MP (mín. 40%) · Equilibrado ≤ 1,6 MP (mín. 50%) · Máximo = ecrã inteiro (mín. 70%)
	const int perf = _plugin ? Mugen::normToIndex (_plugin->uiParam (Mugen::kParamPerformance), Mugen::kNumPerformance)
	                         : (int)Mugen::kPerfBalanced;
	const double maxPixels = perf == Mugen::kPerfEco ? 0.7e6 : (perf == Mugen::kPerfMax ? 1.0e9 : 1.6e6);
	const float minScale = perf == Mugen::kPerfEco ? 0.4f : (perf == Mugen::kPerfMax ? 0.7f : 0.5f);
	const double pixels = std::max (1.0, (double)dw * (double)dh);
	const float cap = std::max (minScale, (float)std::min (1.0, std::sqrt (maxPixels / pixels)));
	const double budget = 1000.0 / (double)std::max<NSInteger> (fps, 1) * 0.75;
	const double gpu = _gpuMs.load (std::memory_order_relaxed);
	if (gpu > 0.0)
		_gpuAvgMs = _gpuAvgMs * 0.9 + gpu * 0.1;
	if (now - _lastScaleChange > 1.5 && _gpuAvgMs > 0.0)
	{
		float target = _renderScale;
		if (_gpuAvgMs > budget && _renderScale > minScale)
			target = std::max (minScale, _renderScale - 0.125f);
		else if (_gpuAvgMs < budget * 0.45 && _renderScale < cap)
			target = std::min (cap, _renderScale + 0.125f);
		if (target != _renderScale)
		{
			_renderScale = target;
			_lastScaleChange = now;
			_gpuAvgMs = budget * 0.7; // dar tempo à medição nova
		}
	}
	_renderScale = std::clamp (_renderScale, minScale, cap);
}

- (BOOL)hasSignal { return _active && _frame.rms > 0.02f; }

- (NSString*)statusText
{
	if (_plugin)
	{
		const float pr = _plugin->uiMorphProgress ();
		if (pr >= 0.f)
			return [NSString stringWithFormat:@"Transição → %@  ·  %.0f%%", MVString (_plugin->uiMorphLabel ().c_str ()),
			                                  pr * 100.0f];
	}
	NSString* scene = MVString (Mugen::kSceneNames[std::clamp (_scene, 0, Mugen::kNumScenes - 1)]);
	if (_scene == Mugen::kSceneImage && !_imageTex)
		return @"Imagem — arrasta uma imagem para aqui ou cola com ⌘V";
	if (_syncRunning && _frame.hostTempo > 0.0)
		return [NSString stringWithFormat:@"%@  ·  %.0f BPM (DAW)", scene, _frame.hostTempo];
	if (_frame.bpmEstimate > 0.f)
		return [NSString stringWithFormat:@"%@  ·  ~%.0f BPM", scene, _frame.bpmEstimate];
	return scene;
}

// Gerador pseudo-aleatório simples (posições das ondulações)
- (float)random01
{
	_rng = _rng * 1664525u + 1013904223u;
	return (float)((_rng >> 8) & 0xFFFFFF) / 16777216.0f;
}

// Cria (ou recria) as duas texturas de feedback e limpa-as a preto
- (void)ensureTexturesWidth:(NSUInteger)w height:(NSUInteger)h
{
	if (_texA && _texB && w == _texWidth && h == _texHeight)
		return;

	MTLTextureDescriptor* td =
	    [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
	                                                       width:w
	                                                      height:h
	                                                   mipmapped:NO];
	td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
	td.storageMode = MTLStorageModePrivate;
	_texA = [_device newTextureWithDescriptor:td];
	_texB = [_device newTextureWithDescriptor:td];
	_ghost = [_device newTextureWithDescriptor:td];
	_texWidth = w;
	_texHeight = h;
	_ghostWanted = YES;

	if (!_texA || !_texB || !_ghost)
	{
		_texA = nil;
		_texB = nil;
		_ghost = nil;
		return;
	}

	id<MTLCommandBuffer> cb = [_queue commandBuffer];
	for (id<MTLTexture> tex in @[ _texA, _texB, _ghost ])
	{
		MTLRenderPassDescriptor* rp = [MTLRenderPassDescriptor renderPassDescriptor];
		rp.colorAttachments[0].texture = tex;
		rp.colorAttachments[0].loadAction = MTLLoadActionClear;
		rp.colorAttachments[0].storeAction = MTLStoreActionStore;
		rp.colorAttachments[0].clearColor = MTLClearColorMake (0, 0, 0, 1);
		id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
		[enc endEncoding];
	}
	[cb commit];
}

- (void)mtkView:(MTKView*)view drawableSizeWillChange:(CGSize)size
{
	// as texturas são recriadas no próximo frame com o tamanho novo
	_texA = nil;
	_texB = nil;
	_ghost = nil;
}

// Quando o host deixa de enviar áudio, os valores apagam-se suavemente
- (void)fadeFrame:(float)factor
{
	for (int i = 0; i < Mugen::kNumBands; ++i)
	{
		_frame.bands[i] *= factor;
		_frame.bandsPeak[i] *= factor;
	}
	for (int i = 0; i < Mugen::kWaveformSize; ++i)
		_frame.waveform[i] *= factor;
	_frame.rms *= factor;
	_frame.peak *= factor;
	_frame.low *= factor;
	_frame.mid *= factor;
	_frame.high *= factor;
	_frame.flux *= factor;
}

- (void)addRippleStrength:(float)strength time:(float)t aspect:(float)aspect
{
	float* r = &_ripples[_rippleIndex * 4];
	r[0] = ([self random01] - 0.5f) * aspect * 0.9f;
	r[1] = ([self random01] - 0.5f) * 0.8f;
	r[2] = t;
	r[3] = strength;
	_rippleIndex = (_rippleIndex + 1) % kNumRipples;
}

- (void)drawInMTKView:(MTKView*)view
{
	if (!_plugin || !_feedbackPSO || !_postPSO || !_queue)
		return;

	const CGSize ds = view.drawableSize;
	const NSUInteger dw = (NSUInteger)std::max (1.0, std::floor (ds.width));
	const NSUInteger dh = (NSUInteger)std::max (1.0, std::floor (ds.height));
	[self updateRenderScaleForWidth:dw height:dh fps:view.preferredFramesPerSecond now:CACurrentMediaTime ()];
	const NSUInteger w = std::max<NSUInteger> (1, (NSUInteger)std::lround (dw * _renderScale));
	const NSUInteger h = std::max<NSUInteger> (1, (NSUInteger)std::lround (dh * _renderScale));
	[self ensureTexturesWidth:w height:h];
	if (!_texA || !_texB || !_ghost)
		return;

	// --- tempo ---------------------------------------------------------------
	const double now = CACurrentMediaTime ();
	const float dt = (float)std::clamp (now - _lastTime, 0.0, 0.1);
	_lastTime = now;
	const float tsec = (float)std::fmod (now - _startTime, 100000.0);
	const float aspect = (float)w / (float)std::max<NSUInteger> (h, 1);

	// --- parâmetros ----------------------------------------------------------
	const bool preview = _forcedScene >= 0;
	// aplica mudanças da Memória vindas da automação da DAW (só a vista principal)
	if (!preview)
		_plugin->uiPollAutomation ();

	// valores "visíveis" (a meio de uma transição de look já vêm misturados)
	auto P = [&] (ParamId id) { return (float)_plugin->uiDisplayParam (id); };
	auto bipolar = [&] (ParamId id) { return P (id) * 2.0f - 1.0f; };
	const bool sync = P (Mugen::kParamTempoSync) >= 0.5f;
	const bool safe = P (Mugen::kParamSafeMode) >= 0.5f;

	// --- áudio ---------------------------------------------------------------
	_plugin->fetchVisualFrame (_frame);
	_active = _plugin->secondsSinceLastProcess () < 0.5;
	if (!_active)
		[self fadeFrame:std::exp (-dt * 3.0f)];

	// --- transporte da DAW (posição estimada para "agora") ------------------
	const bool transport = _frame.hostTransportValid;
	const bool hostRunning = transport && _frame.hostPlaying && _active;
	double quarters = _frame.hostQuarters;
	if (hostRunning)
		quarters += (MugenVisualizer::clockSeconds () - _frame.hostWallTime) * _frame.hostTempo / 60.0;
	const double barLen = (_frame.hostBarLength > 0.0) ? _frame.hostBarLength : 4.0;
	_syncRunning = sync && hostRunning;

	// --- pulsos (beats) ------------------------------------------------------
	float newPulse = 0.f;
	if (_syncRunning)
	{
		// grelha da DAW: um pulso por tempo, mais forte no 1.º tempo do compasso
		const long gridBeat = (long)std::floor (quarters);
		if (gridBeat != _lastGridBeat)
		{
			if (_lastGridBeat != LONG_MIN)
			{
				double inBar = std::fmod (quarters - _frame.hostBarStart, barLen);
				if (inBar < 0.0)
					inBar += barLen;
				const bool downbeat = inBar < 0.5;
				const float energy = std::clamp (_frame.low * 1.5f + _frame.rms * 0.5f, 0.2f, 1.0f);
				newPulse = (downbeat ? 1.0f : 0.65f) * energy;
			}
			_lastGridBeat = gridBeat;
		}
	}
	else
	{
		_lastGridBeat = LONG_MIN;
	}

	if (_frame.beatCount != _lastBeatCount)
	{
		_lastBeatCount = _frame.beatCount;
		if (_active && !_syncRunning)
			newPulse = std::max (newPulse, 0.5f + 0.5f * _frame.beatStrength);
	}

	// notas MIDI também dão pulsos (força = velocity)
	float midiVel = 0.f;
	if (_plugin->uiMidiPulse (_midiSeq, midiVel))
		newPulse = std::max (newPulse, 0.4f + 0.6f * midiVel);

	// Modo seguro: no máximo ~3 pulsos por segundo, mais fracos e com subida suave
	if (newPulse > 0.f)
	{
		if (safe && (now - _lastPulseTime) < 0.34)
			newPulse = 0.f;
		else
			_lastPulseTime = now;
	}
	if (newPulse > 0.f)
	{
		++_pulseCount;
		if ((_pulseCount % 8u) == 0u)
			_ghostWanted = YES; // Dupla exposição: novo instante a cada 8 pulsos
		_beatTarget = std::max (_beatTarget, safe ? newPulse * 0.5f : newPulse);
		[self addRippleStrength:newPulse time:tsec aspect:aspect];
	}
	_beatTarget *= std::exp (-dt * (safe ? 2.5f : 5.5f));
	// 0.0.15: o pulso sobe em ~25 ms em vez de saltar de um frame para o outro
	// (a subida instantânea era parte do "tremer"); desce a acompanhar o alvo
	if (safe)
		_beatPulse += (_beatTarget - _beatPulse) * (1.0f - std::exp (-dt * 10.0f));
	else if (_beatTarget > _beatPulse)
		_beatPulse += (_beatTarget - _beatPulse) * (1.0f - std::exp (-dt * 40.0f));
	else
		_beatPulse = _beatTarget;

	// --- 0.0.15: os outros elementos do som ---------------------------------
	{
		// graves/médios/agudos: sobem depressa (~60 ms) e descem devagar (~300 ms)
		auto follow = [dt] (float& v, float target) {
			const float tau = target > v ? 0.06f : 0.30f;
			v += (target - v) * (1.0f - std::exp (-dt / tau));
		};
		follow (_sLow, _active ? _frame.low : 0.f);
		follow (_sMid, _active ? _frame.mid : 0.f);
		follow (_sHigh, _active ? _frame.high : 0.f);

		// percussão (caixa, palmas, toms): cada golpe acende um pulso e muda a semente
		// (para acender vértebras/lanternas/estrelas diferentes de cada vez)
		const float maxPulse = safe ? 0.4f : 1.0f;
		if (_frame.percCount != _lastPercCount)
		{
			_lastPercCount = _frame.percCount;
			if (_active)
			{
				_percTarget = std::max (_percTarget, (0.45f + 0.55f * std::clamp (_frame.percStrength, 0.f, 1.f)) * maxPulse);
				_percSeed = std::fmod (_percSeed + 1.0f, 997.0f);
			}
		}
		if (_frame.hatCount != _lastHatCount)
		{
			_lastHatCount = _frame.hatCount;
			if (_active)
				_hatTarget = std::max (_hatTarget, (0.35f + 0.65f * std::clamp (_frame.hatStrength, 0.f, 1.f)) * maxPulse);
		}
		_percTarget *= std::exp (-dt * 6.0f);
		_hatTarget *= std::exp (-dt * 9.0f);
		// subida rápida mas suave (~30 ms), descida igual ao alvo
		_percPulse = _percTarget > _percPulse ? _percPulse + (_percTarget - _percPulse) * (1.0f - std::exp (-dt * 33.0f)) : _percTarget;
		_hatPulse = _hatTarget > _hatPulse ? _hatPulse + (_hatTarget - _hatPulse) * (1.0f - std::exp (-dt * 33.0f)) : _hatTarget;
	}

	// --- acentos fortes (mudança de estrutura) -------------------------------
	if (_frame.accentCount != _lastAccentCount)
	{
		_lastAccentCount = _frame.accentCount;
		if (_active)
		{
			_accentSeed = std::fmod (_accentSeed + 1.0f, 997.0f);
			_accentPulse = 1.0f;
			// Astra: num drop (salto ao hiperespaço) é o momento invisível para
			// recomeçar a contagem da distância (mantém a precisão dos números)
			if (_astraTravel > 600.f)
				_astraTravel = 0.f;
			_ghostWanted = YES; // e em cada acento forte
		}
	}
	_accentPulse *= std::exp (-dt * 1.6f);
	_bassPhase = std::fmod (_bassPhase + _sLow * dt * 2.0f, 1000.0f);

	// --- cena (com cena automática e fusão durante transições) -------------
	const MugenVisualizer::MorphView sceneView = _plugin->uiMorphView (Mugen::kParamScene);
	int scene = Mugen::normToIndex (sceneView.from, Mugen::kNumScenes);
	int sceneB = Mugen::normToIndex (sceneView.to, Mugen::kNumScenes);
	float sceneMix = (sceneView.active && scene != sceneB) ? sceneView.t : 0.f;
	const int autoIdx = Mugen::normToIndex (P (Mugen::kParamAutoScene), Mugen::kNumAutoScene);
	const int autoBars = Mugen::kAutoSceneBars[autoIdx];
	if (preview)
	{
		// galeria: esta vista mostra sempre a mesma cena
		scene = sceneB = std::clamp (_forcedScene, 0, Mugen::kNumScenes - 1);
		sceneMix = 0.f;
	}
	else if (autoBars > 0 && transport &&
	         Mugen::normToIndex (P (Mugen::kParamAutoMode), Mugen::kNumAutoModes) == Mugen::kAutoSequence)
	{
		// Sequência: as cenas seguem-se por ordem a cada N compassos. 0.0.18: em
		// vez de um corte seco, a nova cena entra durante o 1.º compasso do bloco.
		const double barsNow = std::max (0.0, quarters) / barLen;
		const long step = (long)std::floor (barsNow) / autoBars;
		const double inBlock = barsNow - (double)(step * autoBars);   // compassos desde o início do bloco
		auto skipImage = [&] (int sc) { return (!_imageTex && sc == Mugen::kSceneImage) ? 0 : sc; };
		const int base = scene;
		scene = skipImage ((int)((base + step) % Mugen::kNumScenes));
		if (step > 0 && inBlock < 1.0 && !sceneView.active)
		{
			const int prev = skipImage ((int)((base + step - 1) % Mugen::kNumScenes));
			if (prev != scene)
			{
				const float x = (float)inBlock;
				sceneB = scene;
				scene = prev;
				sceneMix = x * x * (3.f - 2.f * x);
			}
			else
				sceneB = scene;
		}
		else
			sceneB = sceneMix > 0.f ? skipImage ((int)((Mugen::normToIndex (sceneView.to, Mugen::kNumScenes) + step) % Mugen::kNumScenes)) : scene;
	}
	// 0.0.18: Cena automática aleatória (o plugin muda a cena e/ou o look, com a Transição)
	if (!preview && _plugin)
		_plugin->uiAutoSceneTick (hostRunning, quarters, barLen);
	// 0.0.18: mudar o efeito da imagem (ex.: Mármore → Esfera) usa a mesma
	// transição das cenas, em vez de trocar de repente a meio
	const MugenVisualizer::MorphView imgModeView = _plugin->uiMorphView (Mugen::kParamImageMode);
	const int imgModeA = Mugen::normToIndex (imgModeView.from, Mugen::kNumImageModes);
	const int imgModeB = Mugen::normToIndex (imgModeView.to, Mugen::kNumImageModes);
	const bool imgModeMorph = imgModeView.active && imgModeA != imgModeB;
	if (imgModeMorph && !preview && scene == Mugen::kSceneImage && sceneB == Mugen::kSceneImage && sceneMix <= 0.f)
		sceneMix = imgModeView.t;
	_scene = (sceneMix > 0.5f) ? sceneB : scene;

	// --- rotação presa ao compasso (uma volta em 4 compassos no máximo) ----
	// 0.0.19: deixou de haver rotação da imagem inteira presa ao compasso. Ela
	// crescia durante 4 compassos e voltava a zero de repente — era o "tilt" que
	// fazia saltar a perspetiva em todas as cenas. A Rotação mexe agora só na
	// câmara de cada cena (e na Astra faz a nave rolar, sem saltos).
	const float spin = 0.f;

	const MugenVisualizer::MorphView palView = _plugin->uiMorphView (Mugen::kParamPalette);
	const int palette = Mugen::normToIndex (palView.from, Mugen::kNumPalettes);
	const int paletteB = Mugen::normToIndex (palView.to, Mugen::kNumPalettes);
	const float paletteMix = (palView.active && palette != paletteB) ? palView.t : 0.f;
	const int symIdx = Mugen::normToIndex (P (Mugen::kParamSymmetry), Mugen::kNumSymmetries);

	float U[kUCount] = {};
	U[kUTime] = tsec;
	U[kUDt] = dt;
	U[kUWidth] = (float)w;
	U[kUHeight] = (float)h;
	U[kURms] = _frame.rms;
	U[kUPeak] = _frame.peak;
	U[kULow] = _sLow;     // 0.0.15: suavizados (antes saltavam a cada frame)
	U[kUMid] = _sMid;
	U[kUHigh] = _sHigh;
	U[kUPerc] = _percPulse;
	U[kUHats] = _hatPulse;
	U[kUMelody] = _active ? _frame.melody : 0.f;
	U[kUAir] = _active ? _frame.air : 0.f;
	U[kUPercSeed] = _percSeed;
	U[kUCentroid] = _frame.centroid;
	U[kUFlux] = _frame.flux;
	U[kUBeat] = _beatPulse;
	U[kUScene] = (float)scene;
	U[kUSceneB] = (float)sceneB;
	U[kUSceneMix] = sceneMix;
	U[kUPalette] = (float)palette;
	U[kUPaletteB] = (float)paletteB;
	U[kUPaletteMix] = paletteMix;

	// --- imagem: recarregar a textura se mudou ------------------------------
	{
		std::vector<uint8_t> jpeg;
		int iw = 0, ih = 0;
		// (na galeria só o quadrado da cena Imagem carrega a imagem)
		if ((!preview || _forcedScene == Mugen::kSceneImage) && _plugin->uiImageIfChanged (_imageVersion, jpeg, iw, ih))
		{
			_imageTex = nil;
			if (!jpeg.empty () && _loader)
			{
				NSData* data = [NSData dataWithBytes:jpeg.data () length:jpeg.size ()];
				NSError* err = nil;
				_imageTex = [_loader newTextureWithData:data
				                                options:@{
					                                MTKTextureLoaderOptionSRGB : @NO,
					                                MTKTextureLoaderOptionTextureUsage : @(MTLTextureUsageShaderRead),
					                                MTKTextureLoaderOptionTextureStorageMode : @(MTLStorageModePrivate)
				                                }
				                                  error:&err];
			}
			_imageAspect = _imageTex ? (float)_imageTex.width / (float)std::max<NSUInteger> (_imageTex.height, 1) : 1.f;
		}
	}
	U[kUImgAspect] = _imageAspect;
	U[kUImgMode] = (float)(imgModeMorph ? imgModeA : imgModeB);      // a cena A usa o efeito de origem…
	U[kUImgModeB] = (float)imgModeB;                                 // …e a B o de destino
	U[kUHasImage] = _imageTex ? 1.f : 0.f;
	U[kUImageWeight] = (scene == Mugen::kSceneImage ? 1.f - sceneMix : 0.f) + (sceneB == Mugen::kSceneImage ? sceneMix : 0.f);
	// feedback calmo nas cenas com um "objeto" que não deve escorrer (Imagem e cenas 3D)
	{
		auto calmScene = [] (int sc) { return Mugen::sceneIsObject (sc); };
		U[kUCalm] = (calmScene (scene) ? 1.f - sceneMix : 0.f) + (calmScene (sceneB) ? sceneMix : 0.f);
	}

	// desempenho (os shaders 3D e o bloom fazem menos trabalho no Eco)
	const int perf = Mugen::normToIndex (P (Mugen::kParamPerformance), Mugen::kNumPerformance);
	U[kUPerformance] = (float)perf;

	// controlos aplicados à imagem. Os valores por defeito de Zoom (0.62) e
	// Rotação (0.55) foram pensados para os túneis; aqui são o "zero": imagem
	// parada e no tamanho certo.
	_imgAngle = std::fmod (_imgAngle + dt * (bipolar (Mugen::kParamRotation) - 0.1f) * 0.8f, 6.2831853f);
	U[kUImgAngle] = _imgAngle;
	U[kUImgZoom] = std::exp ((bipolar (Mugen::kParamZoom) - 0.24f) * 0.9f);
	U[kUImgTint] = P (Mugen::kParamImageTint);

	// geometria sagrada: estilo do traço e inclinação 3D (com uma oscilação lenta)
	U[kULineStyle] = (float)Mugen::normToIndex (P (Mugen::kParamLineStyle), Mugen::kNumLineStyles);
	const float tilt = P (Mugen::kParamTilt);
	U[kUTilt] = tilt * 1.1f + tilt * 0.06f * std::sin (tsec * 0.13f);

	// buffer 7 (já não é usado pelas cenas da 0.0.13; vai a zeros)
	float V[Mugen::kSolidVertexCount * 4];
	std::memset (V, 0, sizeof (V));
	// 0.0.18: a Simetria muda de forma suave (desdobra a antiga e dobra a nova)
	{
		const MugenVisualizer::MorphView symView = _plugin->uiMorphView (Mugen::kParamSymmetry);
		const int sa = Mugen::normToIndex (symView.from, Mugen::kNumSymmetries);
		const int sb = Mugen::normToIndex (symView.to, Mugen::kNumSymmetries);
		U[kUSymmetry] = (float)Mugen::kSymmetrySegments[symView.active ? sa : symIdx];
		U[kUSymmetryB] = (float)Mugen::kSymmetrySegments[symView.active ? sb : symIdx];
		U[kUSymmetryMix] = (symView.active && sa != sb) ? symView.t : 0.f;
	}
	U[kUFeedback] = P (Mugen::kParamFeedback);
	U[kUZoom] = bipolar (Mugen::kParamZoom);
	U[kURotation] = bipolar (Mugen::kParamRotation);
	U[kUWarp] = P (Mugen::kParamWarp);
	U[kUGlitch] = safe ? 0.f : P (Mugen::kParamGlitch); // Modo seguro: sem cortes/glitch
	U[kUBeatReact] = P (Mugen::kParamBeatReact);
	U[kUHue] = P (Mugen::kParamHue);
	U[kUBrightness] = P (Mugen::kParamBrightness);
	U[kUStereo] = _frame.stereoWidth;
	U[kUBeatCount] = (float)(_frame.beatCount % 1000u);
	U[kUBassPhase] = _bassPhase;
	U[kUActive] = _active ? 1.0f : 0.0f;
	// 0.0.19: suavizada (a semente salta 1 em cada drop; quem a usa para posições desliza)
	_accentSeedSmooth += (_accentSeed - _accentSeedSmooth) * (1.f - std::exp (-dt * 0.9f));
	if (std::fabs (_accentSeed - _accentSeedSmooth) > 10.f)
		_accentSeedSmooth = _accentSeed;   // (quando a semente dá a volta a 997)
	U[kUAccentSeed] = _accentSeedSmooth;
	U[kUAccentPulse] = _accentPulse * (safe ? 0.4f : 1.0f);
	U[kUSpin] = spin;
	U[kUSafe] = safe ? 1.0f : 0.0f;

	// lente: numa transição entre lentes diferentes, a antiga desvanece até
	// meio e a nova aparece a partir daí
	const MugenVisualizer::MorphView lensView = _plugin->uiMorphView (Mugen::kParamLens);
	const int lensFrom = Mugen::normToIndex (lensView.from, Mugen::kNumLenses);
	const int lensTo = Mugen::normToIndex (lensView.to, Mugen::kNumLenses);
	const bool lensSwap = lensView.active && lensFrom != lensTo;
	const int lens = (lensSwap && lensView.t < 0.5f) ? lensFrom : lensTo;
	const float lensFade = lensSwap ? std::fabs (1.0f - 2.0f * lensView.t) : 1.0f;
	if (lens != _lastLens)
	{
		if (lens == kLensDoubleExposure)
			_ghostWanted = YES;
		_lastLens = lens;
	}
	_frameCounter = (_frameCounter + 1u) % 100000u;
	U[kULens] = (float)lens;
	U[kULensAmount] = P (Mugen::kParamLensAmount) * lensFade;
	U[kUGrain] = P (Mugen::kParamGrain);
	U[kUBloom] = P (Mugen::kParamBloom);

	// imagem líquida: controlos próprios + tempo do fluxo (a Velocidade e os graves aceleram-no)
	{
		const float speed = P (Mugen::kParamImgSpeed);
		_imgFlowTime = std::fmod (_imgFlowTime + dt * (0.1f + 2.4f * speed * speed) * (1.f + 0.6f * _sLow + 0.4f * U[kUMelody]), 10000.f);
		U[kUImgSpeed] = speed;
		U[kUImgScale] = P (Mugen::kParamImgScale);
		U[kUImgDetail] = P (Mugen::kParamImgDetail);
		U[kUImgFlow] = P (Mugen::kParamImgFlow);
		U[kUImgContrast] = P (Mugen::kParamImgContrast);
		U[kUImgMix] = P (Mugen::kParamImgMix);
		U[kUImgMirror] = (float)Mugen::normToIndex (P (Mugen::kParamImgMirror), Mugen::kNumMirrors);
		U[kUImgTime] = _imgFlowTime;
	}
	U[kUFrame] = (float)(_frameCounter % 997u);

	// --- 0.0.15: Draco — forma e metamorfose --------------------------------
	{
		const int idx = Mugen::normToIndex (P (Mugen::kParamDracoForm), Mugen::kNumDracoForms);
		// Auto: muda de forma em cada drop (acento forte) e, sem drops, a cada ~28 s
		const int wanted = idx == 0 ? ((int)_accentSeed + (int)(tsec / 28.f)) % 4 : idx - 1;
		if (_dracoMix <= 0.f && wanted != _dracoFormA)
		{
			_dracoFormB = wanted;
			_dracoMix = 0.0001f;
		}
		if (_dracoMix > 0.f)
		{
			_dracoMix += dt / 2.5f;   // a metamorfose dura 2,5 s
			if (_dracoMix >= 1.f)
			{
				_dracoFormA = _dracoFormB;
				_dracoMix = 0.f;
			}
		}
		U[kUDracoFormA] = (float)_dracoFormA;
		U[kUDracoFormB] = (float)(_dracoMix > 0.f ? _dracoFormB : _dracoFormA);
		U[kUDracoMix] = _dracoMix;
	}

	// --- 0.0.15: Astra — voo (a mesma fórmula da velocidade que o shader usa) ---
	{
		const float speed = P (Mugen::kParamAstraSpeed);
		const float vel = (0.4f + 2.2f * speed * speed) * (1.f + 1.2f * _sLow + 2.5f * U[kUAccentPulse] * U[kUBeatReact]);
		_astraTravel += dt * vel;
		if (_astraTravel > 1500.f)
			_astraTravel = 0.f;
		U[kUAstraDensity] = P (Mugen::kParamAstraDensity);
		U[kUAstraChroma] = P (Mugen::kParamAstraChroma);
		U[kUAstraSpeed] = speed;
		U[kUAstraTravel] = _astraTravel;
		_roll = std::fmod (_roll + dt * bipolar (Mugen::kParamRotation) * 0.6f, 6.2831853f);
		U[kURoll] = _roll;
	}

	// pincel: pontos desenhados com o rato/caneta (partilhados com o Palco)
	float K[MugenVisualizer::kMaxInkPoints * 4];
	std::memset (K, 0, sizeof (K));
	U[kUInkCount] = preview ? 0.f : (float)_plugin->uiInkSnapshot (K, MugenVisualizer::kMaxInkPoints);

	// Paleta Personalizada: 4 cores do editor (0xRRGGBB → 0..1)
	float C[Mugen::kNumCustomColors * 4];
	for (int k = 0; k < Mugen::kNumCustomColors; ++k)
	{
		const uint32_t rgb = _plugin->uiDisplayColor (k);
		C[k * 4 + 0] = (float)((rgb >> 16) & 0xFFu) / 255.0f;
		C[k * 4 + 1] = (float)((rgb >> 8) & 0xFFu) / 255.0f;
		C[k * 4 + 2] = (float)(rgb & 0xFFu) / 255.0f;
		C[k * 4 + 3] = 1.0f;
	}

	id<MTLCommandBuffer> cb = [_queue commandBuffer];
	cb.label = @"MugenVisualizer.frame";

	// --- passo 1: feedback (texA → texB) ------------------------------------
	MTLRenderPassDescriptor* rp1 = [MTLRenderPassDescriptor renderPassDescriptor];
	rp1.colorAttachments[0].texture = _texB;
	rp1.colorAttachments[0].loadAction = MTLLoadActionDontCare;
	rp1.colorAttachments[0].storeAction = MTLStoreActionStore;

	id<MTLRenderCommandEncoder> e1 = [cb renderCommandEncoderWithDescriptor:rp1];
	[e1 setRenderPipelineState:_feedbackPSO];
	[e1 setFragmentTexture:_texA atIndex:0];
	[e1 setFragmentTexture:(_imageTex ? _imageTex : _blackTex) atIndex:1];
	[e1 setFragmentSamplerState:_sampler atIndex:0];
	[e1 setFragmentBytes:U length:sizeof (U) atIndex:0];
	[e1 setFragmentBytes:_frame.bands length:sizeof (_frame.bands) atIndex:1];
	[e1 setFragmentBytes:_frame.waveform length:sizeof (_frame.waveform) atIndex:2];
	[e1 setFragmentBytes:_frame.bandsPeak length:sizeof (_frame.bandsPeak) atIndex:3];
	[e1 setFragmentBytes:_ripples length:sizeof (_ripples) atIndex:4];
	[e1 setFragmentBytes:C length:sizeof (C) atIndex:5];
	[e1 setFragmentBytes:K length:sizeof (K) atIndex:6];
	[e1 setFragmentBytes:V length:sizeof (V) atIndex:7];
	[e1 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
	[e1 endEncoding];

	// --- Dupla exposição: congelar este instante (cópia GPU → GPU) ----------
	if (lens == kLensDoubleExposure && _ghostWanted)
	{
		_ghostWanted = NO;
		id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
		[blit copyFromTexture:_texB
		          sourceSlice:0
		          sourceLevel:0
		         sourceOrigin:MTLOriginMake (0, 0, 0)
		           sourceSize:MTLSizeMake (w, h, 1)
		            toTexture:_ghost
		     destinationSlice:0
		     destinationLevel:0
		    destinationOrigin:MTLOriginMake (0, 0, 0)];
		[blit endEncoding];
	}

	// --- passo 2: pós-processamento (texB → ecrã) ---------------------------
	MTLRenderPassDescriptor* rp2 = view.currentRenderPassDescriptor;
	id<CAMetalDrawable> drawable = view.currentDrawable;
	if (rp2 && drawable)
	{
		rp2.colorAttachments[0].loadAction = MTLLoadActionDontCare;
		id<MTLRenderCommandEncoder> e2 = [cb renderCommandEncoderWithDescriptor:rp2];
		[e2 setRenderPipelineState:_postPSO];
		[e2 setFragmentTexture:_texB atIndex:0];
		[e2 setFragmentTexture:_ghost atIndex:1];
		[e2 setFragmentSamplerState:_sampler atIndex:0];
		[e2 setFragmentBytes:U length:sizeof (U) atIndex:0];
		[e2 setFragmentBytes:C length:sizeof (C) atIndex:1];
		[e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
		[e2 endEncoding];
		[cb presentDrawable:drawable];
	}
	__weak MugenVis019Renderer* weakSelf = self;
	[cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
	  const double ms = (done.GPUEndTime - done.GPUStartTime) * 1000.0;
	  MugenVis019Renderer* strong = weakSelf;
	  if (strong && ms > 0.0 && ms < 1000.0)
		  [strong reportGPUTime:ms];
	}];
	[cb commit];

	// o frame novo passa a ser o "anterior"
	id<MTLTexture> tmp = _texA;
	_texA = _texB;
	_texB = tmp;
}

@end

// =============================================================================
#pragma mark - Configuração comum das vistas Metal
// =============================================================================
static void MVConfigureMetalView (MTKView* v, NSInteger fps)
{
	v.colorPixelFormat = kMVViewPixelFormat;
	v.clearColor = MTLClearColorMake (0, 0, 0, 1);
	v.framebufferOnly = YES;
	v.preferredFramesPerSecond = fps;
	v.enableSetNeedsDisplay = NO;
	v.paused = NO;
}

// =============================================================================
#pragma mark - Tela: vista Metal onde se pode desenhar (rato, trackpad, caneta)
// =============================================================================
@interface MugenVis019CanvasView : MTKView
- (void)setInkPlugin:(MugenVisualizer*)plugin;
@property (nonatomic, copy) void (^messageHandler) (NSString* message); // mensagens curtas (opcional)
// teclas (Tab, setas, D…): devolve YES se a tecla foi usada (opcional)
@property (nonatomic, copy) BOOL (^keyHandler) (NSEvent* event);
// NO = parado de vez (editor a fechar): a visibilidade já não o volta a ligar
@property (nonatomic) BOOL allowRun;
@end

@implementation MugenVis019CanvasView
{
	MugenVisualizer* _inkPlugin; // não é dono
	__weak NSWindow* _observedWindow;
}

// --- Poupança: parar de desenhar quando a janela não se vê ------------------
// (minimizada, escondida atrás de outras, noutro Space, ecrã desligado...)
- (void)viewWillMoveToWindow:(NSWindow*)newWindow
{
	if (_observedWindow)
		[[NSNotificationCenter defaultCenter] removeObserver:self
		                                                name:NSWindowDidChangeOcclusionStateNotification
		                                              object:_observedWindow];
	_observedWindow = newWindow;
	if (newWindow)
		[[NSNotificationCenter defaultCenter] addObserver:self
		                                         selector:@selector (occlusionChanged:)
		                                             name:NSWindowDidChangeOcclusionStateNotification
		                                           object:newWindow];
	[super viewWillMoveToWindow:newWindow];
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	[self occlusionChanged:nil];
}

- (void)occlusionChanged:(NSNotification*)note
{
	if (!self.allowRun)
	{
		self.paused = YES;
		return;
	}
	const BOOL visible = self.window && (self.window.occlusionState & NSWindowOcclusionStateVisible) != 0;
	if (self.paused == visible)
		self.paused = !visible;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setInkPlugin:(MugenVisualizer*)plugin
{
	_inkPlugin = plugin;
}

- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

// Ao clicar nos visuais, eles passam a receber as teclas (Tab, setas, D)
- (BOOL)acceptsFirstResponder { return self.keyHandler != nil; }

- (void)keyDown:(NSEvent*)event
{
	if (self.keyHandler && self.keyHandler (event))
		return;
	[super keyDown:event];
}

// cursor em cruz por cima dos visuais
- (void)resetCursorRects
{
	[self addCursorRect:self.bounds cursor:[NSCursor crosshairCursor]];
}

- (void)addInkFromEvent:(NSEvent*)event start:(BOOL)start
{
	if (!_inkPlugin)
		return;
	const NSRect b = self.bounds;
	if (b.size.width < 1.0 || b.size.height < 1.0)
		return;
	const NSPoint loc = [self convertPoint:event.locationInWindow fromView:nil];
	// rato normal = 1; trackpad Force Touch e tablets dão a pressão real
	float pressure = event.pressure;
	if (pressure <= 0.f)
		pressure = 1.f;
	_inkPlugin->uiInkPoint ((float)(loc.x / b.size.width), (float)(1.0 - loc.y / b.size.height), pressure, start);
}

- (void)mouseDown:(NSEvent*)event
{
	[self addInkFromEvent:event start:YES];
}

- (void)mouseDragged:(NSEvent*)event
{
	[self addInkFromEvent:event start:NO];
}

// --- arrastar imagens para cima dos visuais ---------------------------------
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
	NSPasteboard* pb = sender.draggingPasteboard;
	const BOOL ok = [pb canReadObjectForClasses:@[ [NSURL class] ]
	                                    options:@{NSPasteboardURLReadingFileURLsOnlyKey : @YES,
	                                              NSPasteboardURLReadingContentsConformToTypesKey : [NSImage imageTypes]}] ||
	                [NSImage canInitWithPasteboard:pb];
	return (ok && _inkPlugin) ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
	if (!_inkPlugin)
		return NO;
	NSImage* img = MVImageFromPasteboard (sender.draggingPasteboard);
	NSString* msg = MVIngestImage (_inkPlugin, img);
	if (self.messageHandler)
		self.messageHandler (msg);
	return img != nil;
}

// --- ⌘V cola a imagem do clipboard ------------------------------------------
- (BOOL)performKeyEquivalent:(NSEvent*)event
{
	const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
	if (_inkPlugin && mods == NSEventModifierFlagCommand &&
	    [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"v"])
	{
		NSImage* img = MVImageFromPasteboard ([NSPasteboard generalPasteboard]);
		if (img)
		{
			NSString* msg = MVIngestImage (_inkPlugin, img);
			if (self.messageHandler)
				self.messageHandler (msg);
			return YES;
		}
	}
	return [super performKeyEquivalent:event];
}

@end

// =============================================================================
#pragma mark - Janela Palco (só visuais, para ecrã inteiro / projetor)
// =============================================================================
@interface MugenVis019StageView : MugenVis019CanvasView
@end

@implementation MugenVis019StageView

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (BOOL)isFullScreen
{
	return self.window && (self.window.styleMask & NSWindowStyleMaskFullScreen) != 0;
}

- (void)keyDown:(NSEvent*)event
{
	NSString* chars = event.charactersIgnoringModifiers.lowercaseString;
	if ([chars isEqualToString:@"f"])
	{
		[self.window toggleFullScreen:nil];
		return;
	}
	if (event.keyCode == 53 && [self isFullScreen]) // Esc
	{
		[self.window toggleFullScreen:nil];
		return;
	}
	[super keyDown:event];
}

- (void)mouseDown:(NSEvent*)event
{
	if (event.clickCount >= 2)
	{
		[self.window toggleFullScreen:nil];
		return;
	}
	[super mouseDown:event];
}

// Em ecrã inteiro, o cursor esconde-se 2 s depois de o rato parar
- (void)hideCursorIfFullScreen
{
	if ([self isFullScreen])
		[NSCursor setHiddenUntilMouseMoves:YES];
}

- (void)mouseMoved:(NSEvent*)event
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector (hideCursorIfFullScreen) object:nil];
	[self performSelector:@selector (hideCursorIfFullScreen) withObject:nil afterDelay:2.0];
	[super mouseMoved:event];
}

- (void)stopCursorTimer
{
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector (hideCursorIfFullScreen) object:nil];
}

@end

//------------------------------------------------------------------------------
@interface MugenVis019Stage : NSObject <NSWindowDelegate>
- (instancetype)initWithPlugin:(MugenVisualizer*)plugin onClose:(void (^)(void))onClose;
- (void)show;
- (void)close;
- (void)setKeyHandler:(BOOL (^)(NSEvent* event))handler; // setas e D também no Palco
- (void)setFPS:(NSInteger)fps;
@end

@implementation MugenVis019Stage
{
	NSWindow* _window;
	MugenVis019StageView* _view;
	MugenVis019Renderer* _renderer;
	void (^_onClose) (void);
	BOOL _closed;
}

- (instancetype)initWithPlugin:(MugenVisualizer*)plugin onClose:(void (^)(void))onClose
{
	self = [super init];
	if (!self)
		return nil;

	_onClose = [onClose copy];
	_closed = NO;

	const NSRect frame = NSMakeRect (0, 0, 1280, 720);
	_window = [[NSWindow alloc] initWithContentRect:frame
	                                      styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
	                                                 NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable)
	                                        backing:NSBackingStoreBuffered
	                                          defer:NO];
	_window.releasedWhenClosed = NO;
	_window.title = @"Mugen Visualizer — Palco  (F ou duplo-clique: ecrã inteiro)";
	_window.collectionBehavior = NSWindowCollectionBehaviorFullScreenPrimary;
	_window.backgroundColor = [NSColor blackColor];
	_window.acceptsMouseMovedEvents = YES;
	_window.delegate = self;

	_view = [[MugenVis019StageView alloc] initWithFrame:frame device:MTLCreateSystemDefaultDevice ()];
	MVConfigureMetalView (_view, 60);
	[_view setInkPlugin:plugin];
	[_view registerForDraggedTypes:@[ NSPasteboardTypeFileURL, NSPasteboardTypeTIFF, NSPasteboardTypePNG ]];
	_renderer = [[MugenVis019Renderer alloc] initWithPlugin:plugin view:_view];
	_view.delegate = _renderer;
	_view.allowRun = YES;
	_window.contentView = _view;
	[_window center];
	return self;
}

- (void)setKeyHandler:(BOOL (^)(NSEvent* event))handler
{
	_view.keyHandler = handler;
}

- (void)setFPS:(NSInteger)fps
{
	if (_view.preferredFramesPerSecond != fps)
		_view.preferredFramesPerSecond = fps;
}

- (void)show
{
	[_window makeKeyAndOrderFront:nil];
	[_window makeFirstResponder:_view];
}

- (void)teardown
{
	if (_closed)
		return;
	_closed = YES;
	[_view stopCursorTimer];
	[_view setInkPlugin:nullptr];
	_view.keyHandler = nil;
	_view.allowRun = NO;
	_view.paused = YES;
	_view.delegate = nil;
	[_renderer detach];
	_window.delegate = nil;
}

// Fechar a partir do plugin (editor fechado, plugin removido)
- (void)close
{
	MugenVis019Stage* keepAlive = self; // garante que o objeto vive até ao fim deste método
	_onClose = nil;
	[keepAlive teardown];
	[_window orderOut:nil];
	[_window close];
}

// O utilizador fechou a janela
- (void)windowWillClose:(NSNotification*)notification
{
	MugenVis019Stage* keepAlive = self;
	[keepAlive teardown];
	void (^cb) (void) = _onClose;
	_onClose = nil;
	if (cb)
		cb ();
}

@end

// =============================================================================
#pragma mark - Galeria de cenas (Tab): grelha com pré-visualizações ao vivo
// =============================================================================
// Vista com o eixo Y para baixo (mais simples para grelhas)
@interface MugenVis019FlippedView : NSView
@end

@implementation MugenVis019FlippedView
- (BOOL)isFlipped { return YES; }
@end

//------------------------------------------------------------------------------
// Um quadrado da galeria: pré-visualização ao vivo + "N · Nome"
@interface MugenVis019SceneTile : NSView
- (instancetype)initWithScene:(int)scene plugin:(MugenVisualizer*)plugin device:(id<MTLDevice>)device;
- (void)shutdown;
- (void)setCurrent:(BOOL)current note:(NSString*)note;
- (void)setRunning:(BOOL)running;
@property (nonatomic, readonly) int scene;
@property (nonatomic, copy) void (^onPick) (int scene);
@end

@implementation MugenVis019SceneTile
{
	MTKView* _preview;
	MugenVis019Renderer* _renderer;
	NSTextField* _label;
	NSTextField* _noteLabel;
	NSTrackingArea* _tracking;
	BOOL _current;
	BOOL _hover;
}

static const CGFloat kTileLabelH = 24.0;

- (BOOL)isFlipped { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (instancetype)initWithScene:(int)scene plugin:(MugenVisualizer*)plugin device:(id<MTLDevice>)device
{
	self = [super initWithFrame:NSMakeRect (0, 0, 200, 140)];
	if (!self)
		return nil;
	_scene = scene;
	self.wantsLayer = YES;
	self.layer.cornerRadius = 9.0;
	self.layer.masksToBounds = YES;
	self.layer.backgroundColor = MVColor (0.03, 0.03, 0.04).CGColor;
	self.layer.borderWidth = 1.0;

	_preview = [[MTKView alloc] initWithFrame:NSZeroRect device:device];
	MVConfigureMetalView (_preview, 12);   // 12 imagens/s chega para pré-visualizar
	_preview.autoResizeDrawable = NO;       // resolução escolhida em -layoutTile
	_preview.drawableSize = CGSizeMake (16, 9);
	[self addSubview:_preview];
	_renderer = [[MugenVis019Renderer alloc] initWithPlugin:plugin view:_preview];
	_renderer.forcedScene = scene;
	_preview.delegate = _renderer;

	NSString* title = [NSString stringWithFormat:@"%d · %@", scene + 1, MVString (Mugen::kSceneNames[scene])];
	_label = [NSTextField labelWithString:title];
	_label.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
	_label.textColor = MVColor (0.88, 0.88, 0.93);
	_label.lineBreakMode = NSLineBreakByTruncatingTail;
	[self addSubview:_label];

	_noteLabel = [NSTextField labelWithString:@""];
	_noteLabel.font = [NSFont systemFontOfSize:10];
	_noteLabel.textColor = MVColor (1, 1, 1, 0.55);
	_noteLabel.alignment = NSTextAlignmentCenter;
	_noteLabel.hidden = YES;
	[self addSubview:_noteLabel];

	[self refreshBorder];
	return self;
}

- (void)setRunning:(BOOL)running
{
	if (_renderer && _preview.paused == running)
		_preview.paused = !running;
}

- (void)shutdown
{
	_preview.paused = YES;
	_preview.delegate = nil;
	[_renderer detach];
	_renderer = nil;
	self.onPick = nil;
}

- (void)setFrame:(NSRect)frame
{
	[super setFrame:frame];
	[self layoutTile];
}

- (void)layoutTile
{
	const NSRect b = self.bounds;
	const CGFloat ph = std::max<CGFloat> (1.0, b.size.height - kTileLabelH);
	_preview.frame = NSMakeRect (0, 0, b.size.width, ph);
	// resolução reduzida: a galeria tem muitas vistas ao mesmo tempo
	const CGFloat scale = std::clamp<CGFloat> ((self.window ? self.window.backingScaleFactor : 2.0) * 0.75, 1.0, 1.5);
	_preview.drawableSize = CGSizeMake (std::max (8.0, std::floor (b.size.width * scale)), std::max (8.0, std::floor (ph * scale)));
	_label.frame = NSMakeRect (8, ph + 4, b.size.width - 16, 16);
	_noteLabel.frame = NSMakeRect (6, ph * 0.5 - 8, b.size.width - 12, 16);
}

- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	[self layoutTile];
}

- (void)setCurrent:(BOOL)current note:(NSString*)note
{
	const BOOL hasNote = note.length > 0;
	if (_noteLabel.hidden == hasNote || (hasNote && ![_noteLabel.stringValue isEqualToString:note]))
	{
		_noteLabel.stringValue = note ?: @"";
		_noteLabel.hidden = !hasNote;
	}
	if (_current == current)
		return;
	_current = current;
	[self refreshBorder];
}

- (void)refreshBorder
{
	if (_current)
	{
		self.layer.borderColor = MVColor (0.98, 0.78, 0.38).CGColor; // dourado = cena atual
		self.layer.borderWidth = 2.0;
		_label.textColor = MVColor (1.0, 0.86, 0.55);
	}
	else if (_hover)
	{
		self.layer.borderColor = MVColor (1, 1, 1, 0.55).CGColor;
		self.layer.borderWidth = 1.5;
		_label.textColor = MVColor (1, 1, 1);
	}
	else
	{
		self.layer.borderColor = MVColor (1, 1, 1, 0.08).CGColor;
		self.layer.borderWidth = 1.0;
		_label.textColor = MVColor (0.80, 0.80, 0.86);
	}
}

- (void)updateTrackingAreas
{
	[super updateTrackingAreas];
	if (_tracking)
		[self removeTrackingArea:_tracking];
	_tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
	                                         options:(NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways |
	                                                  NSTrackingInVisibleRect)
	                                           owner:self
	                                        userInfo:nil];
	[self addTrackingArea:_tracking];
}

- (void)mouseEntered:(NSEvent*)event
{
	_hover = YES;
	[self refreshBorder];
}

- (void)mouseExited:(NSEvent*)event
{
	_hover = NO;
	[self refreshBorder];
}

// o clique é do quadrado inteiro (não da vista Metal lá dentro)
- (NSView*)hitTest:(NSPoint)point
{
	return [super hitTest:point] ? self : nil;
}

- (void)resetCursorRects
{
	[self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
}

- (void)mouseDown:(NSEvent*)event
{
	if (self.onPick)
		self.onPick (_scene);
}

@end

//------------------------------------------------------------------------------
// A galeria: escurece o plugin e mostra um cartão com as 13 cenas
@interface MugenVis019Gallery : NSView
- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin device:(id<MTLDevice>)device;
- (void)shutdown;
- (void)setCurrentScene:(int)scene hasImage:(BOOL)hasImage;
- (void)updateTileVisibility;   // pára as pré-visualizações que estão fora da área visível
@property (nonatomic, copy) void (^onPick) (int scene);
@property (nonatomic, copy) void (^onShuffle) (void);
@property (nonatomic, copy) void (^onClose) (void);
@property (nonatomic, copy) BOOL (^keyHandler) (NSEvent* event);
@end

@implementation MugenVis019Gallery
{
	MugenVis019FlippedView* _card;
	NSTextField* _title;
	NSTextField* _subtitle;
	NSScrollView* _scroll;
	MugenVis019FlippedView* _grid;
	NSMutableArray<MugenVis019SceneTile*>* _tiles;
	NSButton* _shuffleButton;
	NSButton* _closeButton;
	NSTextField* _footHint;
}

static const CGFloat kGalHeaderH = 54.0;
static const CGFloat kGalFooterH = 50.0;
static const CGFloat kGalPad = 18.0;
static const CGFloat kGalGap = 12.0;

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin device:(id<MTLDevice>)device
{
	self = [super initWithFrame:frame];
	if (!self)
		return nil;
	self.wantsLayer = YES;
	self.layer.backgroundColor = MVColor (0, 0, 0, 0.55).CGColor;
	self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];

	_card = [[MugenVis019FlippedView alloc] initWithFrame:NSZeroRect];
	_card.wantsLayer = YES;
	_card.layer.backgroundColor = MVColor (0.065, 0.065, 0.08, 0.95).CGColor;
	_card.layer.cornerRadius = 14.0;
	_card.layer.borderWidth = 1.0;
	_card.layer.borderColor = MVColor (1, 1, 1, 0.10).CGColor;
	[self addSubview:_card];

	_title = [NSTextField labelWithString:@"CENAS"];
	_title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightBold];
	_title.textColor = MVColor (0.95, 0.95, 0.98);
	[_card addSubview:_title];

	_subtitle = [NSTextField labelWithString:@"Clica numa cena para mudar (com a Transição escolhida)  ·  ← → muda  ·  Tab ou Esc fecha"];
	_subtitle.font = [NSFont systemFontOfSize:11];
	_subtitle.textColor = MVColor (0.70, 0.68, 0.80);
	_subtitle.lineBreakMode = NSLineBreakByTruncatingTail;
	[_card addSubview:_subtitle];

	_scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
	_scroll.drawsBackground = NO;
	_scroll.hasVerticalScroller = YES;
	_scroll.hasHorizontalScroller = NO;
	_scroll.autohidesScrollers = YES;
	_scroll.scrollerStyle = NSScrollerStyleOverlay;
	_scroll.borderType = NSNoBorder;
	_grid = [[MugenVis019FlippedView alloc] initWithFrame:NSZeroRect];
	_scroll.documentView = _grid;
	[_card addSubview:_scroll];

	_tiles = [NSMutableArray array];
	__weak MugenVis019Gallery* weakSelf = self;
	for (int k = 0; k < Mugen::kNumScenes; ++k)
	{
		MugenVis019SceneTile* tile = [[MugenVis019SceneTile alloc] initWithScene:k plugin:plugin device:device];
		tile.onPick = ^(int scene) {
		  MugenVis019Gallery* g = weakSelf;
		  if (g && g.onPick)
			  g.onPick (scene);
		};
		[_grid addSubview:tile];
		[_tiles addObject:tile];
	}

	_shuffleButton = [NSButton buttonWithTitle:@"🎲  Cena aleatória" target:self action:@selector (shuffleClicked:)];
	_shuffleButton.controlSize = NSControlSizeRegular;
	_shuffleButton.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
	[_card addSubview:_shuffleButton];

	_closeButton = [NSButton buttonWithTitle:@"Fechar" target:self action:@selector (closeClicked:)];
	_closeButton.controlSize = NSControlSizeRegular;
	_closeButton.font = [NSFont systemFontOfSize:12];
	[_card addSubview:_closeButton];

	_footHint = [NSTextField labelWithString:@"Tab · cenas    ← → · anterior / seguinte    D · aleatório    ⇧D · imagem aleatória    C · controlos"];
	_footHint.font = [NSFont systemFontOfSize:10];
	_footHint.textColor = MVColor (1, 1, 1, 0.40);
	_footHint.lineBreakMode = NSLineBreakByTruncatingTail;
	[_card addSubview:_footHint];

	[self doLayout];
	return self;
}

- (void)shutdown
{
	for (MugenVis019SceneTile* t in _tiles)
		[t shutdown];
	self.onPick = nil;
	self.onShuffle = nil;
	self.onClose = nil;
	self.keyHandler = nil;
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize
{
	[self doLayout];
}

- (void)doLayout
{
	const NSRect b = self.bounds;
	const CGFloat cardW = std::max<CGFloat> (300.0, std::min<CGFloat> (b.size.width - 48.0, 980.0));
	const int cols = cardW >= 820.0 ? 5 : (cardW >= 440.0 ? 3 : 2);   // 5 cenas: 1 fila larga ou 3+2
	const int rows = (Mugen::kNumScenes + cols - 1) / cols;
	const CGFloat innerW = cardW - kGalPad * 2.0;
	const CGFloat tileW = std::floor ((innerW - kGalGap * (cols - 1)) / cols);
	const CGFloat tileH = std::floor (tileW * 9.0 / 16.0) + kTileLabelH;
	const CGFloat gridH = rows * tileH + (rows - 1) * kGalGap + 4.0;
	const CGFloat cardH = std::max<CGFloat> (220.0, std::min<CGFloat> (b.size.height - 40.0, kGalHeaderH + gridH + kGalFooterH + 6.0));

	_card.frame = NSMakeRect (std::floor ((b.size.width - cardW) * 0.5), std::floor ((b.size.height - cardH) * 0.5), cardW, cardH);
	_title.frame = NSMakeRect (kGalPad, 14, 120, 18);
	_subtitle.frame = NSMakeRect (kGalPad, 33, innerW, 15);

	const CGFloat scrollH = std::max<CGFloat> (40.0, cardH - kGalHeaderH - kGalFooterH);
	_scroll.frame = NSMakeRect (kGalPad - 2, kGalHeaderH, innerW + 4, scrollH);
	_grid.frame = NSMakeRect (0, 0, innerW + 4, gridH);
	for (NSUInteger i = 0; i < _tiles.count; ++i)
	{
		const int r = (int)i / cols;
		const int c = (int)i % cols;
		_tiles[i].frame = NSMakeRect (2 + c * (tileW + kGalGap), 2 + r * (tileH + kGalGap), tileW, tileH);
	}

	const CGFloat fy = cardH - kGalFooterH + 12;
	_closeButton.frame = NSMakeRect (cardW - kGalPad - 90, fy, 90, 26);
	_shuffleButton.frame = NSMakeRect (cardW - kGalPad - 90 - 8 - 150, fy, 150, 26);
	_footHint.frame = NSMakeRect (kGalPad, fy + 6, std::max<CGFloat> (0.0, cardW - kGalPad * 2 - 260), 14);
	_footHint.hidden = cardW < 620.0;
}

- (void)setCurrentScene:(int)scene hasImage:(BOOL)hasImage
{
	for (MugenVis019SceneTile* t in _tiles)
	{
		NSString* note = (t.scene == Mugen::kSceneImage && !hasImage) ? @"arrasta ou cola (⌘V) uma imagem" : nil;
		[t setCurrent:(t.scene == scene) note:note];
	}
}

- (void)updateTileVisibility
{
	const NSRect visible = _scroll.contentView.documentVisibleRect;
	for (MugenVis019SceneTile* t in _tiles)
		[t setRunning:NSIntersectsRect (NSInsetRect (t.frame, -4, -4), visible)];
}

- (void)shuffleClicked:(id)sender
{
	if (self.onShuffle)
		self.onShuffle ();
}

- (void)closeClicked:(id)sender
{
	if (self.onClose)
		self.onClose ();
}

// clique fora do cartão = fechar
- (void)mouseDown:(NSEvent*)event
{
	const NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
	if (!NSPointInRect (p, _card.frame) && self.onClose)
		self.onClose ();
}

- (void)scrollWheel:(NSEvent*)event
{
	[_scroll scrollWheel:event]; // rodar o scroll em qualquer parte do cartão
}

- (void)keyDown:(NSEvent*)event
{
	if (self.keyHandler && self.keyHandler (event))
		return;
	[super keyDown:event];
}

@end

// =============================================================================
#pragma mark - Slider com duplo-clique para repor
// =============================================================================
@interface MugenVis019Slider : NSSlider
@property (nonatomic) double defaultValue;
@end

@implementation MugenVis019Slider

- (void)mouseDown:(NSEvent*)event
{
	if (event.clickCount >= 2)
	{
		self.doubleValue = self.defaultValue;
		[self sendAction:self.action to:self.target];
		return;
	}
	[super mouseDown:event];
}

@end

// =============================================================================
#pragma mark - Vista principal (visuais + painel de controlos)
// =============================================================================
@interface MugenVis019MainView : NSView <NSMenuDelegate>
- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin;
- (void)detach;
// Pede à DAW para mudar o tamanho da janela do plugin; devolve NO se ela não deixar
@property (nonatomic, copy) BOOL (^resizeRequest) (CGFloat width, CGFloat height);
@end

@implementation MugenVis019MainView
{
	MugenVisualizer* _plugin;
	MugenVis019CanvasView* _mtk;
	MugenVis019Renderer* _renderer;
	MugenVis019Stage* _stage;
	NSView* _panel;
	NSTextField* _title;
	NSTextField* _credit;
	NSButton* _stageButton;
	NSButton* _diceButton;                     // 🎲 aleatório
	NSTextField* _colorsLabel;
	NSMutableArray<NSColorWell*>* _wells;      // editor da paleta Personalizada
	NSTextField* _memLabel;
	NSMutableArray<NSButton*>* _memButtons;    // memórias A–H
	int _memCache[Mugen::kNumMemories];        // estado desenhado (cheia/selecionada)
	NSButton* _saveMemButton;
	NSPopUpButton* _library;                   // menu Biblioteca
	NSPopUpButton* _imageMenu;                 // menu Imagem
	NSButton* _imageDice;                      // 🎲 Imagem (só aparece com imagem)
	NSView* _strip;                            // "‹ 3 · Órbita ›" por cima dos visuais
	NSButton* _stripPrev;
	NSButton* _stripName;                      // abre a galeria
	NSButton* _stripNext;
	NSTextField* _stripHint;                   // atalhos de teclado
	int _stripScene;
	MugenVis019Gallery* _gallery;              // nil = fechada
	NSView* _ctrlStrip;                        // botão "⚙ Controlos" por cima dos visuais
	NSButton* _ctrlButton;
	BOOL _panelVisible;                        // painel de controlos à vista?
	BOOL _panelDocked;                         // a janela cresceu para o painel caber por baixo?
	double _lastSignalTime;                    // último instante com som (para o modo repouso)
	NSTextField* _imgSection;                  // 0.0.16: linha de informação do separador aberto
	NSSegmentedControl* _tabs;                 // 0.0.16: separadores Cena · Extra · Cor e luz · Câmara · Som · Efeitos · Sistema
	int _tab;                                  // separador aberto (ParamGroup)
	NSMutableArray<NSTextField*>* _helps;      // frase de ajuda por baixo de cada controlo
	NSMutableArray<NSButton*>* _locks;         // 0.0.16: cadeado de cada controlo (o aleatório não mexe)
	NSButton* _tabDice;                        // 🎲 só este separador
	NSButton* _tabReset;                       // ↺ repor este separador
	NSButton* _resetButton;                    // ↺ repor tudo (cabeçalho)
	NSButton* _sceneDice;                      // 0.0.18: 🎲 Cena + look (separador Cena)
	NSButton* _sceneOnlyDice;                  // 0.0.18: 🎲 só a cena
	int _applyKey;                             // estado que decide que controlos ficam apagados
	NSButton* _imgPasteButton;
	NSButton* _imgClearButton;
	NSButton* _imgRandomButton;
	int _sectionScene;                        // 0.0.15: cena cuja secção própria aparece no painel (-1 = nenhuma)
	BOOL _idle;                                // sem som há uns segundos → menos imagens por segundo
	int _perfMode;
	NSString* _toast;                          // mensagem curta no canto
	double _toastUntil;
	uint32_t _wellRGB[Mugen::kNumCustomColors];
	NSTextField* _info;
	NSTextField* _errorLabel;
	NSMutableArray<NSControl*>* _controls;     // um por parâmetro visível
	NSMutableArray<NSTextField*>* _labels;     // nome (+ valor) por cima de cada controlo
	NSTimer* _syncTimer;
	NSMutableIndexSet* _editing;               // parâmetros a ser arrastados agora
	double _lastUserEdit[Mugen::kNumParams];
}

static const CGFloat kPanelHeaderH = 28.0;
static const CGFloat kRowH = 46.0;
static const CGFloat kMemRowH = 30.0;
static const CGFloat kCellMinW = 112.0;
static const CGFloat kTabsH = 30.0;      // 0.0.16: separadores
static const CGFloat kInfoH = 24.0;      // linha de informação do separador
static const CGFloat kCellH = 74.0;      // nome + controlo + 2 linhas de ajuda
static const CGFloat kCellMinW2 = 150.0;

- (BOOL)isFlipped { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

// ao abrir o editor, os visuais ficam logo prontos para as teclas (Tab, ← →, D)
- (void)viewDidMoveToWindow
{
	[super viewDidMoveToWindow];
	if (!self.window)
		return;
	__weak MugenVis019MainView* weakSelf = self;
	dispatch_async (dispatch_get_main_queue (), ^{
	  MugenVis019MainView* m = weakSelf;
	  if (m && m.window && m->_plugin && !m->_gallery)
		  [m.window makeFirstResponder:m->_mtk];
	});
}

- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin
{
	self = [super initWithFrame:frame];
	if (!self)
		return nil;

	_plugin = plugin;
	_controls = [NSMutableArray array];
	_labels = [NSMutableArray array];
	_helps = [NSMutableArray array];
	_locks = [NSMutableArray array];
	_applyKey = -1;
	_editing = [NSMutableIndexSet indexSet];
	for (int i = 0; i < (int)Mugen::kNumParams; ++i)
		_lastUserEdit[i] = 0.0;

	self.wantsLayer = YES;
	self.layer.backgroundColor = MVColor (0.03, 0.03, 0.04).CGColor;
	self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.autoresizesSubviews = YES;

	// --- área dos visuais ----------------------------------------------------
	id<MTLDevice> device = MTLCreateSystemDefaultDevice ();
	_mtk = [[MugenVis019CanvasView alloc] initWithFrame:NSZeroRect device:device];
	[_mtk setInkPlugin:plugin];
	[_mtk registerForDraggedTypes:@[ NSPasteboardTypeFileURL, NSPasteboardTypeTIFF, NSPasteboardTypePNG ]];
	__weak MugenVis019MainView* weakMain = self;
	_mtk.messageHandler = ^(NSString* message) {
	  [weakMain showToast:message];
	};
	_mtk.keyHandler = ^BOOL (NSEvent* event) {
	  MugenVis019MainView* m = weakMain;
	  return m ? [m handleKey:event stage:NO] : NO;
	};
	_panelVisible = (plugin && plugin->uiPanelVisible) ? YES : NO;
	_lastSignalTime = CACurrentMediaTime ();
	_idle = NO;
	_perfMode = -1;
	_panelDocked = (plugin && plugin->uiPanelDocked) ? YES : NO;
	MVConfigureMetalView (_mtk, 60);
	[self addSubview:_mtk];

	_renderer = [[MugenVis019Renderer alloc] initWithPlugin:plugin view:_mtk];
	_mtk.delegate = _renderer;
	_mtk.allowRun = YES;

	_info = [self makeLabel:@"" size:11 weight:NSFontWeightMedium];
	_info.textColor = MVColor (1, 1, 1, 0.75);
	[self addSubview:_info];

	_errorLabel = [self makeLabel:@"" size:12 weight:NSFontWeightRegular];
	_errorLabel.textColor = MVColor (1.0, 0.45, 0.45);
	_errorLabel.maximumNumberOfLines = 0;
	_errorLabel.hidden = YES;
	[self addSubview:_errorLabel];
	if ([_renderer errorText])
	{
		_errorLabel.stringValue = [_renderer errorText];
		_errorLabel.hidden = NO;
	}

	// --- painel --------------------------------------------------------------
	_panel = [[NSView alloc] initWithFrame:NSZeroRect];
	_panel.wantsLayer = YES;
	_panel.layer.backgroundColor = MVColor (0.075, 0.075, 0.09).CGColor;
	_panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
	[self addSubview:_panel];
	[self registerForDraggedTypes:@[ NSPasteboardTypeFileURL, NSPasteboardTypeTIFF, NSPasteboardTypePNG ]];

	_title = [self makeLabel:@"MUGEN VISUALIZER" size:12 weight:NSFontWeightBold];
	_title.textColor = MVColor (0.92, 0.92, 0.96);
	[_panel addSubview:_title];

	_credit = [self makeLabel:@"Made by Mugen  ·  v" VERSION_STR size:11 weight:NSFontWeightRegular];
	_credit.textColor = MVColor (0.65, 0.62, 0.78);
	_credit.alignment = NSTextAlignmentRight;
	[_panel addSubview:_credit];

	_stageButton = [NSButton buttonWithTitle:@"Abrir Palco" target:self action:@selector (toggleStage:)];
	_stageButton.controlSize = NSControlSizeSmall;
	_stageButton.font = [NSFont systemFontOfSize:11];
	_stageButton.toolTip = @"Janela só com os visuais, para ecrã inteiro ou projetor";

	// --- 🎲 aleatório -----------------------------------------------------------
	_diceButton = [NSButton buttonWithTitle:@"🎲" target:self action:@selector (diceClicked:)];
	_diceButton.controlSize = NSControlSizeSmall;
	_diceButton.font = [NSFont systemFontOfSize:13];
	_diceButton.toolTip = @"Aleatório: um look novo, nunca repetido (com a Transição escolhida). "
	                      @"Alt+clique: mantém a cena. Os controlos com 🔒 nunca mudam. Botão direito: mais opções, Desfazer, Repor.";
	NSMenu* diceMenu = [[NSMenu alloc] initWithTitle:@""];
	diceMenu.autoenablesItems = NO;
	diceMenu.delegate = self;
	_diceButton.menu = diceMenu;
	[_panel addSubview:_diceButton];
	[_panel addSubview:_stageButton];

	// --- 0.0.16: ↺ Repor e 🎲/↺ do separador ----------------------------------
	_resetButton = [NSButton buttonWithTitle:@"↺" target:self action:@selector (resetAllClicked:)];
	_resetButton.controlSize = NSControlSizeSmall;
	_resetButton.font = [NSFont systemFontOfSize:13];
	_resetButton.toolTip = @"Repor: todos os controlos voltam ao ponto de partida desta cena (menos a cena e os que têm cadeado). "
	                       @"Desfaz-se com o botão direito do 🎲.";
	[_panel addSubview:_resetButton];
	_tabDice = [NSButton buttonWithTitle:@"🎲" target:self action:@selector (tabDiceClicked:)];
	_tabReset = [NSButton buttonWithTitle:@"↺ Repor" target:self action:@selector (tabResetClicked:)];
	for (NSButton* b in @[ _tabDice, _tabReset ])
	{
		b.controlSize = NSControlSizeSmall;
		b.font = [NSFont systemFontOfSize:11];
		[_panel addSubview:b];
	}
	_tabReset.toolTip = @"Os controlos deste separador voltam ao ponto de partida desta cena (menos os que têm cadeado)";
	_sceneDice = [NSButton buttonWithTitle:@"🎲 Cena + look" target:self action:@selector (sceneDiceClicked:)];
	_sceneOnlyDice = [NSButton buttonWithTitle:@"🎲 Só a cena" target:self action:@selector (sceneOnlyDiceClicked:)];
	for (NSButton* b in @[ _sceneDice, _sceneOnlyDice ])
	{
		b.controlSize = NSControlSizeSmall;
		b.font = [NSFont systemFontOfSize:11];
		[_panel addSubview:b];
	}
	_sceneDice.toolTip = @"Passa para outra cena ao calhas e sorteia todos os efeitos para ela (respeita os cadeados)";
	_sceneOnlyDice.toolTip = @"Passa para outra cena ao calhas e mantém os efeitos como estão";

	// --- editor de paleta: 4 cores ------------------------------------------
	_colorsLabel = [self makeLabel:@"Cores" size:10 weight:NSFontWeightMedium];
	_colorsLabel.textColor = MVColor (0.75, 0.75, 0.82);
	[_panel addSubview:_colorsLabel];
	_wells = [NSMutableArray array];
	for (int k = 0; k < Mugen::kNumCustomColors; ++k)
	{
		NSColorWell* well = [[NSColorWell alloc] initWithFrame:NSMakeRect (0, 0, 26, 20)];
		well.tag = k;
		well.target = self;
		well.action = @selector (colorWellChanged:);
		well.toolTip = [NSString stringWithFormat:@"Cor %d da paleta Personalizada (escolher uma cor muda a paleta para Personalizada)", k + 1];
		_wellRGB[k] = plugin ? plugin->customColor (k) : Mugen::kDefaultCustomColors[k];
		well.color = [self colorFromRGB:_wellRGB[k]];
		[_panel addSubview:well];
		[_wells addObject:well];
	}

	// --- memórias A–H, Guardar e Biblioteca ---------------------------------
	_memLabel = [self makeLabel:@"Memórias" size:10 weight:NSFontWeightMedium];
	_memLabel.textColor = MVColor (0.75, 0.75, 0.82);
	[_panel addSubview:_memLabel];
	_memButtons = [NSMutableArray array];
	for (int k = 0; k < Mugen::kNumMemories; ++k)
	{
		NSButton* b = [NSButton buttonWithTitle:MVString (Mugen::kMemoryNames[k + 1])
		                                 target:self
		                                 action:@selector (memButtonClicked:)];
		[b setButtonType:NSButtonTypePushOnPushOff];
		b.controlSize = NSControlSizeSmall;
		b.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
		b.tag = k;
		b.toolTip = [NSString stringWithFormat:
		    @"Memória %@ — clique: chamar com transição (se estiver vazia, guarda o look atual). "
		    @"Botão direito: guardar por cima ou limpar.", MVString (Mugen::kMemoryNames[k + 1])];

		NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];
		NSMenuItem* store = [[NSMenuItem alloc]
		    initWithTitle:[NSString stringWithFormat:@"Guardar look atual em %@", MVString (Mugen::kMemoryNames[k + 1])]
		           action:@selector (memMenuStore:)
		    keyEquivalent:@""];
		store.target = self;
		store.tag = k;
		[menu addItem:store];
		NSMenuItem* clear = [[NSMenuItem alloc]
		    initWithTitle:[NSString stringWithFormat:@"Limpar %@", MVString (Mugen::kMemoryNames[k + 1])]
		           action:@selector (memMenuClear:)
		    keyEquivalent:@""];
		clear.target = self;
		clear.tag = k;
		[menu addItem:clear];
		b.menu = menu;

		[_panel addSubview:b];
		[_memButtons addObject:b];
		_memCache[k] = -1;
	}

	_saveMemButton = [NSButton buttonWithTitle:@"Guardar" target:self action:@selector (saveMemClicked:)];
	_saveMemButton.controlSize = NSControlSizeSmall;
	_saveMemButton.font = [NSFont systemFontOfSize:11];
	_saveMemButton.toolTip = @"Guarda o look atual na memória selecionada (ou na primeira vazia)";
	[_panel addSubview:_saveMemButton];

	_library = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	_library.controlSize = NSControlSizeSmall;
	_library.font = [NSFont systemFontOfSize:11];
	[_library addItemWithTitle:@"Biblioteca"];
	_library.menu.autoenablesItems = NO;
	_library.menu.delegate = self; // o menu é construído sempre que abre
	_library.toolTip = @"Presets Mugen e os teus presets guardados";
	[_panel addSubview:_library];

	_imageMenu = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
	_imageMenu.controlSize = NSControlSizeSmall;
	_imageMenu.font = [NSFont systemFontOfSize:11];
	[_imageMenu addItemWithTitle:@"Imagem"];
	_imageMenu.menu.autoenablesItems = NO;
	_imageMenu.menu.delegate = self;
	_imageMenu.toolTip = @"Arrasta uma imagem para os visuais, cola com ⌘V, ou escolhe aqui";
	[_panel addSubview:_imageMenu];

	// 🎲 Imagem: por cima dos visuais, canto inferior direito, só com imagem
	_imageDice = [NSButton buttonWithTitle:@"🎲 Imagem" target:self action:@selector (imageDiceClicked:)];
	_imageDice.controlSize = NSControlSizeRegular;
	_imageDice.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
	_imageDice.toolTip = @"Aleatório só para a imagem importada: tratamento, tingir, zoom, rotação, "
	                     @"distorção, matiz, paleta, lente, grão, glitch, simetria e feedback. Nunca repete.";
	_imageDice.hidden = YES;
	[self addSubview:_imageDice positioned:NSWindowAbove relativeTo:nil];

	// faixa da cena: ‹ anterior · nome (abre a galeria) · seguinte ›
	_stripScene = -1;
	_strip = [[NSView alloc] initWithFrame:NSZeroRect];
	_strip.wantsLayer = YES;
	_strip.layer.backgroundColor = MVColor (0, 0, 0, 0.45).CGColor;
	_strip.layer.cornerRadius = 8.0;
	_strip.layer.borderWidth = 1.0;
	_strip.layer.borderColor = MVColor (1, 1, 1, 0.10).CGColor;
	_stripPrev = [self makeStripButton:@"‹" action:@selector (stripPrev:) size:16];
	_stripPrev.toolTip = @"Cena anterior (tecla ←)";
	_stripName = [self makeStripButton:@"" action:@selector (toggleGallery:) size:12];
	_stripName.toolTip = @"Abrir a galeria de cenas (tecla Tab)";
	_stripNext = [self makeStripButton:@"›" action:@selector (stripNext:) size:16];
	_stripNext.toolTip = @"Cena seguinte (tecla →)";
	[_strip addSubview:_stripPrev];
	[_strip addSubview:_stripName];
	[_strip addSubview:_stripNext];
	[self addSubview:_strip positioned:NSWindowAbove relativeTo:nil];
	// ⚙ Controlos: mostra/esconde o painel (tecla C)
	_ctrlStrip = [[NSView alloc] initWithFrame:NSZeroRect];
	_ctrlStrip.wantsLayer = YES;
	_ctrlStrip.layer.backgroundColor = MVColor (0, 0, 0, 0.45).CGColor;
	_ctrlStrip.layer.cornerRadius = 8.0;
	_ctrlStrip.layer.borderWidth = 1.0;
	_ctrlStrip.layer.borderColor = MVColor (1, 1, 1, 0.10).CGColor;
	_ctrlButton = [self makeStripButton:@"" action:@selector (toggleControls:) size:12];
	_ctrlButton.toolTip = @"Mostrar / esconder o painel de controlos (tecla C)";
	[_ctrlStrip addSubview:_ctrlButton];
	[self addSubview:_ctrlStrip positioned:NSWindowAbove relativeTo:nil];
	[self refreshControlsButton];

	_stripHint = [self makeLabel:@"Tab · cenas   ← → · mudar   D · aleatório   C · controlos" size:10 weight:NSFontWeightRegular];
	_stripHint.textColor = MVColor (1, 1, 1, 0.45);
	_stripHint.toolTip = @"Clica primeiro nos visuais para eles receberem as teclas";
	[self addSubview:_stripHint positioned:NSWindowAbove relativeTo:nil];
	_toast = nil;
	_toastUntil = 0.0;

	for (int i = 0; i < (int)Mugen::kNumParams; ++i)
	{
		const ParamSpec& spec = Mugen::paramSpec ((ParamId)i);
		if ((int)spec.id == (int)Mugen::kParamBypass)
			continue; // o bypass é do host
		if ((int)spec.id == (int)Mugen::kParamMemory)
			continue; // a Memória tem a sua própria linha de botões A–H
		if ((int)spec.id == (int)Mugen::kParamLineStyle)
			continue; // sem uso desde a 0.0.13

		NSTextField* label = [self makeLabel:@"" size:10 weight:NSFontWeightMedium];
		label.textColor = MVColor (0.75, 0.75, 0.82);
		[_panel addSubview:label];
		[_labels addObject:label];

		// 0.0.16: frase curta por baixo do controlo (o que faz)
		NSTextField* help = [NSTextField wrappingLabelWithString:MVString (Mugen::paramHelp ((ParamId)i))];
		help.font = [NSFont systemFontOfSize:9.5];
		help.textColor = MVColor (1, 1, 1, 0.42);
		help.maximumNumberOfLines = 2;
		help.selectable = NO;
		[_panel addSubview:help];
		[_helps addObject:help];

		// 0.0.16: cadeado (só nos controlos que o aleatório pode mudar)
		NSButton* lock = [NSButton buttonWithTitle:@"🔓" target:self action:@selector (lockClicked:)];
		lock.bordered = NO;
		lock.font = [NSFont systemFontOfSize:10];
		lock.tag = i;
		lock.toolTip = @"Cadeado: o aleatório e o Repor não mexem neste controlo";
		lock.alphaValue = 0.35;
		[_panel addSubview:lock];
		[_locks addObject:lock];

		NSControl* control = nil;
		if (spec.kind == ParamKind::List)
		{
			NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
			for (int k = 0; k < spec.numItems; ++k)
				[popup addItemWithTitle:MVString (spec.items[k])];
			popup.controlSize = NSControlSizeSmall;
			popup.font = [NSFont systemFontOfSize:11];
			popup.target = self;
			popup.action = @selector (popupChanged:);
			control = popup;
		}
		else if (spec.kind == ParamKind::Toggle)
		{
			NSButton* check = [NSButton checkboxWithTitle:@"Ligado" target:self action:@selector (toggleChanged:)];
			check.controlSize = NSControlSizeSmall;
			check.font = [NSFont systemFontOfSize:11];
			control = check;
		}
		else
		{
			MugenVis019Slider* slider = [[MugenVis019Slider alloc] initWithFrame:NSZeroRect];
			slider.minValue = 0.0;
			slider.maxValue = 1.0;
			slider.doubleValue = spec.defaultNorm;
			slider.defaultValue = spec.defaultNorm;
			slider.target = self;
			slider.action = @selector (sliderChanged:);
			slider.continuous = YES;
			slider.controlSize = NSControlSizeSmall;
			[slider sendActionOn:(NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp)];
			slider.toolTip = @"Duplo-clique ou Alt+clique: repor valor original";
			control = slider;
		}
		control.tag = i;
		{
			NSString* h = MVString (Mugen::paramHelp ((ParamId)i));
			control.toolTip = spec.kind == ParamKind::List || spec.kind == ParamKind::Toggle
			                      ? h
			                      : [h stringByAppendingString:@"\nDuplo-clique ou Alt+clique: repor o valor original"];
		}
		[_panel addSubview:control];
		[_controls addObject:control];
	}

	// 0.0.16: separadores do painel
	_tabs = [NSSegmentedControl segmentedControlWithLabels:@[ @"Cena", @"Extra", @"Cor e luz", @"Câmara", @"Som", @"Efeitos", @"Sistema" ]
	                                          trackingMode:NSSegmentSwitchTrackingSelectOne
	                                                target:self
	                                                action:@selector (tabChanged:)];
	_tabs.controlSize = NSControlSizeSmall;
	_tabs.font = [NSFont systemFontOfSize:11];
	_tabs.segmentDistribution = NSSegmentDistributionFillEqually;
	[_panel addSubview:_tabs];
	_tab = plugin ? std::clamp (plugin->uiPanelTab, 0, (int)Mugen::kNumGroups - 1) : 0;

	// secção Imagem: título e botões (só aparece na cena Imagem)
	_imgSection = [self makeLabel:@"" size:10 weight:NSFontWeightMedium];
	_imgSection.textColor = MVColor (0.98, 0.80, 0.45);
	_imgSection.lineBreakMode = NSLineBreakByTruncatingTail;
	[_panel addSubview:_imgSection];
	_imgPasteButton = [NSButton buttonWithTitle:@"Colar ⌘V" target:self action:@selector (imagePaste:)];
	_imgClearButton = [NSButton buttonWithTitle:@"Limpar imagem" target:self action:@selector (imageClear:)];
	_imgRandomButton = [NSButton buttonWithTitle:@"🎲 Imagem" target:self action:@selector (imageDiceClicked:)];
	for (NSButton* b in @[ _imgPasteButton, _imgClearButton, _imgRandomButton ])
	{
		b.controlSize = NSControlSizeSmall;
		b.font = [NSFont systemFontOfSize:11];
		[_panel addSubview:b];
	}
	_imgPasteButton.toolTip = @"Cola a imagem que copiaste (também podes arrastar uma imagem para os visuais)";
	_imgClearButton.toolTip = @"Tira a imagem do projeto";
	_imgRandomButton.toolTip = @"Aleatório só para a imagem: efeito, fluxo, espelho, cores…";
	_sectionScene = plugin ? MVSectionSceneFor (Mugen::normToIndex (plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes)) : -1;
	[self refreshTabs];

	[self syncFromHost:nil];
	[self doLayout];

	// Atualiza os controlos quando o host muda parâmetros (automação)
	_syncTimer = [NSTimer timerWithTimeInterval:1.0 / 15.0
	                                     target:self
	                                   selector:@selector (syncFromHost:)
	                                   userInfo:nil
	                                    repeats:YES];
	[[NSRunLoop currentRunLoop] addTimer:_syncTimer forMode:NSRunLoopCommonModes];

	return self;
}

- (NSTextField*)makeLabel:(NSString*)text size:(CGFloat)size weight:(NSFontWeight)weight
{
	NSTextField* t = [NSTextField labelWithString:text];
	t.font = [NSFont systemFontOfSize:size weight:weight];
	t.backgroundColor = [NSColor clearColor];
	t.drawsBackground = NO;
	t.bezeled = NO;
	t.editable = NO;
	t.selectable = NO;
	t.lineBreakMode = NSLineBreakByTruncatingTail;
	return t;
}

// -----------------------------------------------------------------------------
#pragma mark Editor de paleta

- (NSColor*)colorFromRGB:(uint32_t)rgb
{
	return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFFu) / 255.0
	                           green:((rgb >> 8) & 0xFFu) / 255.0
	                            blue:(rgb & 0xFFu) / 255.0
	                           alpha:1.0];
}

- (uint32_t)rgbFromColor:(NSColor*)color
{
	NSColor* c = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
	if (!c)
		return 0;
	auto to8 = [] (CGFloat v) { return (uint32_t)std::lround (std::clamp<CGFloat> (v, 0.0, 1.0) * 255.0); };
	return (to8 (c.redComponent) << 16) | (to8 (c.greenComponent) << 8) | to8 (c.blueComponent);
}

- (void)colorWellChanged:(NSColorWell*)well
{
	if (!_plugin)
		return;
	const int k = (int)well.tag;
	if (k < 0 || k >= Mugen::kNumCustomColors)
		return;
	const uint32_t rgb = [self rgbFromColor:well.color];
	_wellRGB[k] = rgb;
	_plugin->uiSetCustomColor (k, rgb);

	// mostrar logo o resultado: passar para a paleta Personalizada
	const int current = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamPalette), Mugen::kNumPalettes);
	if (current != Mugen::kPaletteCustom)
		[self singleEdit:Mugen::kParamPalette value:Mugen::indexToNorm (Mugen::kPaletteCustom, Mugen::kNumPalettes)];
}

// -----------------------------------------------------------------------------
- (void)detach
{
	for (NSColorWell* well in _wells)
		[well deactivate]; // larga a janela de cores do macOS

	[_syncTimer invalidate];
	_syncTimer = nil;

	[self closeGallery];
	[self closeStage];

	// fechar edições que tenham ficado abertas
	if (_plugin)
	{
		[_editing enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
		  self->_plugin->uiEndEdit ((ParamId)idx);
		}];
	}
	[_editing removeAllIndexes];

	[_mtk setInkPlugin:nullptr];
	_mtk.allowRun = NO;
	_mtk.paused = YES;
	_mtk.delegate = nil;
	[_renderer detach];
	_plugin = nullptr;
}

- (void)dealloc
{
	[_syncTimer invalidate];
	[_gallery shutdown];
	[_stage close];
}

// -----------------------------------------------------------------------------
#pragma mark Memórias e Biblioteca

- (void)showToast:(NSString*)text
{
	_toast = text;
	_toastUntil = CACurrentMediaTime () + 2.5;
	_info.stringValue = text;
}

- (void)refreshMemoryButtons
{
	if (!_plugin)
		return;
	const int current = _plugin->currentMemory ();
	for (NSUInteger k = 0; k < _memButtons.count; ++k)
	{
		const bool filled = _plugin->memoryFilled ((int)k);
		const bool selected = (current == (int)k + 1);
		const int code = (filled ? 1 : 0) | (selected ? 2 : 0);
		if (code == _memCache[k])
			continue;
		_memCache[k] = code;

		NSButton* b = _memButtons[k];
		b.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
		NSMutableParagraphStyle* para = [[NSMutableParagraphStyle alloc] init];
		para.alignment = NSTextAlignmentCenter;
		NSColor* color = filled ? MVColor (0.96, 0.96, 1.0) : MVColor (0.55, 0.55, 0.62);
		NSFont* font = filled ? [NSFont systemFontOfSize:11 weight:NSFontWeightBold]
		                      : [NSFont systemFontOfSize:11 weight:NSFontWeightRegular];
		b.attributedTitle = [[NSAttributedString alloc]
		    initWithString:MVString (Mugen::kMemoryNames[k + 1])
		        attributes:@{NSForegroundColorAttributeName : color, NSFontAttributeName : font,
		                     NSParagraphStyleAttributeName : para}];
	}
}

- (void)memButtonClicked:(NSButton*)sender
{
	if (!_plugin)
		return;
	const int k = (int)sender.tag;
	NSString* letter = MVString (Mugen::kMemoryNames[k + 1]);
	if (_plugin->memoryFilled (k))
	{
		_plugin->uiRecallMemory (k);
	}
	else
	{
		_plugin->uiStoreMemory (k, true);
		[self showToast:[NSString stringWithFormat:@"Look guardado na memória %@", letter]];
	}
	_memCache[k] = -1;
	[self refreshMemoryButtons];
}

- (void)saveMemClicked:(id)sender
{
	if (!_plugin)
		return;
	int k = _plugin->currentMemory () - 1;
	if (k < 0)
	{
		k = 0;
		for (int i = 0; i < Mugen::kNumMemories; ++i)
		{
			if (!_plugin->memoryFilled (i))
			{
				k = i;
				break;
			}
		}
	}
	_plugin->uiStoreMemory (k, true);
	[self showToast:[NSString stringWithFormat:@"Look guardado na memória %@", MVString (Mugen::kMemoryNames[k + 1])]];
	[self refreshMemoryButtons];
}

- (void)memMenuStore:(NSMenuItem*)item
{
	if (!_plugin)
		return;
	const int k = (int)item.tag;
	_plugin->uiStoreMemory (k, true);
	[self showToast:[NSString stringWithFormat:@"Look guardado na memória %@", MVString (Mugen::kMemoryNames[k + 1])]];
	[self refreshMemoryButtons];
}

- (void)memMenuClear:(NSMenuItem*)item
{
	if (!_plugin)
		return;
	const int k = (int)item.tag;
	_plugin->uiClearMemory (k);
	[self showToast:[NSString stringWithFormat:@"Memória %@ limpa", MVString (Mugen::kMemoryNames[k + 1])]];
	[self refreshMemoryButtons];
}

// Pasta da biblioteca: ~/Library/Application Support/Mugen/Mugen Visualizer/Presets
static NSString* MVPresetFolder (BOOL create)
{
	NSArray<NSString*>* dirs =
	    NSSearchPathForDirectoriesInDomains (NSApplicationSupportDirectory, NSUserDomainMask, YES);
	if (dirs.count == 0)
		return nil;
	NSString* path = [[[dirs[0] stringByAppendingPathComponent:@"Mugen"] stringByAppendingPathComponent:@"Mugen Visualizer"]
	    stringByAppendingPathComponent:@"Presets"];
	if (create)
		[[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
	return path;
}

static NSArray<NSString*>* MVUserPresetFiles ()
{
	NSString* folder = MVPresetFolder (NO);
	if (!folder)
		return @[];
	NSArray<NSString*>* all = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:nil];
	NSMutableArray<NSString*>* out = [NSMutableArray array];
	for (NSString* f in all)
		if ([f.pathExtension.lowercaseString isEqualToString:@"mvpreset"])
			[out addObject:[folder stringByAppendingPathComponent:f]];
	return [out sortedArrayUsingSelector:@selector (localizedStandardCompare:)];
}

static bool MVReadFile (NSString* path, std::string& out)
{
	std::ifstream in (path.fileSystemRepresentation, std::ios::binary);
	if (!in)
		return false;
	std::ostringstream ss;
	ss << in.rdbuf ();
	out = ss.str ();
	return true;
}

static bool MVWriteFile (NSString* path, const std::string& text)
{
	std::ofstream out (path.fileSystemRepresentation, std::ios::binary | std::ios::trunc);
	if (!out)
		return false;
	out << text;
	return (bool)out;
}

- (void)addMenuHeader:(NSString*)title to:(NSMenu*)menu
{
	NSMenuItem* h = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
	h.enabled = NO;
	[menu addItem:h];
}

// Constrói o menu Biblioteca sempre que é aberto (apanha presets novos)
- (void)menuNeedsUpdate:(NSMenu*)menu
{
	if (menu == _diceButton.menu)
	{
		[self rebuildDiceMenu:menu];
		return;
	}
	if (menu == _imageMenu.menu)
	{
		[self rebuildImageMenu:menu];
		return;
	}
	if (menu != _library.menu)
		return;
	[menu removeAllItems];
	[menu addItem:[[NSMenuItem alloc] initWithTitle:@"Biblioteca" action:nil keyEquivalent:@""]];

	[self addMenuHeader:@"Presets Mugen" to:menu];
	for (int i = 0; i < Mugen::numFactoryLooks (); ++i)
	{
		NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:MVString (Mugen::factoryLookName (i))
		                                           action:@selector (libraryFactory:)
		                                    keyEquivalent:@""];
		it.target = self;
		it.tag = i;
		it.indentationLevel = 1;
		[menu addItem:it];
	}

	[menu addItem:[NSMenuItem separatorItem]];
	[self addMenuHeader:@"Os meus presets" to:menu];
	NSArray<NSString*>* files = MVUserPresetFiles ();
	if (files.count == 0)
	{
		NSMenuItem* none = [[NSMenuItem alloc] initWithTitle:@"(ainda nenhum)" action:nil keyEquivalent:@""];
		none.enabled = NO;
		none.indentationLevel = 1;
		[menu addItem:none];
	}
	for (NSString* path in files)
	{
		NSMenuItem* it = [[NSMenuItem alloc] initWithTitle:path.lastPathComponent.stringByDeletingPathExtension
		                                           action:@selector (libraryUser:)
		                                    keyEquivalent:@""];
		it.target = self;
		it.representedObject = path;
		it.indentationLevel = 1;
		[menu addItem:it];
	}

	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem* save = [[NSMenuItem alloc] initWithTitle:@"Guardar look atual como preset…"
	                                             action:@selector (librarySave:)
	                                      keyEquivalent:@""];
	save.target = self;
	[menu addItem:save];
	NSMenuItem* folder = [[NSMenuItem alloc] initWithTitle:@"Abrir pasta dos presets"
	                                               action:@selector (libraryOpenFolder:)
	                                        keyEquivalent:@""];
	folder.target = self;
	[menu addItem:folder];
}

- (void)libraryFactory:(NSMenuItem*)item
{
	if (!_plugin)
		return;
	Mugen::Look look;
	if (Mugen::factoryLook ((int)item.tag, look))
		_plugin->uiApplyLook (look, true, look.name);
}

- (void)libraryUser:(NSMenuItem*)item
{
	if (!_plugin)
		return;
	NSString* path = item.representedObject;
	std::string text;
	Mugen::Look look;
	if (!path || !MVReadFile (path, text) || !Mugen::parseLook (text, look))
	{
		[self showToast:@"Não foi possível ler esse preset"];
		return;
	}
	const std::string label = look.name.empty () ? std::string (path.lastPathComponent.stringByDeletingPathExtension.UTF8String)
	                                             : look.name;
	_plugin->uiApplyLook (look, true, label);
}

- (void)librarySave:(id)sender
{
	if (!_plugin)
		return;
	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText = @"Guardar preset";
	alert.informativeText = @"Dá um nome a este look. Fica na tua biblioteca e aparece em todos os projetos.";
	[alert addButtonWithTitle:@"Guardar"];
	[alert addButtonWithTitle:@"Cancelar"];
	NSTextField* field = [[NSTextField alloc] initWithFrame:NSMakeRect (0, 0, 260, 24)];
	field.stringValue = @"O meu look";
	alert.accessoryView = field;
	alert.window.initialFirstResponder = field;
	if ([alert runModal] != NSAlertFirstButtonReturn || !_plugin)
		return;

	const std::string name = Mugen::sanitizePresetName (field.stringValue.UTF8String ? field.stringValue.UTF8String : "");
	NSString* folder = MVPresetFolder (YES);
	if (!folder)
	{
		[self showToast:@"Não foi possível criar a pasta dos presets"];
		return;
	}
	// nunca apagar um preset existente: junta " 2", " 3"... se o nome já existir
	NSString* base = MVString (name.c_str ());
	NSString* path = [folder stringByAppendingPathComponent:[base stringByAppendingPathExtension:@"mvpreset"]];
	for (int n = 2; [[NSFileManager defaultManager] fileExistsAtPath:path] && n < 1000; ++n)
	{
		NSString* candidate = [NSString stringWithFormat:@"%@ %d", base, n];
		path = [folder stringByAppendingPathComponent:[candidate stringByAppendingPathExtension:@"mvpreset"]];
	}

	Mugen::Look look = _plugin->captureLook ();
	look.name = path.lastPathComponent.stringByDeletingPathExtension.UTF8String;
	if (MVWriteFile (path, Mugen::serializeLook (look)))
		[self showToast:[NSString stringWithFormat:@"Preset “%@” guardado", MVString (look.name.c_str ())]];
	else
		[self showToast:@"Não foi possível guardar o preset"];
}

// -----------------------------------------------------------------------------
#pragma mark Aleatório (🎲)

- (void)rebuildDiceMenu:(NSMenu*)menu
{
	[menu removeAllItems];
	struct Item
	{
		NSString* title;
		Mugen::RandomMode mode;
	};
	const Item items[] = {
		{@"Tudo", Mugen::RandomMode::All},
		{@"Tudo menos a cena", Mugen::RandomMode::AllButScene},
		{@"Cena e cores", Mugen::RandomMode::SceneColors},
		{@"Movimento (rasto, zoom, rotação, distorção, formas)", Mugen::RandomMode::Motion},
		{@"Efeitos (glitch, lente, grão, simetria, inclinação)", Mugen::RandomMode::Effects},
		{@"Só a imagem importada", Mugen::RandomMode::Image},
	};
	for (const Item& it : items)
	{
		NSMenuItem* mi = [[NSMenuItem alloc] initWithTitle:it.title action:@selector (diceMenuPicked:) keyEquivalent:@""];
		mi.target = self;
		mi.tag = (NSInteger)it.mode;
		if (it.mode == Mugen::RandomMode::Image)
			mi.enabled = _plugin && _plugin->hasImage ();
		[menu addItem:mi];
	}
	NSMenuItem* sc1 = [[NSMenuItem alloc] initWithTitle:@"🎲 Outra cena + look novo" action:@selector (sceneDiceClicked:) keyEquivalent:@""];
	sc1.target = self;
	[menu addItem:sc1];
	NSMenuItem* sc2 = [[NSMenuItem alloc] initWithTitle:@"🎲 Outra cena (mesmos efeitos)" action:@selector (sceneOnlyDiceClicked:) keyEquivalent:@""];
	sc2.target = self;
	[menu addItem:sc2];
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem* undo = [[NSMenuItem alloc] initWithTitle:@"Desfazer (voltar ao look anterior)"
	                                             action:@selector (diceUndo:)
	                                      keyEquivalent:@""];
	undo.target = self;
	undo.enabled = _plugin && _plugin->canUndoRandom ();
	[menu addItem:undo];
	NSMenuItem* reset = [[NSMenuItem alloc] initWithTitle:@"↺ Repor tudo no ponto de partida desta cena (menos os cadeados)"
	                                              action:@selector (resetAllClicked:)
	                                       keyEquivalent:@""];
	reset.target = self;
	[menu addItem:reset];
	const int locks = _plugin ? _plugin->uiLockedCount () : 0;
	NSMenuItem* unlock = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"🔓 Tirar todos os cadeados (%d)", locks]
	                                               action:@selector (clearLocks:)
	                                        keyEquivalent:@""];
	unlock.target = self;
	unlock.enabled = locks > 0;
	[menu addItem:unlock];
}

- (void)randomize:(Mugen::RandomMode)mode
{
	if (!_plugin)
		return;
	if (mode == Mugen::RandomMode::Image && !_plugin->hasImage ())
	{
		[self showToast:@"Primeiro importa uma imagem (arrasta, ⌘V ou menu Imagem)"];
		return;
	}
	_plugin->uiRandomize (mode);
	const int locks = _plugin->uiLockedCount ();
	NSString* extra = locks ? [NSString stringWithFormat:@" · %d cadeado%@ respeitado%@", locks, locks == 1 ? @"" : @"s", locks == 1 ? @"" : @"s"] : @"";
	if (mode == Mugen::RandomMode::Image)
		[self showToast:[NSString stringWithFormat:@"🎲 Imagem #%u%@", _plugin->randomCount (), extra]];
	else
		[self showToast:[NSString stringWithFormat:@"🎲 Aleatório #%u%@", _plugin->randomCount (), extra]];
}

- (void)imageDiceClicked:(id)sender
{
	[self randomize:Mugen::RandomMode::Image];
}

- (void)diceClicked:(id)sender
{
	NSEvent* ev = [NSApp currentEvent];
	const bool keepScene = ev && (ev.modifierFlags & NSEventModifierFlagOption);
	[self randomize:keepScene ? Mugen::RandomMode::AllButScene : Mugen::RandomMode::All];
}

- (void)diceMenuPicked:(NSMenuItem*)item
{
	[self randomize:(Mugen::RandomMode)item.tag];
}

- (void)diceUndo:(id)sender
{
	if (!_plugin || !_plugin->canUndoRandom ())
		return;
	_plugin->uiUndoRandom ();
	[self showToast:@"Voltou ao look anterior"];
}

// -----------------------------------------------------------------------------
#pragma mark Imagem

- (void)rebuildImageMenu:(NSMenu*)menu
{
	[menu removeAllItems];
	[menu addItem:[[NSMenuItem alloc] initWithTitle:@"Imagem" action:nil keyEquivalent:@""]];
	const bool has = _plugin && _plugin->hasImage ();

	NSMenuItem* paste = [[NSMenuItem alloc] initWithTitle:@"Colar imagem (⌘V)" action:@selector (imagePaste:) keyEquivalent:@""];
	paste.target = self;
	[menu addItem:paste];
	NSMenuItem* open = [[NSMenuItem alloc] initWithTitle:@"Escolher ficheiro…" action:@selector (imageOpen:) keyEquivalent:@""];
	open.target = self;
	[menu addItem:open];
	[menu addItem:[NSMenuItem separatorItem]];
	NSMenuItem* show = [[NSMenuItem alloc] initWithTitle:@"Mostrar cena Imagem" action:@selector (imageShow:) keyEquivalent:@""];
	show.target = self;
	show.enabled = has;
	[menu addItem:show];
	NSMenuItem* idice = [[NSMenuItem alloc] initWithTitle:@"🎲 Imagem aleatória" action:@selector (imageDiceClicked:) keyEquivalent:@""];
	idice.target = self;
	idice.enabled = has;
	[menu addItem:idice];
	NSMenuItem* colors = [[NSMenuItem alloc] initWithTitle:@"Tirar cores da imagem" action:@selector (imageColors:) keyEquivalent:@""];
	colors.target = self;
	colors.enabled = has;
	[menu addItem:colors];
	NSMenuItem* clear = [[NSMenuItem alloc] initWithTitle:@"Remover imagem" action:@selector (imageClear:) keyEquivalent:@""];
	clear.target = self;
	clear.enabled = has;
	[menu addItem:clear];
	if (has)
	{
		int w = 0, h = 0;
		_plugin->imageSize (w, h);
		[menu addItem:[NSMenuItem separatorItem]];
		NSMenuItem* info = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Imagem atual: %d×%d", w, h]
		                                             action:nil
		                                      keyEquivalent:@""];
		info.enabled = NO;
		[menu addItem:info];
	}
}

- (void)imagePaste:(id)sender
{
	NSImage* img = MVImageFromPasteboard ([NSPasteboard generalPasteboard]);
	[self showToast:img ? MVIngestImage (_plugin, img) : @"O clipboard não tem nenhuma imagem (copia uma primeiro)"];
}

- (void)imageOpen:(id)sender
{
	if (!_plugin)
		return;
	NSOpenPanel* panel = [NSOpenPanel openPanel];
	panel.canChooseFiles = YES;
	panel.canChooseDirectories = NO;
	panel.allowsMultipleSelection = NO;
	panel.allowedFileTypes = [NSImage imageTypes];
	panel.message = @"Escolhe uma imagem para o Mugen Visualizer";
	if ([panel runModal] != NSModalResponseOK || !panel.URL || !_plugin)
		return;
	NSImage* img = [[NSImage alloc] initWithContentsOfURL:panel.URL];
	[self showToast:MVIngestImage (_plugin, img)];
}

- (void)imageShow:(id)sender
{
	if (_plugin)
		_plugin->uiSetSceneMorph (Mugen::kSceneImage);
}

- (void)imageColors:(id)sender
{
	if (!_plugin)
		return;
	uint32_t v = 0;
	std::vector<uint8_t> jpeg;
	int w = 0, h = 0;
	_plugin->uiImageIfChanged (v, jpeg, w, h);
	NSImage* img = jpeg.empty () ? nil : [[NSImage alloc] initWithData:[NSData dataWithBytes:jpeg.data () length:jpeg.size ()]];
	CGImageRef cg = img ? MVBestCGImage (img) : nullptr;
	if (cg && MVApplyPaletteFrom (_plugin, cg))
		[self showToast:@"Cores da imagem na paleta Personalizada"];
	else
		[self showToast:@"Não foi possível tirar as cores"];
}

- (void)imageClear:(id)sender
{
	if (!_plugin)
		return;
	_plugin->uiClearImage ();
	[self showToast:@"Imagem removida"];
}

// ⌘V em qualquer parte da janela do plugin
- (BOOL)performKeyEquivalent:(NSEvent*)event
{
	const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
	if (_plugin && mods == NSEventModifierFlagCommand &&
	    [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"v"])
	{
		NSImage* img = MVImageFromPasteboard ([NSPasteboard generalPasteboard]);
		if (img)
		{
			[self showToast:MVIngestImage (_plugin, img)];
			return YES;
		}
	}
	return [super performKeyEquivalent:event];
}

// arrastar para o painel (fora dos visuais) também funciona
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender
{
	return [_mtk draggingEntered:sender];
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender
{
	return [_mtk performDragOperation:sender];
}

- (void)libraryOpenFolder:(id)sender
{
	NSString* folder = MVPresetFolder (YES);
	if (folder)
		[[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:folder isDirectory:YES]];
}

// -----------------------------------------------------------------------------
#pragma mark Palco

- (void)toggleStage:(id)sender
{
	if (_stage)
	{
		[self closeStage];
		return;
	}
	if (!_plugin)
		return;

	__weak MugenVis019MainView* weakSelf = self;
	_stage = [[MugenVis019Stage alloc] initWithPlugin:_plugin
	                                         onClose:^{
		                                         // largar o Palco só no próximo ciclo, depois de o
		                                         // macOS terminar de fechar a janela
		                                         dispatch_async (dispatch_get_main_queue (), ^{
			                                         MugenVis019MainView* strongSelf = weakSelf;
			                                         if (strongSelf)
				                                         [strongSelf stageDidClose];
		                                         });
	                                         }];
	[_stage setKeyHandler:^BOOL (NSEvent* event) {
	  MugenVis019MainView* m = weakSelf;
	  return m ? [m handleKey:event stage:YES] : NO;
	}];
	[_stage show];
	_stageButton.title = @"Fechar Palco";
	_perfMode = -1; // recalcular
	[self updateMainFPS]; // poupa a GPU enquanto o Palco desenha a 60
}

- (void)stageDidClose
{
	_stage = nil;
	_stageButton.title = @"Abrir Palco";
	[self updateMainFPS];
}

- (void)closeStage
{
	if (!_stage)
		return;
	MugenVis019Stage* s = _stage;
	_stage = nil;
	[s close];
	_stageButton.title = @"Abrir Palco";
	[self updateMainFPS];
}

// -----------------------------------------------------------------------------
#pragma mark Cenas: faixa, galeria e teclado

- (NSButton*)makeStripButton:(NSString*)title action:(SEL)action size:(CGFloat)size
{
	NSButton* b = [NSButton buttonWithTitle:title target:self action:action];
	b.bordered = NO;
	b.focusRingType = NSFocusRingTypeNone;
	[self setStripTitle:title on:b size:size];
	return b;
}

- (void)setStripTitle:(NSString*)title on:(NSButton*)b size:(CGFloat)size
{
	NSMutableParagraphStyle* para = [[NSMutableParagraphStyle alloc] init];
	para.alignment = NSTextAlignmentCenter;
	para.lineBreakMode = NSLineBreakByTruncatingTail;
	b.attributedTitle = [[NSAttributedString alloc]
	    initWithString:title
	        attributes:@{NSForegroundColorAttributeName : MVColor (0.96, 0.96, 1.0),
	                     NSFontAttributeName : [NSFont systemFontOfSize:size weight:NSFontWeightSemibold],
	                     NSParagraphStyleAttributeName : para}];
}

// A cena escolhida (o valor do parâmetro). Com a Cena automática ligada,
// mostra a que está mesmo a ser desenhada.
- (int)currentScene
{
	if (!_plugin)
		return 0;
	const int autoIdx = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamAutoScene), Mugen::kNumAutoScene);
	if (Mugen::kAutoSceneBars[autoIdx] > 0)
		return std::clamp ([_renderer displayedScene], 0, Mugen::kNumScenes - 1);
	return Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes);
}

// Avança/recua uma cena (salta a Imagem se não houver imagem)
- (void)stepScene:(int)direction
{
	if (!_plugin)
		return;
	const int n = Mugen::kNumScenes;
	int s = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), n);
	for (int tries = 0; tries < n; ++tries)
	{
		s = ((s + direction) % n + n) % n;
		if (s != Mugen::kSceneImage || _plugin->hasImage ())
			break;
	}
	_plugin->uiSetSceneMorph (s);
	[self refreshSceneUI];
}

- (void)stripPrev:(id)sender { [self stepScene:-1]; }
- (void)stripNext:(id)sender { [self stepScene:+1]; }

- (void)pickScene:(int)scene
{
	if (!_plugin)
		return;
	if (scene == Mugen::kSceneImage && !_plugin->hasImage ())
		[self showToast:@"Imagem — arrasta uma imagem para os visuais ou cola com ⌘V"];
	_plugin->uiSetSceneMorph (scene);
	[self closeGallery];
	[self refreshSceneUI];
}

// 🎲 da galeria: outra cena qualquer (nunca a mesma; a Imagem só com imagem)
- (void)shuffleScene
{
	if (!_plugin)
		return;
	const int current = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes);
	int candidates[Mugen::kNumScenes];
	int count = 0;
	for (int k = 0; k < Mugen::kNumScenes; ++k)
		if (k != current && (k != Mugen::kSceneImage || _plugin->hasImage ()))
			candidates[count++] = k;
	if (count == 0)
		return;
	const int pick = candidates[arc4random_uniform ((uint32_t)count)];
	_plugin->uiSetSceneMorph (pick);
	[self refreshSceneUI];
}

- (void)toggleGallery:(id)sender
{
	if (_gallery)
		[self closeGallery];
	else
		[self openGallery];
}

- (void)openGallery
{
	if (_gallery || !_plugin || [_renderer errorText])
		return;
	_gallery = [[MugenVis019Gallery alloc] initWithFrame:self.bounds plugin:_plugin device:_mtk.device];
	__weak MugenVis019MainView* weakSelf = self;
	_gallery.onPick = ^(int scene) {
	  [weakSelf pickScene:scene];
	};
	_gallery.onShuffle = ^{
	  [weakSelf shuffleScene];
	};
	_gallery.onClose = ^{
	  // fechar só no próximo ciclo (o clique ainda está a ser tratado)
	  dispatch_async (dispatch_get_main_queue (), ^{
		[weakSelf closeGallery];
	  });
	};
	_gallery.keyHandler = ^BOOL (NSEvent* event) {
	  MugenVis019MainView* m = weakSelf;
	  return m ? [m handleKey:event stage:NO] : NO;
	};
	[self addSubview:_gallery positioned:NSWindowAbove relativeTo:nil];
	[_gallery updateTileVisibility];
	[self.window makeFirstResponder:_gallery];
	[self refreshSceneUI];
	[self updateMainFPS];
}

- (void)closeGallery
{
	if (!_gallery)
		return;
	MugenVis019Gallery* g = _gallery;
	_gallery = nil;
	[g shutdown];
	[g removeFromSuperview];
	if (self.window && _plugin)
		[self.window makeFirstResponder:_mtk];
	[self updateMainFPS];
}

// -----------------------------------------------------------------------------
// Painel de controlos: escondido por defeito. Ao mostrar, a janela do plugin
// cresce para baixo (os visuais ficam do mesmo tamanho); se a DAW não deixar
// mudar o tamanho, o painel aparece por cima dos visuais.

// 0.0.16: o painel mostra um separador de cada vez. A altura é sempre a mesma
// (a do separador com mais controlos), para a janela não saltar ao mudar.
static int MVColumnsForWidth (CGFloat width)
{
	return std::clamp ((int)std::floor ((width - 24.0) / kCellMinW2), 3, 7);
}

- (BOOL)control:(NSControl*)c inTab:(int)tab
{
	const ParamId pid = (ParamId)c.tag;
	if (Mugen::paramGroup (pid) != tab)
		return NO;
	if (tab == Mugen::kGroupSceneOwn)
		return Mugen::paramSceneOwner (pid) == _sectionScene;
	return YES;
}

- (CGFloat)panelHeightForWidth:(CGFloat)width
{
	const int columns = MVColumnsForWidth (width);
	int maxRows = 1;
	for (int g = 0; g < (int)Mugen::kNumGroups; ++g)
	{
		// o separador "Extra" muda com a cena: conta a cena com mais controlos próprios
		const int firstScene = g == Mugen::kGroupSceneOwn ? 0 : -1;
		const int lastScene = g == Mugen::kGroupSceneOwn ? Mugen::kNumScenes - 1 : -1;
		for (int sc = firstScene; sc <= lastScene; ++sc)
		{
			int n = 0;
			for (NSControl* c in _controls)
			{
				const ParamId pid = (ParamId)c.tag;
				if (Mugen::paramGroup (pid) == g && (g != Mugen::kGroupSceneOwn || Mugen::paramSceneOwner (pid) == sc))
					++n;
			}
			maxRows = std::max (maxRows, (n + columns - 1) / columns);
		}
	}
	return kPanelHeaderH + kMemRowH + kTabsH + kInfoH + maxRows * kCellH + 6.0;
}

// nome do separador "Extra" = a cena atual (só a Imagem, o Draco e a Astra têm controlos próprios)
- (void)refreshTabs
{
	if (!_tabs)
		return;
	const BOOL hasOwn = _sectionScene >= 0;
	NSString* extra = hasOwn ? [NSString stringWithFormat:@"✦ %@", MVString (Mugen::kSceneNames[_sectionScene])] : @"—";
	if (![[_tabs labelForSegment:Mugen::kGroupSceneOwn] isEqualToString:extra])
		[_tabs setLabel:extra forSegment:Mugen::kGroupSceneOwn];
	[_tabs setEnabled:hasOwn forSegment:Mugen::kGroupSceneOwn];
	[_tabs setToolTip:(hasOwn ? @"Controlos só desta cena" : @"Esta cena não tem controlos próprios") forSegment:Mugen::kGroupSceneOwn];
	if (_tab == Mugen::kGroupSceneOwn && !hasOwn)
		_tab = Mugen::kGroupScene;
	_tabs.selectedSegment = _tab;
}

- (void)tabChanged:(NSSegmentedControl*)sender
{
	_tab = (int)sender.selectedSegment;
	if (_plugin)
		_plugin->uiPanelTab = _tab;
	_applyKey = -1;
	[self doLayout];
	[self refreshApplicability];
}

// A cena atual tem controlos próprios? (o separador "Extra" segue a cena; a
// altura do painel não muda, por isso a janela não salta)
- (void)updateImageSection
{
	if (!_plugin)
		return;
	const int want = MVSectionSceneFor (Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes));
	if (want == _sectionScene)
		return;
	_sectionScene = want;
	[self refreshTabs];
	_applyKey = -1;
	[self doLayout];
}

// Controlos que não fazem nada na situação atual ficam apagados, com o motivo
// por baixo (continuam a poder ser mexidos: valem para quando fizerem efeito)
- (void)refreshApplicability
{
	if (!_plugin)
		return;
	const int scene = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes);
	const int lens = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamLens), Mugen::kNumLenses);
	const bool hasImg = _plugin->hasImage ();
	const bool sync = _plugin->uiParam (Mugen::kParamTempoSync) >= 0.5;
	const int midi = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamMidiMode), Mugen::kNumMidiModes);
	const int autoBars = Mugen::kAutoSceneBars[Mugen::normToIndex (_plugin->uiParam (Mugen::kParamAutoScene), Mugen::kNumAutoScene)];
	const int key = scene | (lens << 4) | ((hasImg ? 1 : 0) << 8) | ((sync ? 1 : 0) << 9) | (midi << 10) | (_tab << 14) | (autoBars << 18);
	if (key == _applyKey)
		return;
	_applyKey = key;
	for (NSUInteger i = 0; i < _controls.count; ++i)
	{
		const ParamId pid = (ParamId)_controls[i].tag;
		NSString* why = nil;
		if (pid == Mugen::kParamLensAmount && lens == 0)
			why = @"Sem efeito: escolhe primeiro uma Lente";
		else if (Mugen::paramSceneOwner (pid) == Mugen::kSceneImage && !hasImg)
			why = @"Cola (⌘V) ou arrasta uma imagem primeiro";
		else if (pid == Mugen::kParamAutoMode && autoBars == 0)
			why = @"Escolhe primeiro de quantos em quantos compassos (Cena automática)";
		const BOOL off = why != nil;
		const CGFloat alpha = off ? 0.38 : 1.0;
		_controls[i].alphaValue = alpha;
		_labels[i].alphaValue = alpha;
		_helps[i].stringValue = off ? why : MVString (Mugen::paramHelp (pid));
		_helps[i].textColor = off ? MVColor (1.0, 0.75, 0.45, 0.75) : MVColor (1, 1, 1, 0.42);
	}
	NSString* info = MVString (Mugen::groupInfo (_tab, scene));
	if (_tab == Mugen::kGroupSceneOwn && scene == Mugen::kSceneImage)
	{
		const int m = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamImageMode), Mugen::kNumImageModes);
		info = [NSString stringWithFormat:@"Imagem  ·  efeito %@%@", MVString (Mugen::kImageModeNames[m]),
		                                  hasImg ? @"" : @"  ·  cola ou arrasta uma imagem"];
	}
	else if (_tab == Mugen::kGroupSceneOwn && scene == Mugen::kSceneDraco)
	{
		const int f = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamDracoForm), Mugen::kNumDracoForms);
		info = f == 0 ? @"Draco  ·  em Auto muda de forma em cada drop (e a cada ~28 s sem drops)"
		              : [NSString stringWithFormat:@"Draco  ·  forma fixa: %@", MVString (Mugen::kDracoFormNames[f])];
	}
	if (![_imgSection.stringValue isEqualToString:info])
		_imgSection.stringValue = info;
	_imgSection.toolTip = info;
}

- (void)refreshControlsButton
{
	[self setStripTitle:(_panelVisible ? @"⌄  Esconder" : @"⚙  Controlos") on:_ctrlButton size:12];
}

- (void)toggleControls:(id)sender
{
	if (!_plugin)
		return;
	const NSSize sz = self.bounds.size;
	const CGFloat ph = [self panelHeightForWidth:sz.width];
	if (!_panelVisible)
	{
		_panelVisible = YES;
		_panelDocked = YES; // (a DAW pode mudar o tamanho já dentro do pedido)
		const BOOL ok = self.resizeRequest ? self.resizeRequest (sz.width, sz.height + ph) : NO;
		_panelDocked = ok;
	}
	else
	{
		_panelVisible = NO;
		const BOOL wasDocked = _panelDocked;
		_panelDocked = NO;
		if (wasDocked && self.resizeRequest)
			self.resizeRequest (sz.width, std::max<CGFloat> ((CGFloat)Mugen::kViewMinHeight, sz.height - ph));
	}
	_plugin->uiPanelVisible = _panelVisible;
	_plugin->uiPanelDocked = _panelDocked;
	[self refreshControlsButton];
	[self doLayout];
}

// A vista principal poupa a GPU quando há outras vistas a desenhar
// Imagens por segundo, conforme o Desempenho:
//   Eco 30 · Equilibrado/Máximo 60. Com o Palco ou a galeria abertos, a vista
//   principal desce para metade. Sem som há mais de 4 s ("repouso"): 20.
- (void)updateMainFPS
{
	const int perf = _plugin ? Mugen::normToIndex (_plugin->uiParam (Mugen::kParamPerformance), Mugen::kNumPerformance)
	                         : (int)Mugen::kPerfBalanced;
	const NSInteger base = perf == Mugen::kPerfEco ? 30 : 60;
	NSInteger fps = (_stage || _gallery) ? std::max<NSInteger> (20, base / 2) : base;
	if (_idle)
		fps = std::min<NSInteger> (fps, 20);
	if (_mtk.preferredFramesPerSecond != fps)
		_mtk.preferredFramesPerSecond = fps;
	[_stage setFPS:(_idle ? 20 : base)];
}

- (void)refreshSceneUI
{
	if (!_plugin)
		return;
	const int scene = [self currentScene];
	if (scene != _stripScene)
	{
		_stripScene = scene;
		[self setStripTitle:[NSString stringWithFormat:@"%d · %@", scene + 1, MVString (Mugen::kSceneNames[scene])]
		                 on:_stripName
		               size:12];
	}
	if (_gallery)
	{
		const int chosen = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes);
		[_gallery setCurrentScene:chosen hasImage:_plugin->hasImage () ? YES : NO];
	}
}

// Teclas nos visuais, na galeria e no Palco.
//   Tab / ⇧Tab  galeria (não no Palco)     ← →  cena anterior / seguinte
//   D           🎲 aleatório               ⇧D   🎲 só a imagem
//   C           mostra/esconde o painel de controlos (não no Palco)
//   Esc / Enter fecham a galeria
- (BOOL)handleKey:(NSEvent*)event stage:(BOOL)fromStage
{
	if (!_plugin)
		return NO;
	const NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
	if (mods & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))
		return NO; // atalhos com ⌘/⌃/⌥ ficam para a DAW
	const bool shift = (mods & NSEventModifierFlagShift) != 0;
	switch (event.keyCode)
	{
		case 48: // Tab
			if (fromStage)
				return NO;
			[self toggleGallery:nil];
			return YES;
		case 53: // Esc
		case 36: // Enter
		case 76: // Enter do teclado numérico
			if (_gallery && !fromStage)
			{
				[self closeGallery];
				return YES;
			}
			return NO;
		case 123: // ←
			[self stepScene:-1];
			return YES;
		case 124: // →
			[self stepScene:+1];
			return YES;
		default:
			break;
	}
	if ([event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"d"])
	{
		[self randomize:shift ? Mugen::RandomMode::Image : Mugen::RandomMode::All];
		return YES;
	}
	if (!fromStage && [event.charactersIgnoringModifiers.lowercaseString isEqualToString:@"c"])
	{
		[self toggleControls:nil];
		return YES;
	}
	return NO;
}

// -----------------------------------------------------------------------------
#pragma mark Layout

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize
{
	[self doLayout];
}

- (void)doLayout
{
	const NSRect b = self.bounds;
	const CGFloat margin = 12.0;
	const CGFloat panelH = [self panelHeightForWidth:b.size.width];

	// painel: por baixo dos visuais (janela maior) ou por cima deles (se a DAW
	// não deixou mudar o tamanho). Escondido: os visuais ocupam tudo.
	const BOOL docked = _panelVisible && _panelDocked;
	const CGFloat visBottom = docked ? panelH : 0.0;
	const CGFloat overlayBottom = _panelVisible ? panelH : 0.0;   // onde começam os botões por cima dos visuais
	_panel.hidden = !_panelVisible;
	_panel.frame = NSMakeRect (0, 0, b.size.width, panelH);
	_panel.layer.backgroundColor = (docked ? MVColor (0.075, 0.075, 0.09) : MVColor (0.06, 0.06, 0.075, 0.93)).CGColor;
	_mtk.frame = NSMakeRect (0, visBottom, b.size.width, std::max<CGFloat> (1.0, b.size.height - visBottom));

	_info.frame = NSMakeRect (12, b.size.height - 24, b.size.width - 24, 16);
	const CGFloat ctrlW = 124.0;
	_ctrlStrip.frame = NSMakeRect (b.size.width - 12 - ctrlW, overlayBottom + 10, ctrlW, 28);
	_ctrlButton.frame = NSMakeRect (4, 2, ctrlW - 8, 24);
	_imageDice.frame = NSMakeRect (b.size.width - 12 - ctrlW - 8 - 118, overlayBottom + 10, 118, 28);
	const CGFloat stripW = 210.0;
	_strip.frame = NSMakeRect (12, overlayBottom + 10, stripW, 28);
	_stripPrev.frame = NSMakeRect (2, 2, 28, 24);
	_stripName.frame = NSMakeRect (30, 2, stripW - 60, 24);
	_stripNext.frame = NSMakeRect (stripW - 30, 2, 28, 24);
	// os atalhos: por cima da faixa da cena, para não chocar com os botões
	const CGFloat hintW = b.size.width - 24;
	_stripHint.frame = NSMakeRect (14, overlayBottom + 42, std::max<CGFloat> (0.0, hintW), 14);
	_stripHint.hidden = b.size.height - overlayBottom < 200.0;
	if (_gallery)
		_gallery.frame = b;
	_errorLabel.frame = NSMakeRect (16, visBottom + 16, b.size.width - 32, std::max<CGFloat> (20.0, b.size.height - visBottom - 56));

	const CGFloat headerY = panelH - kPanelHeaderH;
	_title.frame = NSMakeRect (margin, headerY + 6, 136, 16);
	_colorsLabel.frame = NSMakeRect (margin + 140, headerY + 7, 36, 14);
	for (NSUInteger k = 0; k < _wells.count; ++k)
		_wells[k].frame = NSMakeRect (margin + 178 + k * 30, headerY + 4, 26, 20);
	_credit.frame = NSMakeRect (b.size.width - margin - 150, headerY + 7, 150, 16);
	_stageButton.frame = NSMakeRect (b.size.width - margin - 150 - 110, headerY + 3, 104, 22);
	_diceButton.frame = NSMakeRect (b.size.width - margin - 150 - 110 - 40, headerY + 3, 36, 22);
	_resetButton.frame = NSMakeRect (b.size.width - margin - 150 - 110 - 40 - 40, headerY + 3, 36, 22);

	// linha das memórias
	const CGFloat memY = headerY - kMemRowH;
	_memLabel.frame = NSMakeRect (margin, memY + 8, 58, 14);
	for (NSUInteger k = 0; k < _memButtons.count; ++k)
		_memButtons[k].frame = NSMakeRect (margin + 60 + k * 31, memY + 4, 29, 22);
	const CGFloat afterMem = margin + 60 + _memButtons.count * 31 + 6;
	_saveMemButton.frame = NSMakeRect (afterMem, memY + 4, 64, 22);
	_library.frame = NSMakeRect (afterMem + 70, memY + 3, 120, 24);
	_imageMenu.frame = NSMakeRect (afterMem + 196, memY + 3, 100, 24);

	// 0.0.16: separadores + linha de informação + grelha do separador aberto
	const CGFloat tabsY = memY - kTabsH;
	_tabs.frame = NSMakeRect (margin, tabsY + 4, b.size.width - margin * 2, 22);
	const CGFloat infoY = tabsY - kInfoH;
	const BOOL imgTab = _tab == Mugen::kGroupSceneOwn && _sectionScene == Mugen::kSceneImage;
	// 🎲/↺ do separador: só onde há controlos que o aleatório muda
	const BOOL tabTools = _tab == Mugen::kGroupSceneOwn || _tab == Mugen::kGroupColor || _tab == Mugen::kGroupCamera ||
	                      _tab == Mugen::kGroupSound || _tab == Mugen::kGroupEffects;
	CGFloat right = b.size.width - margin;
	_tabReset.hidden = !tabTools;
	_tabDice.hidden = !tabTools || imgTab;    // (na Imagem o 🎲 Imagem faz esse papel)
	if (tabTools)
	{
		_tabReset.frame = NSMakeRect (right - 78, infoY + 2, 78, 22);
		right -= 84;
		if (!imgTab)
		{
			NSString* name = _tab == Mugen::kGroupSceneOwn && _sectionScene >= 0 ? MVString (Mugen::kSceneNames[_sectionScene])
			                                                                     : MVString (Mugen::kGroupNames[_tab]);
			_tabDice.title = [@"🎲 " stringByAppendingString:name];
			_tabDice.toolTip = [NSString stringWithFormat:@"Aleatório só em “%@” (respeita os cadeados)", name];
			_tabDice.frame = NSMakeRect (right - 104, infoY + 2, 104, 22);
			right -= 110;
		}
	}
	const BOOL sceneTab = _tab == Mugen::kGroupScene;
	_sceneDice.hidden = _sceneOnlyDice.hidden = !sceneTab;
	if (sceneTab)
	{
		_sceneDice.frame = NSMakeRect (right - 118, infoY + 2, 118, 22);
		_sceneOnlyDice.frame = NSMakeRect (right - 118 - 6 - 104, infoY + 2, 104, 22);
		right -= 118 + 6 + 104 + 6;
	}
	_imgPasteButton.hidden = _imgClearButton.hidden = _imgRandomButton.hidden = !imgTab;
	if (imgTab)
	{
		_imgRandomButton.frame = NSMakeRect (right - 96, infoY + 2, 96, 22);
		_imgClearButton.frame = NSMakeRect (right - 96 - 6 - 112, infoY + 2, 112, 22);
		_imgPasteButton.frame = NSMakeRect (right - 96 - 6 - 112 - 6 - 84, infoY + 2, 84, 22);
		right -= 96 + 6 + 112 + 6 + 84 + 6;
	}
	_imgSection.hidden = NO;
	_imgSection.frame = NSMakeRect (margin + 2, infoY + 5, std::max<CGFloat> (60.0, right - margin - 4), 16);

	const int columns = MVColumnsForWidth (b.size.width);
	const CGFloat cellW = (b.size.width - margin * 2) / columns;
	const CGFloat gridTop = infoY;
	int k = 0;
	for (NSUInteger i = 0; i < _controls.count; ++i)
	{
		const BOOL show = [self control:_controls[i] inTab:_tab];
		const BOOL lockable = Mugen::paramInLook ((ParamId)_controls[i].tag) && (ParamId)_controls[i].tag != Mugen::kParamScene;
		_controls[i].hidden = !show;
		_labels[i].hidden = !show;
		_helps[i].hidden = !show;
		_locks[i].hidden = !show || !lockable;
		if (!show)
			continue;
		const int row = k / columns;
		const int col = k % columns;
		++k;
		const CGFloat x = margin + col * cellW;
		const CGFloat top = gridTop - row * kCellH;
		_labels[i].frame = NSMakeRect (x + 2, top - 18, cellW - 12 - 20, 14);
		_locks[i].frame = NSMakeRect (x + cellW - 12 - 18, top - 19, 18, 16);
		_controls[i].frame = NSMakeRect (x, top - 42, cellW - 12, 22);
		_helps[i].frame = NSMakeRect (x + 2, top - 70, cellW - 14, 26);
	}
}

// -----------------------------------------------------------------------------
#pragma mark Edição de parâmetros

- (void)updateLabelAt:(NSUInteger)i
{
	if (!_plugin || i >= _controls.count)
		return;
	const ParamId pid = (ParamId)_controls[i].tag;
	const ParamSpec& spec = Mugen::paramSpec (pid);
	if (spec.kind == ParamKind::List || spec.kind == ParamKind::Toggle)
	{
		_labels[i].stringValue = MVString (spec.shortName);
		return;
	}
	char buf[64];
	Mugen::formatParam (spec, _plugin->uiParam (pid), buf, sizeof (buf));
	_labels[i].stringValue = [NSString stringWithFormat:@"%@  %@", MVString (spec.shortName), MVString (buf)];
}

- (NSUInteger)indexOfParam:(ParamId)pid
{
	for (NSUInteger i = 0; i < _controls.count; ++i)
		if ((ParamId)_controls[i].tag == pid)
			return i;
	return NSNotFound;
}

- (void)beginEdit:(ParamId)pid
{
	if (![_editing containsIndex:pid])
	{
		[_editing addIndex:pid];
		_plugin->uiBeginEdit (pid);
	}
}

- (void)endEdit:(ParamId)pid
{
	if ([_editing containsIndex:pid])
	{
		[_editing removeIndex:pid];
		_plugin->uiEndEdit (pid);
	}
}

// Edição de um só golpe (menus, caixas, duplo-clique, teclado)
- (void)singleEdit:(ParamId)pid value:(double)value
{
	_lastUserEdit[pid] = CACurrentMediaTime ();
	[self beginEdit:pid];
	_plugin->uiPerformEdit (pid, value);
	[self endEdit:pid];
	const NSUInteger idx = [self indexOfParam:pid];
	if (idx != NSNotFound)
		[self updateLabelAt:idx];
}

- (void)sliderChanged:(MugenVis019Slider*)slider
{
	if (!_plugin)
		return;
	const ParamId pid = (ParamId)slider.tag;
	NSEvent* ev = [NSApp currentEvent];
	const NSEventType type = ev ? ev.type : NSEventTypeApplicationDefined;
	double value = slider.doubleValue;

	// Duplo-clique (tratado no slider) ou Alt+clique: repor o valor original
	if (type == NSEventTypeLeftMouseDown &&
	    (ev.clickCount >= 2 || (ev.modifierFlags & NSEventModifierFlagOption)))
	{
		value = Mugen::sceneDefault (pid, Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes));   // 0.0.18: valor de origem desta cena
		slider.doubleValue = value;
		[self endEdit:pid];
		[self singleEdit:pid value:value];
		return;
	}

	_lastUserEdit[pid] = CACurrentMediaTime ();

	switch (type)
	{
		case NSEventTypeLeftMouseDown:
		case NSEventTypeLeftMouseDragged:
			[self beginEdit:pid];
			_plugin->uiPerformEdit (pid, value);
			break;
		case NSEventTypeLeftMouseUp:
			[self beginEdit:pid];
			_plugin->uiPerformEdit (pid, value);
			[self endEdit:pid];
			break;
		default: // teclado, scroll, acessibilidade...
			[self singleEdit:pid value:value];
			[self toastForParam:pid];
			return;
	}
	[self toastForParam:pid];

	const NSUInteger idx = [self indexOfParam:pid];
	if (idx != NSNotFound)
		[self updateLabelAt:idx];
}

- (void)popupChanged:(NSPopUpButton*)popup
{
	if (!_plugin)
		return;
	const ParamId pid = (ParamId)popup.tag;
	const ParamSpec& spec = Mugen::paramSpec (pid);
	[self singleEdit:pid value:Mugen::indexToNorm ((int)popup.indexOfSelectedItem, spec.numItems)];
	[self toastForParam:pid];
}

- (void)toggleChanged:(NSButton*)check
{
	if (!_plugin)
		return;
	[self singleEdit:(ParamId)check.tag value:(check.state == NSControlStateValueOn) ? 1.0 : 0.0];
	[self toastForParam:(ParamId)check.tag];
}

// 0.0.16: ao mexer num controlo, os visuais mostram o quê e o valor
// ("Zoom  +24%  ·  Aproxima ou afasta a câmara")
- (void)toastForParam:(ParamId)pid
{
	if (!_plugin)
		return;
	const ParamSpec& spec = Mugen::paramSpec (pid);
	char buf[64];
	Mugen::formatParam (spec, _plugin->uiParam (pid), buf, sizeof (buf));
	NSString* help = MVString (Mugen::paramHelp (pid));
	[self showToast:[NSString stringWithFormat:@"%@  %@%@%@", MVString (spec.name), MVString (buf),
	                                           help.length ? @"  ·  " : @"", help]];
}

// -----------------------------------------------------------------------------
#pragma mark Cadeados e Repor (0.0.16)

- (void)refreshLocks
{
	if (!_plugin)
		return;
	for (NSUInteger i = 0; i < _locks.count; ++i)
	{
		const BOOL on = _plugin->uiIsLocked ((ParamId)_locks[i].tag);
		NSString* t = on ? @"🔒" : @"🔓";
		if (![_locks[i].title isEqualToString:t])
		{
			_locks[i].title = t;
			_locks[i].alphaValue = on ? 1.0 : 0.35;
			_labels[i].textColor = on ? MVColor (0.98, 0.80, 0.45) : MVColor (0.75, 0.75, 0.82);
		}
	}
}

- (void)lockClicked:(NSButton*)sender
{
	if (!_plugin)
		return;
	const ParamId pid = (ParamId)sender.tag;
	const bool on = !_plugin->uiIsLocked (pid);
	_plugin->uiSetLocked (pid, on);
	[self refreshLocks];
	NSString* name = MVString (Mugen::paramSpec (pid).name);
	[self showToast:on ? [NSString stringWithFormat:@"🔒 %@ com cadeado: o aleatório e o Repor não lhe mexem", name]
	                   : [NSString stringWithFormat:@"🔓 %@ sem cadeado", name]];
}

- (void)toastReset:(int)changed group:(int)group
{
	NSString* where = group < 0 ? @"todos os controlos" : [NSString stringWithFormat:@"“%@”", MVString (Mugen::kGroupNames[group])];
	if (changed == 0)
		[self showToast:[NSString stringWithFormat:@"↺ %@ já estão nos valores originais", where]];
	else
		[self showToast:[NSString stringWithFormat:@"↺ %d controlo%@ reposto%@ (%@) · desfazer: botão direito no 🎲",
		                                           changed, changed == 1 ? @"" : @"s", changed == 1 ? @"" : @"s", where]];
}

- (void)resetAllClicked:(id)sender
{
	if (_plugin)
		[self toastReset:_plugin->uiResetLook (-1) group:-1];
}

- (void)tabResetClicked:(id)sender
{
	if (_plugin)
		[self toastReset:_plugin->uiResetLook (_tab) group:_tab];
}

- (void)tabDiceClicked:(id)sender
{
	if (!_plugin)
		return;
	_plugin->uiRandomize (Mugen::RandomMode::Group, _tab);
	const int locks = _plugin->uiLockedCount ();
	[self showToast:[NSString stringWithFormat:@"🎲 %@ #%u%@", MVString (Mugen::kGroupNames[_tab]), _plugin->randomCount (),
	                                           locks ? [NSString stringWithFormat:@" · %d cadeado%@ respeitado%@", locks, locks == 1 ? @"" : @"s", locks == 1 ? @"" : @"s"] : @""]];
}

- (void)sceneDiceClicked:(id)sender
{
	if (!_plugin)
		return;
	_plugin->uiRandomScene (true);
	[self showToast:[NSString stringWithFormat:@"🎲 %@ com look novo%@", MVString (Mugen::kSceneNames[Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes)]),
	                                           _plugin->uiIsLocked (Mugen::kParamScene) ? @" (a Cena tem cadeado: só os efeitos mudaram)" : @""]];
}

- (void)sceneOnlyDiceClicked:(id)sender
{
	if (!_plugin)
		return;
	if (_plugin->uiIsLocked (Mugen::kParamScene))
	{
		[self showToast:@"🔒 A Cena tem cadeado — tira-o para mudar de cena"];
		return;
	}
	_plugin->uiRandomScene (false);
	[self showToast:[NSString stringWithFormat:@"🎲 %@", MVString (Mugen::kSceneNames[Mugen::normToIndex (_plugin->uiParam (Mugen::kParamScene), Mugen::kNumScenes)])]];
}

- (void)clearLocks:(id)sender
{
	if (!_plugin)
		return;
	_plugin->uiClearLocks ();
	[self refreshLocks];
	[self showToast:@"🔓 Todos os cadeados foram tirados"];
}

// -----------------------------------------------------------------------------
- (void)syncFromHost:(NSTimer*)timer
{
	if (!_plugin)
		return;

	const double now = CACurrentMediaTime ();

	// rede de segurança: se o rato foi largado fora do slider, fechar a edição
	if (_editing.count > 0 && [NSEvent pressedMouseButtons] == 0)
	{
		NSMutableIndexSet* open = [_editing mutableCopy];
		[open enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
		  [self endEdit:(ParamId)idx];
		}];
	}

	// modo repouso (sem som há 4 s) e mudanças de Desempenho → imagens por segundo
	{
		if ([_renderer hasSignal] || _plugin->uiMorphProgress () >= 0.f || _gallery)
			_lastSignalTime = now;
		const BOOL idle = (now - _lastSignalTime) > 4.0;
		const int perf = Mugen::normToIndex (_plugin->uiParam (Mugen::kParamPerformance), Mugen::kNumPerformance);
		if (idle != _idle || perf != _perfMode)
		{
			_idle = idle;
			_perfMode = perf;
			[self updateMainFPS];
		}
	}
	if (_gallery)
		[_gallery updateTileVisibility];

	// painel escondido: não vale a pena atualizar controlos que ninguém vê
	for (NSUInteger i = 0; _panelVisible && i < _controls.count; ++i)
	{
		NSControl* c = _controls[i];
		const ParamId pid = (ParamId)c.tag;
		const bool userBusy = [_editing containsIndex:pid] || (now - _lastUserEdit[pid]) < 0.4;
		if (!userBusy)
		{
			const double v = _plugin->uiParam (pid);
			const ParamSpec& spec = Mugen::paramSpec (pid);
			// atenção: NSPopUpButton é uma subclasse de NSButton — testar primeiro
			if ([c isKindOfClass:[NSPopUpButton class]])
			{
				const NSInteger idx = Mugen::normToIndex (v, spec.numItems);
				NSPopUpButton* popup = (NSPopUpButton*)c;
				if (popup.indexOfSelectedItem != idx)
					[popup selectItemAtIndex:idx];
			}
			else if ([c isKindOfClass:[NSButton class]])
			{
				NSButton* check = (NSButton*)c;
				const NSControlStateValue st = (v >= 0.5) ? NSControlStateValueOn : NSControlStateValueOff;
				if (check.state != st)
					check.state = st;
			}
			else if (std::fabs (c.doubleValue - v) > 1.0e-6)
			{
				c.doubleValue = v;
			}
		}
		[self updateLabelAt:i];
	}

	// memórias (podem mudar pela automação ou ao abrir um projeto)
	if (_panelVisible)
		[self refreshMemoryButtons];

	// 🎲 Imagem só aparece quando há uma imagem
	const BOOL hasImg = _plugin->hasImage () ? YES : NO;
	if (_imageDice.hidden == hasImg)
		_imageDice.hidden = !hasImg;

	// faixa da cena e galeria
	[self refreshSceneUI];

	// separador "Extra" segue a cena; controlos sem efeito ficam apagados
	[self updateImageSection];
	if (_panelVisible)
	{
		[self refreshApplicability];
		[self refreshLocks];
	}

	// cores (podem mudar ao abrir um projeto)
	for (NSUInteger k = 0; _panelVisible && k < _wells.count; ++k)
	{
		NSColorWell* well = _wells[k];
		const uint32_t rgb = _plugin->customColor ((int)k);
		if (!well.isActive && rgb != _wellRGB[k])
		{
			_wellRGB[k] = rgb;
			well.color = [self colorFromRGB:rgb];
		}
	}

	// informação no canto (mensagem curta > transição > sem sinal > cena/BPM)
	if (_toast && now < _toastUntil)
		_info.stringValue = _toast;
	else if (_plugin->uiMorphProgress () >= 0.f)
		_info.stringValue = [_renderer statusText];
	else if (![_renderer hasSignal])
		_info.stringValue = @"Sem sinal de áudio — toca algo nesta pista";
	else
		_info.stringValue = [_renderer statusText];
}

@end

// =============================================================================
#pragma mark - IPlugView (ponte VST3 ⇄ Cocoa)
// =============================================================================
namespace Mugen {

class MacVisualView : public Steinberg::Vst::EditorView
{
public:
	MacVisualView (MugenVisualizer* p, Steinberg::ViewRect* r)
	: EditorView (p, r), plugin (p)
	{
	}

	~MacVisualView () override { releaseNative (); }

	Steinberg::tresult PLUGIN_API isPlatformTypeSupported (Steinberg::FIDString type) SMTG_OVERRIDE
	{
		return (type && std::strcmp (type, Steinberg::kPlatformTypeNSView) == 0) ? Steinberg::kResultTrue
		                                                                          : Steinberg::kResultFalse;
	}

	Steinberg::tresult PLUGIN_API attached (void* parent, Steinberg::FIDString type) SMTG_OVERRIDE
	{
		if (!parent || isPlatformTypeSupported (type) != Steinberg::kResultTrue)
			return Steinberg::kResultFalse;

		releaseNative ();

		NSView* parentView = (__bridge NSView*)parent;
		const NSRect frame = NSMakeRect (0, 0, rect.getWidth (), rect.getHeight ());
		MugenVis019MainView* view = [[MugenVis019MainView alloc] initWithFrame:frame plugin:plugin];
		MacVisualView* selfPtr = this; // o bloco é largado em releaseNative, antes de esta vista morrer
		view.resizeRequest = ^BOOL (CGFloat w, CGFloat h) {
		  return selfPtr->requestResize ((int)std::lround (w), (int)std::lround (h)) ? YES : NO;
		};
		[parentView addSubview:view];
		nativeView = (void*)CFBridgingRetain (view);

		return EditorView::attached (parent, type);
	}

	Steinberg::tresult PLUGIN_API removed () SMTG_OVERRIDE
	{
		releaseNative ();
		return EditorView::removed ();
	}

	Steinberg::tresult PLUGIN_API onSize (Steinberg::ViewRect* newSize) SMTG_OVERRIDE
	{
		if (!newSize)
			return Steinberg::kInvalidArgument;
		EditorView::onSize (newSize);
		if (plugin)
		{
			// lembrar o tamanho para a próxima vez que o editor abrir
			plugin->uiViewWidth = newSize->getWidth ();
			plugin->uiViewHeight = newSize->getHeight ();
		}
		if (nativeView)
		{
			MugenVis019MainView* view = (__bridge MugenVis019MainView*)nativeView;
			[view setFrame:NSMakeRect (0, 0, newSize->getWidth (), newSize->getHeight ())];
		}
		return Steinberg::kResultTrue;
	}

	Steinberg::tresult PLUGIN_API canResize () SMTG_OVERRIDE { return Steinberg::kResultTrue; }

	Steinberg::tresult PLUGIN_API checkSizeConstraint (Steinberg::ViewRect* r) SMTG_OVERRIDE
	{
		if (!r)
			return Steinberg::kInvalidArgument;
		const int w = std::clamp<int> (r->getWidth (), kViewMinWidth, kViewMaxWidth);
		const int h = std::clamp<int> (r->getHeight (), kViewMinHeight, kViewMaxHeight);
		r->right = r->left + w;
		r->bottom = r->top + h;
		return Steinberg::kResultTrue;
	}

	// Pede à DAW uma janela com outro tamanho (para mostrar/esconder o painel)
	bool requestResize (int w, int h)
	{
		if (!plugFrame)
			return false;
		Steinberg::ViewRect r (0, 0, w, h);
		checkSizeConstraint (&r);
		return plugFrame->resizeView (this, &r) == Steinberg::kResultTrue;
	}

private:
	void releaseNative ()
	{
		if (!nativeView)
			return;
		MugenVis019MainView* view = (MugenVis019MainView*)CFBridgingRelease (nativeView);
		nativeView = nullptr;
		view.resizeRequest = nil;
		[view detach];
		[view removeFromSuperview];
	}

	MugenVisualizer* plugin;
	void* nativeView = nullptr; // MugenVis019MainView retido manualmente
};

//------------------------------------------------------------------------------
Steinberg::IPlugView* createVisualView (MugenVisualizer* plugin)
{
	// abre com o último tamanho usado (a primeira vez: quadrada, só visuais)
	int w = kViewDefaultWidth;
	int h = kViewDefaultHeight;
	if (plugin)
	{
		w = std::clamp (plugin->uiViewWidth, kViewMinWidth, kViewMaxWidth);
		h = std::clamp (plugin->uiViewHeight, kViewMinHeight, kViewMaxHeight);
	}
	Steinberg::ViewRect r (0, 0, w, h);
	return new MacVisualView (plugin, &r);
}

} // namespace Mugen
