// =============================================================================
//  Mugen Visualizer — interface gráfica para macOS (Cocoa + Metal)
//  Made by Mugen
//
//  Estrutura:
//    MacVisualView (C++, IPlugView do VST3)
//      └── MugenVis100MainView (NSView)
//            ├── MTKView  ← desenhado pela GPU a 60 fps pelo MugenVis100Renderer
//            ├── etiqueta de informação (BPM / sem sinal)
//            └── painel de controlos (menus + sliders ligados aos parâmetros)
//
//  Os nomes das classes Objective-C têm o prefixo "MugenVis100" para não
//  colidirem com outros plugins carregados no mesmo programa.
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

#include "public.sdk/source/vst/vsteditcontroller.h"

#include <algorithm>
#include <cmath>
#include <cstring>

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
	kUBeatCount, kUBassPhase, kUActive,
	kUCount = 32
};

static NSColor* MVColor (CGFloat r, CGFloat g, CGFloat b, CGFloat a = 1.0)
{
	return [NSColor colorWithCalibratedRed:r green:g blue:b alpha:a];
}

// =============================================================================
#pragma mark - Renderer (GPU)
// =============================================================================
@interface MugenVis100Renderer : NSObject <MTKViewDelegate>
- (instancetype)initWithPlugin:(MugenVisualizer*)plugin view:(MTKView*)view;
- (void)detach;
- (NSString*)errorText;
- (float)currentBpm;
- (BOOL)hasSignal;
@end

@implementation MugenVis100Renderer
{
	MugenVisualizer* _plugin; // não é dono: o EditorView mantém o plugin vivo
	id<MTLDevice> _device;
	id<MTLCommandQueue> _queue;
	id<MTLRenderPipelineState> _feedbackPSO;
	id<MTLRenderPipelineState> _postPSO;
	id<MTLSamplerState> _sampler;
	id<MTLTexture> _texA; // frame anterior (lido)
	id<MTLTexture> _texB; // frame novo (escrito)
	NSUInteger _texWidth;
	NSUInteger _texHeight;

	VisualFrame _frame;
	double _startTime;
	double _lastTime;
	float _beatPulse;
	uint32_t _lastBeatCount;
	float _bassPhase;
	BOOL _active;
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
	_beatPulse = 0.f;
	_lastBeatCount = 0;
	_bassPhase = 0.f;
	_active = NO;
	_texWidth = 0;
	_texHeight = 0;

	if (!_device)
	{
		_error = @"Metal não está disponível neste Mac.";
		return self;
	}

	_queue = [_device newCommandQueue];

	// Compilar os shaders (texto embutido no plugin)
	NSError* err = nil;
	NSString* src = [NSString stringWithUTF8String:kMugenMetalShaderSource];
	MTLCompileOptions* opts = [[MTLCompileOptions alloc] init];
	id<MTLLibrary> lib = [_device newLibraryWithSource:src options:opts error:&err];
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
	_feedbackPSO = [_device newRenderPipelineStateWithDescriptor:d1 error:&err];

	MTLRenderPipelineDescriptor* d2 = [[MTLRenderPipelineDescriptor alloc] init];
	d2.label = @"MugenVisualizer.post";
	d2.vertexFunction = vfn;
	d2.fragmentFunction = fpost;
	d2.colorAttachments[0].pixelFormat = view.colorPixelFormat;
	_postPSO = [_device newRenderPipelineStateWithDescriptor:d2 error:&err];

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
	_sampler = [_device newSamplerStateWithDescriptor:sd];

	return self;
}

- (void)detach
{
	_plugin = nullptr;
}

- (NSString*)errorText { return _error; }
- (float)currentBpm { return _frame.bpmEstimate; }
- (BOOL)hasSignal { return _active && _frame.rms > 0.02f; }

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
	_texWidth = w;
	_texHeight = h;

	if (!_texA || !_texB)
		return;

	id<MTLCommandBuffer> cb = [_queue commandBuffer];
	for (id<MTLTexture> tex in @[ _texA, _texB ])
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

- (void)drawInMTKView:(MTKView*)view
{
	if (!_plugin || !_feedbackPSO || !_postPSO || !_queue)
		return;

	const CGSize ds = view.drawableSize;
	const NSUInteger w = (NSUInteger)std::max (1.0, std::floor (ds.width));
	const NSUInteger h = (NSUInteger)std::max (1.0, std::floor (ds.height));
	[self ensureTexturesWidth:w height:h];
	if (!_texA || !_texB)
		return;

	// --- tempo ---------------------------------------------------------------
	const double now = CACurrentMediaTime ();
	const float dt = (float)std::clamp (now - _lastTime, 0.0, 0.1);
	_lastTime = now;
	const float tsec = (float)std::fmod (now - _startTime, 100000.0);

	// --- áudio ---------------------------------------------------------------
	_plugin->fetchVisualFrame (_frame);
	_active = _plugin->secondsSinceLastProcess () < 0.5;
	if (!_active)
		[self fadeFrame:std::exp (-dt * 3.0f)];

	if (_frame.beatCount != _lastBeatCount)
	{
		_lastBeatCount = _frame.beatCount;
		if (_active)
			_beatPulse = std::max (_beatPulse, 0.5f + 0.5f * _frame.beatStrength);
	}
	_beatPulse *= std::exp (-dt * 5.5f);
	_bassPhase = std::fmod (_bassPhase + _frame.low * dt * 2.0f, 1000.0f);

	// --- parâmetros ----------------------------------------------------------
	auto P = [&] (ParamId id) { return (float)_plugin->uiParam (id); };
	auto bipolar = [&] (ParamId id) { return P (id) * 2.0f - 1.0f; };

	const int scene = Mugen::normToIndex (P (Mugen::kParamScene), Mugen::kNumScenes);
	const int palette = Mugen::normToIndex (P (Mugen::kParamPalette), Mugen::kNumPalettes);
	const int symIdx = Mugen::normToIndex (P (Mugen::kParamSymmetry), Mugen::kNumSymmetries);

	float U[kUCount] = {};
	U[kUTime] = tsec;
	U[kUDt] = dt;
	U[kUWidth] = (float)w;
	U[kUHeight] = (float)h;
	U[kURms] = _frame.rms;
	U[kUPeak] = _frame.peak;
	U[kULow] = _frame.low;
	U[kUMid] = _frame.mid;
	U[kUHigh] = _frame.high;
	U[kUCentroid] = _frame.centroid;
	U[kUFlux] = _frame.flux;
	U[kUBeat] = _beatPulse;
	U[kUScene] = (float)scene;
	U[kUPalette] = (float)palette;
	U[kUSymmetry] = (float)Mugen::kSymmetrySegments[symIdx];
	U[kUFeedback] = P (Mugen::kParamFeedback);
	U[kUZoom] = bipolar (Mugen::kParamZoom);
	U[kURotation] = bipolar (Mugen::kParamRotation);
	U[kUWarp] = P (Mugen::kParamWarp);
	U[kUGlitch] = P (Mugen::kParamGlitch);
	U[kUBeatReact] = P (Mugen::kParamBeatReact);
	U[kUHue] = P (Mugen::kParamHue);
	U[kUBrightness] = P (Mugen::kParamBrightness);
	U[kUStereo] = _frame.stereoWidth;
	U[kUBeatCount] = (float)(_frame.beatCount % 1000u);
	U[kUBassPhase] = _bassPhase;
	U[kUActive] = _active ? 1.0f : 0.0f;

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
	[e1 setFragmentSamplerState:_sampler atIndex:0];
	[e1 setFragmentBytes:U length:sizeof (U) atIndex:0];
	[e1 setFragmentBytes:_frame.bands length:sizeof (_frame.bands) atIndex:1];
	[e1 setFragmentBytes:_frame.waveform length:sizeof (_frame.waveform) atIndex:2];
	[e1 setFragmentBytes:_frame.bandsPeak length:sizeof (_frame.bandsPeak) atIndex:3];
	[e1 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
	[e1 endEncoding];

	// --- passo 2: pós-processamento (texB → ecrã) ---------------------------
	MTLRenderPassDescriptor* rp2 = view.currentRenderPassDescriptor;
	id<CAMetalDrawable> drawable = view.currentDrawable;
	if (rp2 && drawable)
	{
		rp2.colorAttachments[0].loadAction = MTLLoadActionDontCare;
		id<MTLRenderCommandEncoder> e2 = [cb renderCommandEncoderWithDescriptor:rp2];
		[e2 setRenderPipelineState:_postPSO];
		[e2 setFragmentTexture:_texB atIndex:0];
		[e2 setFragmentSamplerState:_sampler atIndex:0];
		[e2 setFragmentBytes:U length:sizeof (U) atIndex:0];
		[e2 drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
		[e2 endEncoding];
		[cb presentDrawable:drawable];
	}
	[cb commit];

	// o frame novo passa a ser o "anterior"
	id<MTLTexture> tmp = _texA;
	_texA = _texB;
	_texB = tmp;
}

@end

// =============================================================================
#pragma mark - Vista principal (visuais + painel de controlos)
// =============================================================================
@interface MugenVis100MainView : NSView
- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin;
- (void)detach;
@end

@implementation MugenVis100MainView
{
	MugenVisualizer* _plugin;
	MTKView* _mtk;
	MugenVis100Renderer* _renderer;
	NSView* _panel;
	NSTextField* _title;
	NSTextField* _credit;
	NSTextField* _info;
	NSTextField* _errorLabel;
	NSMutableArray<NSControl*>* _controls;     // um por parâmetro visível
	NSMutableArray<NSTextField*>* _labels;     // nome + valor por cima de cada controlo
	NSTimer* _syncTimer;
	NSMutableIndexSet* _editing;               // parâmetros a ser arrastados agora
	double _lastUserEdit[Mugen::kNumParams];
}

static const CGFloat kPanelHeaderH = 26.0;
static const CGFloat kRowH = 46.0;
static const int kColumns = 7;

- (BOOL)isFlipped { return NO; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { return YES; }

- (instancetype)initWithFrame:(NSRect)frame plugin:(MugenVisualizer*)plugin
{
	self = [super initWithFrame:frame];
	if (!self)
		return nil;

	_plugin = plugin;
	_controls = [NSMutableArray array];
	_labels = [NSMutableArray array];
	_editing = [NSMutableIndexSet indexSet];
	for (int i = 0; i < (int)Mugen::kNumParams; ++i)
		_lastUserEdit[i] = 0.0;

	self.wantsLayer = YES;
	self.layer.backgroundColor = MVColor (0.03, 0.03, 0.04).CGColor;
	self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	self.autoresizesSubviews = YES;

	// --- área dos visuais ----------------------------------------------------
	id<MTLDevice> device = MTLCreateSystemDefaultDevice ();
	_mtk = [[MTKView alloc] initWithFrame:NSZeroRect device:device];
	_mtk.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
	_mtk.clearColor = MTLClearColorMake (0, 0, 0, 1);
	_mtk.framebufferOnly = YES;
	_mtk.preferredFramesPerSecond = 60;
	_mtk.enableSetNeedsDisplay = NO;
	_mtk.paused = NO;
	[self addSubview:_mtk];

	_renderer = [[MugenVis100Renderer alloc] initWithPlugin:plugin view:_mtk];
	_mtk.delegate = _renderer;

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

	_title = [self makeLabel:@"MUGEN VISUALIZER" size:12 weight:NSFontWeightBold];
	_title.textColor = MVColor (0.92, 0.92, 0.96);
	[_panel addSubview:_title];

	_credit = [self makeLabel:@"Made by Mugen  ·  v" VERSION_STR size:11 weight:NSFontWeightRegular];
	_credit.textColor = MVColor (0.65, 0.62, 0.78);
	_credit.alignment = NSTextAlignmentRight;
	[_panel addSubview:_credit];

	for (int i = 0; i < (int)Mugen::kNumParams; ++i)
	{
		const ParamSpec& spec = Mugen::paramSpec ((ParamId)i);
		if ((int)spec.id == (int)Mugen::kParamBypass)
			continue; // o bypass é do host

		NSTextField* label = [self makeLabel:@"" size:10 weight:NSFontWeightMedium];
		label.textColor = MVColor (0.75, 0.75, 0.82);
		[_panel addSubview:label];
		[_labels addObject:label];

		NSControl* control = nil;
		if (spec.kind == ParamKind::List)
		{
			NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
			for (int k = 0; k < spec.numItems; ++k)
				[popup addItemWithTitle:[NSString stringWithUTF8String:spec.items[k]]];
			popup.controlSize = NSControlSizeSmall;
			popup.font = [NSFont systemFontOfSize:11];
			popup.target = self;
			popup.action = @selector (popupChanged:);
			control = popup;
		}
		else
		{
			NSSlider* slider = [NSSlider sliderWithValue:spec.defaultNorm
			                                    minValue:0.0
			                                    maxValue:1.0
			                                      target:self
			                                      action:@selector (sliderChanged:)];
			slider.continuous = YES;
			slider.controlSize = NSControlSizeSmall;
			[slider sendActionOn:(NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp)];
			slider.toolTip = @"Alt+clique: repor valor original";
			control = slider;
		}
		control.tag = i;
		[_panel addSubview:control];
		[_controls addObject:control];
	}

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
- (void)detach
{
	[_syncTimer invalidate];
	_syncTimer = nil;

	// fechar edições que tenham ficado abertas
	if (_plugin)
	{
		[_editing enumerateIndexesUsingBlock:^(NSUInteger idx, BOOL* stop) {
		  self->_plugin->uiEndEdit ((ParamId)idx);
		}];
	}
	[_editing removeAllIndexes];

	_mtk.paused = YES;
	_mtk.delegate = nil;
	[_renderer detach];
	_plugin = nullptr;
}

- (void)dealloc
{
	[_syncTimer invalidate];
}

// -----------------------------------------------------------------------------
- (void)resizeSubviewsWithOldSize:(NSSize)oldSize
{
	[self doLayout];
}

- (void)doLayout
{
	const NSRect b = self.bounds;
	const int numControls = (int)_controls.count;
	const int rows = std::max (1, (numControls + kColumns - 1) / kColumns);
	const CGFloat panelH = kPanelHeaderH + rows * kRowH + 8.0;

	_panel.frame = NSMakeRect (0, 0, b.size.width, panelH);
	_mtk.frame = NSMakeRect (0, panelH, b.size.width, std::max<CGFloat> (1.0, b.size.height - panelH));

	_info.frame = NSMakeRect (12, b.size.height - 24, b.size.width - 24, 16);
	_errorLabel.frame = NSMakeRect (16, panelH + 16, b.size.width - 32, std::max<CGFloat> (20.0, b.size.height - panelH - 56));

	const CGFloat margin = 12.0;
	_title.frame = NSMakeRect (margin, panelH - kPanelHeaderH + 4, 240, 16);
	_credit.frame = NSMakeRect (b.size.width - margin - 260, panelH - kPanelHeaderH + 5, 260, 16);

	const CGFloat cellW = (b.size.width - margin * 2) / kColumns;
	for (int i = 0; i < numControls; ++i)
	{
		const int row = i / kColumns;
		const int col = i % kColumns;
		const CGFloat x = margin + col * cellW;
		const CGFloat top = panelH - kPanelHeaderH - row * kRowH;
		_labels[i].frame = NSMakeRect (x + 2, top - 18, cellW - 10, 14);
		_controls[i].frame = NSMakeRect (x, top - 42, cellW - 10, 22);
	}
}

// -----------------------------------------------------------------------------
- (void)updateLabelAt:(NSUInteger)i
{
	if (!_plugin || i >= _controls.count)
		return;
	const ParamId pid = (ParamId)_controls[i].tag;
	const ParamSpec& spec = Mugen::paramSpec (pid);
	if (spec.kind == ParamKind::List)
	{
		_labels[i].stringValue = [NSString stringWithUTF8String:spec.shortName];
		return;
	}
	char buf[64];
	Mugen::formatParam (spec, _plugin->uiParam (pid), buf, sizeof (buf));
	_labels[i].stringValue = [NSString stringWithFormat:@"%@  %@",
	                                                    [NSString stringWithUTF8String:spec.shortName],
	                                                    [NSString stringWithUTF8String:buf]];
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

- (void)sliderChanged:(NSSlider*)slider
{
	if (!_plugin)
		return;
	const ParamId pid = (ParamId)slider.tag;
	NSEvent* ev = [NSApp currentEvent];
	const NSEventType type = ev ? ev.type : NSEventTypeApplicationDefined;
	double value = slider.doubleValue;

	// Alt+clique repõe o valor original
	if (type == NSEventTypeLeftMouseDown && (ev.modifierFlags & NSEventModifierFlagOption))
	{
		value = Mugen::paramSpec (pid).defaultNorm;
		slider.doubleValue = value;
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
			[self beginEdit:pid];
			_plugin->uiPerformEdit (pid, value);
			[self endEdit:pid];
			break;
	}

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
	const double value = Mugen::indexToNorm ((int)popup.indexOfSelectedItem, spec.numItems);
	_lastUserEdit[pid] = CACurrentMediaTime ();
	[self beginEdit:pid];
	_plugin->uiPerformEdit (pid, value);
	[self endEdit:pid];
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

	for (NSUInteger i = 0; i < _controls.count; ++i)
	{
		NSControl* c = _controls[i];
		const ParamId pid = (ParamId)c.tag;
		const bool userBusy = [_editing containsIndex:pid] || (now - _lastUserEdit[pid]) < 0.4;
		if (!userBusy)
		{
			const double v = _plugin->uiParam (pid);
			if ([c isKindOfClass:[NSPopUpButton class]])
			{
				const ParamSpec& spec = Mugen::paramSpec (pid);
				const NSInteger idx = Mugen::normToIndex (v, spec.numItems);
				NSPopUpButton* popup = (NSPopUpButton*)c;
				if (popup.indexOfSelectedItem != idx)
					[popup selectItemAtIndex:idx];
			}
			else if (std::fabs (c.doubleValue - v) > 1.0e-6)
			{
				c.doubleValue = v;
			}
		}
		[self updateLabelAt:i];
	}

	// informação no canto
	if (![_renderer hasSignal])
	{
		_info.stringValue = @"Sem sinal de áudio — toca algo nesta pista";
	}
	else
	{
		const float bpm = [_renderer currentBpm];
		_info.stringValue = bpm > 0.f ? [NSString stringWithFormat:@"%.0f BPM", bpm] : @"";
	}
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
		MugenVis100MainView* view = [[MugenVis100MainView alloc] initWithFrame:frame plugin:plugin];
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
		if (nativeView)
		{
			MugenVis100MainView* view = (__bridge MugenVis100MainView*)nativeView;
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

private:
	void releaseNative ()
	{
		if (!nativeView)
			return;
		MugenVis100MainView* view = (MugenVis100MainView*)CFBridgingRelease (nativeView);
		nativeView = nullptr;
		[view detach];
		[view removeFromSuperview];
	}

	MugenVisualizer* plugin;
	void* nativeView = nullptr; // MugenVis100MainView retido manualmente
};

//------------------------------------------------------------------------------
Steinberg::IPlugView* createVisualView (MugenVisualizer* plugin)
{
	Steinberg::ViewRect r (0, 0, kViewDefaultWidth, kViewDefaultHeight);
	return new MacVisualView (plugin, &r);
}

} // namespace Mugen
