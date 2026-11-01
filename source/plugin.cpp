// =============================================================================
//  Mugen Visualizer — classe principal do plugin (implementação)
// =============================================================================
#include "plugin.h"
#include "pluginids.h"
#include "ui/visualview.h"

#include "base/source/fstreamer.h"
#include "pluginterfaces/base/ibstream.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "public.sdk/source/vst/utility/stringconvert.h"
#include "public.sdk/source/vst/vstparameters.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <string>

using namespace Steinberg;
using namespace Steinberg::Vst;

namespace Mugen {

namespace {

constexpr int32 kStateMagic = 0x4D475631; // 'MGV1'
// Versões do estado guardado no projeto:
//   1 = 0.0.1   2 = 0.0.2 (mais cenas)   3 = 0.0.3 (mais paletas + cores personalizadas)
//   4 = 0.0.4 (memórias A–H)   5 = 0.0.5 (10 cenas, Notas MIDI)
//   6 = 0.0.6 (15 cenas, imagem guardada no projeto)   7 = 0.0.7 (17 cenas)
//   8 = 0.0.8 (18 cenas, 8 modos de imagem)
//   9 = 0.0.9 (13 cenas: saíram Grelha, Onda, Raiz, Tinta, Flor da Vida)
//  10 = 0.0.10 (14 cenas: entrou a Réptil; parâmetro Abertura)
//  11 = 0.0.11 (17 cenas: Mercúrio, Giroscópio, Medusa; parâmetro Bloom)
//  12 = 0.0.12 (15 cenas: saíram Réptil e Medusa; Abertura → Desempenho)
//  13 = 0.0.13 (4 cenas novas: Nagasaki, Gaia, Draco, Imagem 3D)
//  14 = 0.0.14 (imagem líquida: 9 efeitos + 7 controlos próprios)
//  15 = 0.0.15 (+ Astra no fim da lista; Draco com formas; 4 controlos novos)
//  16 = 0.0.17 (cadeados do aleatório guardados no fim)
// Projetos antigos são convertidos ao abrir.
constexpr int32 kStateVersion = 16;
constexpr int32 kImageMagic = 0x4D474931; // 'MGI1'
constexpr int32 kColorsMagic = 0x4D474331;   // 'MGC1'
constexpr int32 kMemoriesMagic = 0x4D474D31; // 'MGM1'
constexpr int32 kLocksMagic = 0x4D474C31;    // 'MGL1' (0.0.16: cadeados)
constexpr int32 kMaxLookText = 64 * 1024;

double nowSeconds ()
{
	return MugenVisualizer::clockSeconds ();
}

//------------------------------------------------------------------------------
// Parâmetro que usa a nossa tabela (params.cpp) para texto e conversões.
//------------------------------------------------------------------------------
class MugenParameter : public Parameter
{
public:
	explicit MugenParameter (const ParamSpec& s) : spec (s)
	{
		StringConvert::convert (std::string (spec.name), info.title);
		StringConvert::convert (std::string (spec.shortName), info.shortTitle);
		info.units[0] = 0;
		info.id = spec.id;
		info.stepCount = paramStepCount (spec);
		info.defaultNormalizedValue = spec.defaultNorm;
		info.unitId = kRootUnitId;

		int32 flags = spec.automatable ? ParameterInfo::kCanAutomate : 0;
		if (spec.kind == ParamKind::List)
			flags |= ParameterInfo::kIsList;
		if (spec.id == kParamBypass)
			flags |= ParameterInfo::kIsBypass;
		info.flags = flags;

		setNormalized (spec.defaultNorm);
	}

	void toString (ParamValue valueNormalized, String128 string) const SMTG_OVERRIDE
	{
		char text[64];
		formatParam (spec, valueNormalized, text, sizeof (text));
		StringConvert::convert (std::string (text), string);
	}

	bool fromString (const TChar* string, ParamValue& valueNormalized) const SMTG_OVERRIDE
	{
		const std::string utf8 = StringConvert::convert (string);
		double n = 0.0;
		if (!parseParam (spec, utf8.c_str (), n))
			return false;
		valueNormalized = n;
		return true;
	}

	ParamValue toPlain (ParamValue valueNormalized) const SMTG_OVERRIDE
	{
		return normToPlain (spec, valueNormalized);
	}

	ParamValue toNormalized (ParamValue plainValue) const SMTG_OVERRIDE
	{
		return plainToNorm (spec, plainValue);
	}

private:
	const ParamSpec& spec;
};

} // namespace

//------------------------------------------------------------------------------
MugenVisualizer::MugenVisualizer ()
{
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
		audioParams[i].store (paramSpec (static_cast<ParamId> (i)).defaultNorm);
	for (int k = 0; k < kNumCustomColors; ++k)
		customColors[k].store (kDefaultCustomColors[k]);
}

MugenVisualizer::~MugenVisualizer () = default;

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::initialize (FUnknown* context)
{
	tresult result = SingleComponentEffect::initialize (context);
	if (result != kResultOk)
		return result;

	// Entrada e saída estéreo (também aceita mono, ver setBusArrangements)
	addAudioInput (STR16 ("Stereo In"), SpeakerArr::kStereo);
	addAudioOutput (STR16 ("Stereo Out"), SpeakerArr::kStereo);
	// Entrada MIDI: notas mudam cenas/memórias e geram pulsos
	addEventInput (STR16 ("MIDI In"), 16);

	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
		parameters.addParameter (new MugenParameter (paramSpec (static_cast<ParamId> (i))));

	// Pedir à DAW o tempo, o compasso e se está a tocar
	processContextRequirements.needTempo ()
	    .needTimeSignature ()
	    .needProjectTimeMusic ()
	    .needBarPositionMusic ()
	    .needTransportState ();

	return kResultOk;
}

tresult PLUGIN_API MugenVisualizer::terminate ()
{
	return SingleComponentEffect::terminate ();
}

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::setupProcessing (ProcessSetup& setup)
{
	// Chamado com o plugin inativo: pode alocar/calcular à vontade.
	// a análise vive do lado da interface: só avisamos a frequência nova
	tapSampleRate.store (setup.sampleRate > 1000.0 ? setup.sampleRate : 44100.0, std::memory_order_relaxed);
	tapResetSeq.fetch_add (1, std::memory_order_release);
	return SingleComponentEffect::setupProcessing (setup);
}

tresult PLUGIN_API MugenVisualizer::setActive (TBool state)
{
	if (state)
		tapResetSeq.fetch_add (1, std::memory_order_release);   // a interface recomeça a análise
	return SingleComponentEffect::setActive (state);
}

tresult PLUGIN_API MugenVisualizer::canProcessSampleSize (int32 symbolicSampleSize)
{
	return (symbolicSampleSize == kSample32 || symbolicSampleSize == kSample64) ? kResultTrue
	                                                                             : kResultFalse;
}

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::setBusArrangements (SpeakerArrangement* inputs, int32 numIns,
                                                       SpeakerArrangement* outputs, int32 numOuts)
{
	if (numIns != 1 || numOuts != 1 || !inputs || !outputs)
		return kResultFalse;

	const int32 inCh = SpeakerArr::getChannelCount (inputs[0]);
	const int32 outCh = SpeakerArr::getChannelCount (outputs[0]);
	if (inCh != outCh || (inCh != 1 && inCh != 2))
		return kResultFalse;

	auto* inBus = FCast<AudioBus> (audioInputs.at (0));
	auto* outBus = FCast<AudioBus> (audioOutputs.at (0));
	if (!inBus || !outBus)
		return kResultFalse;

	inBus->setArrangement (inputs[0]);
	outBus->setArrangement (outputs[0]);
	inBus->setName (inCh == 1 ? STR16 ("Mono In") : STR16 ("Stereo In"));
	outBus->setName (outCh == 1 ? STR16 ("Mono Out") : STR16 ("Stereo Out"));
	return kResultTrue;
}

//------------------------------------------------------------------------------
void MugenVisualizer::applyAnalyzerParams ()
{
	// (thread da interface, sob uiFetchMutex)
	const double sens = audioParams[kParamSensitivity].load (std::memory_order_relaxed);
	if (sens != appliedSensitivity)
	{
		appliedSensitivity = sens;
		analyzer.setSensitivityDb (static_cast<float> (normToPlain (paramSpec (kParamSensitivity), sens)));
	}
	const double smooth = audioParams[kParamSmoothing].load (std::memory_order_relaxed);
	if (smooth != appliedSmoothing)
	{
		appliedSmoothing = smooth;
		analyzer.setSmoothing (static_cast<float> (smooth));
	}
}

//------------------------------------------------------------------------------
// Thread de áudio: copia as amostras para o anel (só chamado com visuais abertos)
void MugenVisualizer::tapWrite (const float* left, const float* right, int numSamples) noexcept
{
	uint32_t w = tapWritePos.load (std::memory_order_relaxed);
	for (int i = 0; i < numSamples; ++i)
	{
		const uint32_t k = (w + static_cast<uint32_t> (i)) & (kTapSize - 1);
		const float l = left ? left[i] : 0.f;
		tapL[k] = l;
		tapR[k] = left ? (right ? right[i] : l) : 0.f;
	}
	tapWritePos.store (w + static_cast<uint32_t> (numSamples), std::memory_order_release);
}

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::process (ProcessData& data)
{
	// 1) mudanças de parâmetros (automação, interface...)
	if (IParameterChanges* changes = data.inputParameterChanges)
	{
		const int32 count = changes->getParameterCount ();
		for (int32 i = 0; i < count; ++i)
		{
			IParamValueQueue* queue = changes->getParameterData (i);
			if (!queue)
				continue;
			const ParamID id = queue->getParameterId ();
			const int32 points = queue->getPointCount ();
			ParamValue value = 0.0;
			int32 offset = 0;
			if (id < kNumParams && points > 0 &&
			    queue->getPoint (points - 1, offset, value) == kResultTrue)
			{
				audioParams[id].store (value, std::memory_order_relaxed);
				if (id == kParamRandomTrigger)
				{
					const bool high = value >= 0.5;
					if (high && !randomTriggerHigh)
						randomTriggerSeq.fetch_add (1, std::memory_order_release);
					randomTriggerHigh = high;
				}
				if (id == kParamMemory)
				{
					// avisar a thread principal (não se pode mexer noutros parâmetros aqui)
					const int idx = normToIndex (value, kNumMemoryItems);
					if (idx != processMemory.load (std::memory_order_relaxed))
					{
						processMemory.store (idx, std::memory_order_relaxed);
						pendingMemory.store (idx, std::memory_order_relaxed);
						pendingSeq.fetch_add (1, std::memory_order_release);
					}
				}
			}
		}
	}
	// 1b) notas MIDI
	handleMidiEvents (data.inputEvents);

	// 2) áudio
	if (data.numSamples <= 0 || data.numInputs == 0 || data.numOutputs == 0)
		return kResultOk;

	const double blockTime = nowSeconds ();
	lastProcessTime.store (blockTime, std::memory_order_relaxed);
	readTransport (data.processContext, blockTime);

	AudioBusBuffers& inBus = data.inputs[0];
	AudioBusBuffers& outBus = data.outputs[0];
	const int32 inCh = inBus.numChannels;
	const int32 outCh = outBus.numChannels;
	const bool bypass = audioParams[kParamBypass].load (std::memory_order_relaxed) >= 0.5;
	// só alimentar os visuais se algum estiver aberto (pediu dados há menos de 1 s)
	const bool visualsOpen = (blockTime - uiLastFetch.load (std::memory_order_relaxed)) < 1.0;

	if (data.symbolicSampleSize == kSample32)
		processAudio<Sample32> (inBus.channelBuffers32, outBus.channelBuffers32, inCh, outCh,
		                        data.numSamples, visualsOpen, bypass);
	else
		processAudio<Sample64> (inBus.channelBuffers64, outBus.channelBuffers64, inCh, outCh,
		                        data.numSamples, visualsOpen, bypass);

	// O som não é alterado: as flags de silêncio passam iguais
	outBus.silenceFlags = inBus.silenceFlags;
	return kResultOk;
}

//------------------------------------------------------------------------------
template <typename SampleType>
void MugenVisualizer::processAudio (SampleType** in, SampleType** out, int32 numInChannels,
                                    int32 numOutChannels, int32 numSamples, bool feedVisuals, bool bypass)
{
	// a) passar o som de entrada para a saída, sem mexer
	for (int32 c = 0; c < numOutChannels; ++c)
	{
		if (!out || !out[c])
			continue;
		if (c < numInChannels && in && in[c])
		{
			if (in[c] != out[c])
				std::memcpy (out[c], in[c], sizeof (SampleType) * static_cast<size_t> (numSamples));
		}
		else
		{
			std::memset (out[c], 0, sizeof (SampleType) * static_cast<size_t> (numSamples));
		}
	}

	// b) visuais fechados: acabou-se o trabalho (custo ~zero para o Ableton)
	if (!feedVisuals)
		return;

	// c) copiar para o anel dos visuais (em bypass vai silêncio: os visuais apagam-se devagar)
	const bool haveInput = !bypass && in && numInChannels > 0 && in[0];
	if (!haveInput)
	{
		tapWrite (nullptr, nullptr, numSamples);
		return;
	}

	const SampleType* left = in[0];
	const SampleType* right = (numInChannels > 1 && in[1]) ? in[1] : nullptr;

	if constexpr (sizeof (SampleType) == sizeof (float))
	{
		tapWrite (reinterpret_cast<const float*> (left), reinterpret_cast<const float*> (right), numSamples);
	}
	else
	{
		// 64 bits → converter para float em pedaços (sem alocar memória)
		constexpr int32 kChunk = 256;
		float l32[kChunk];
		float r32[kChunk];
		for (int32 pos = 0; pos < numSamples; pos += kChunk)
		{
			const int32 n = std::min (kChunk, numSamples - pos);
			for (int32 i = 0; i < n; ++i)
			{
				l32[i] = static_cast<float> (left[pos + i]);
				r32[i] = right ? static_cast<float> (right[pos + i]) : l32[i];
			}
			tapWrite (l32, r32, n);
		}
	}
}

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::setState (IBStream* state)
{
	if (!state)
		return kResultFalse;

	IBStreamer s (state, kLittleEndian);
	int32 magic = 0, version = 0, count = 0;
	if (!s.readInt32 (magic) || magic != kStateMagic)
		return kResultFalse;
	if (!s.readInt32 (version) || version < 1)
		return kResultFalse;
	if (!s.readInt32 (count) || count < 0 || count > 1024)
		return kResultFalse;

	// Parâmetros que não existiam na versão guardada ficam com o valor por defeito
	for (int32 i = 0; i < static_cast<int32> (kNumParams); ++i)
	{
		const double def = paramSpec (static_cast<ParamId> (i)).defaultNorm;
		audioParams[i].store (def);
		SingleComponentEffect::setParamNormalized (static_cast<ParamID> (i), def);
	}
	for (int k = 0; k < kNumCustomColors; ++k)
		customColors[k].store (kDefaultCustomColors[k], std::memory_order_relaxed);
	{
		std::lock_guard<std::mutex> lock (memMutex);
		for (int k = 0; k < kNumMemories; ++k)
		{
			memoryUsed[k] = false;
			memories[k] = Look ();
		}
	}

	for (int32 i = 0; i < count; ++i)
	{
		int32 id = 0;
		double value = 0.0;
		if (!s.readInt32 (id) || !s.readDouble (value))
			return kResultFalse;
		// IDs desconhecidos (de versões futuras) são ignorados
		if (id >= 0 && id < static_cast<int32> (kNumParams))
		{
			value = std::clamp (value, 0.0, 1.0);
			// 0.0.1 tinha 5 cenas: manter a mesma cena com a lista nova de 7
			// cenas: projetos até à 0.0.8 usavam a lista antiga (que só crescia);
			// passar para a lista atual de 13 (as cenas que saíram vão para a
			// mais parecida)
			// (cada versão tinha a sua lista; as cenas que saíram passam para a mais parecida)
			if (version < 15 && id == kParamScene)
			{
				const SceneList list = sceneListForState (version);
				value = indexToNorm (convertScene (normToIndex (value, legacySceneCount (version)), list), kNumScenes);
			}
			// o parâmetro deste lugar era a "Abertura" do Réptil: passa ao valor por defeito
			if (version < 12 && id == kParamPerformance)
				value = paramSpec (kParamPerformance).defaultNorm;
			// efeitos de imagem: antes da 0.0.13 eram 2D (→ Mármore); na 0.0.13 eram 6
			if (version < 13 && id == kParamImageMode)
				value = 0.0;
			else if (version < 14 && id == kParamImageMode)
				value = indexToNorm (convertImageModeV013 (normToIndex (value, kNumImageModesV013)), kNumImageModes);
			// até à 0.0.2 havia 4 paletas: manter a mesma com a lista nova de 5
			if (version < 3 && id == kParamPalette)
				value = indexToNorm (normToIndex (value, kNumPalettesV002), kNumPalettes);
			audioParams[id].store (value);
			SingleComponentEffect::setParamNormalized (static_cast<ParamID> (id), value);
		}
	}

	// Cores personalizadas (a partir da versão 3)
	if (version >= 3)
	{
		int32 cmagic = 0, ccount = 0;
		if (s.readInt32 (cmagic) && cmagic == kColorsMagic && s.readInt32 (ccount) && ccount >= 0 &&
		    ccount <= 64)
		{
			for (int32 k = 0; k < ccount; ++k)
			{
				int32 rgb = 0;
				if (!s.readInt32 (rgb))
					break;
				if (k < kNumCustomColors)
					customColors[k].store (static_cast<uint32_t> (rgb) & 0xFFFFFFu, std::memory_order_relaxed);
			}
		}
	}

	// Memórias A–H (a partir da versão 4), cada uma em texto de preset
	if (version >= 4)
	{
		int32 mmagic = 0, mcount = 0;
		if (s.readInt32 (mmagic) && mmagic == kMemoriesMagic && s.readInt32 (mcount) && mcount >= 0 &&
		    mcount <= 64)
		{
			std::lock_guard<std::mutex> lock (memMutex);
			for (int32 k = 0; k < mcount; ++k)
			{
				int32 len = 0;
				if (!s.readInt32 (len) || len < 0 || len > kMaxLookText)
					break;
				std::string text (static_cast<size_t> (len), '\0');
				int32 got = 0;
				if (len > 0 && (s.getStream ()->read (&text[0], len, &got) != kResultOk || got != len))
					break;
				Look look;
				if (k < kNumMemories && len > 0 && parseLook (text, look))
				{
					memories[k] = look;
					memoryUsed[k] = true;
				}
			}
		}
	}

	// Imagem (a partir da versão 6). Um projeto sem imagem limpa a anterior.
	{
		std::vector<uint8_t> jpeg;
		int32 iw = 0, ih = 0;
		if (version >= 6)
		{
			int32 imagic = 0, len = 0;
			if (s.readInt32 (imagic) && imagic == kImageMagic && s.readInt32 (iw) && s.readInt32 (ih) &&
			    s.readInt32 (len) && len > 0 && static_cast<size_t> (len) <= kMaxImageBytes)
			{
				jpeg.resize (static_cast<size_t> (len));
				int32 got = 0;
				if (s.getStream ()->read (jpeg.data (), len, &got) != kResultOk || got != len)
					jpeg.clear ();
			}
		}
		std::lock_guard<std::mutex> lock (imageMutex);
		const bool changed = !(jpeg.empty () && imageJpeg.empty ());
		imageJpeg = std::move (jpeg);
		imageWidth = imageJpeg.empty () ? 0 : iw;
		imageHeight = imageJpeg.empty () ? 0 : ih;
		if (changed)
			imageSeq.fetch_add (1, std::memory_order_release);
	}

	// Cadeados (a partir da versão 16). Um projeto antigo abre sem cadeados.
	std::fill (std::begin (lockedParams), std::end (lockedParams), false);
	if (version >= 16)
	{
		int32 lmagic = 0, lcount = 0;
		if (s.readInt32 (lmagic) && lmagic == kLocksMagic && s.readInt32 (lcount) && lcount >= 0 && lcount <= 512)
		{
			for (int32 k = 0; k < lcount; ++k)
			{
				int32 id = -1;
				if (!s.readInt32 (id))
					break;
				if (id >= 0 && id < static_cast<int32> (kNumParams))
					lockedParams[id] = true;
			}
		}
	}

	// A memória guardada no projeto já está aplicada (os parâmetros são esses)
	const int mem = normToIndex (audioParams[kParamMemory].load (), kNumMemoryItems);
	processMemory.store (mem);
	pendingMemory.store (mem);
	appliedMemory = mem;
	handledSeq = pendingSeq.load ();
	// abrir um projeto com o gatilho ligado não deve gerar um look aleatório
	randomTriggerHigh = audioParams[kParamRandomTrigger].load () >= 0.5;
	handledRandomSeq = randomTriggerSeq.load ();
	morphActive = false;
	return kResultOk;
}

tresult PLUGIN_API MugenVisualizer::getState (IBStream* state)
{
	if (!state)
		return kResultFalse;

	IBStreamer s (state, kLittleEndian);
	s.writeInt32 (kStateMagic);
	s.writeInt32 (kStateVersion);
	s.writeInt32 (kNumParams);
	for (int32 i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		s.writeInt32 (i);
		s.writeDouble (getParamNormalized (static_cast<ParamID> (i)));
	}
	s.writeInt32 (kColorsMagic);
	s.writeInt32 (kNumCustomColors);
	for (int k = 0; k < kNumCustomColors; ++k)
		s.writeInt32 (static_cast<int32> (customColors[k].load (std::memory_order_relaxed)));

	s.writeInt32 (kMemoriesMagic);
	s.writeInt32 (kNumMemories);
	{
		std::lock_guard<std::mutex> lock (memMutex);
		for (int k = 0; k < kNumMemories; ++k)
		{
			const std::string text = memoryUsed[k] ? serializeLook (memories[k]) : std::string ();
			s.writeInt32 (static_cast<int32> (text.size ()));
			if (!text.empty ())
				state->write (const_cast<char*> (text.data ()), static_cast<int32> (text.size ()), nullptr);
		}
	}

	s.writeInt32 (kImageMagic);
	{
		std::lock_guard<std::mutex> lock (imageMutex);
		s.writeInt32 (imageWidth);
		s.writeInt32 (imageHeight);
		s.writeInt32 (static_cast<int32> (imageJpeg.size ()));
		if (!imageJpeg.empty ())
			state->write (imageJpeg.data (), static_cast<int32> (imageJpeg.size ()), nullptr);
	}

	s.writeInt32 (kLocksMagic);
	s.writeInt32 (uiLockedCount ());
	for (int32 i = 0; i < static_cast<int32> (kNumParams); ++i)
		if (lockedParams[i])
			s.writeInt32 (i);
	return kResultOk;
}

//==============================================================================
//  IMAGEM
//==============================================================================
void MugenVisualizer::uiSetImage (std::vector<uint8_t> jpeg, int width, int height)
{
	if (jpeg.empty () || jpeg.size () > kMaxImageBytes)
		return;
	{
		std::lock_guard<std::mutex> lock (imageMutex);
		imageJpeg = std::move (jpeg);
		imageWidth = width;
		imageHeight = height;
	}
	imageSeq.fetch_add (1, std::memory_order_release);
	markDirty ();
}

void MugenVisualizer::uiClearImage ()
{
	{
		std::lock_guard<std::mutex> lock (imageMutex);
		if (imageJpeg.empty ())
			return;
		imageJpeg.clear ();
		imageWidth = imageHeight = 0;
	}
	imageSeq.fetch_add (1, std::memory_order_release);
	markDirty ();
}

bool MugenVisualizer::hasImage () const
{
	std::lock_guard<std::mutex> lock (imageMutex);
	return !imageJpeg.empty ();
}

void MugenVisualizer::imageSize (int& w, int& h) const
{
	std::lock_guard<std::mutex> lock (imageMutex);
	w = imageWidth;
	h = imageHeight;
}

bool MugenVisualizer::uiImageIfChanged (uint32_t& version, std::vector<uint8_t>& out, int& w, int& h) const
{
	const uint32_t v = imageSeq.load (std::memory_order_acquire);
	if (v == version)
		return false;
	std::lock_guard<std::mutex> lock (imageMutex);
	version = imageSeq.load (std::memory_order_acquire);
	out = imageJpeg;
	w = imageWidth;
	h = imageHeight;
	return true;
}

//------------------------------------------------------------------------------
uint32_t MugenVisualizer::customColor (int index) const
{
	if (index < 0 || index >= kNumCustomColors)
		return 0;
	return customColors[index].load (std::memory_order_relaxed);
}

void MugenVisualizer::uiSetCustomColor (int index, uint32_t rgb)
{
	if (index < 0 || index >= kNumCustomColors)
		return;
	rgb &= 0xFFFFFFu;
	if (customColors[index].exchange (rgb, std::memory_order_relaxed) == rgb)
		return;
	// As cores não são parâmetros: avisar a DAW de que o projeto mudou
	// (para perguntar se queres guardar ao fechar).
	markDirty ();
}

void MugenVisualizer::markDirty ()
{
	if (componentHandler2)
		componentHandler2->setDirty (true);
}

//==============================================================================
//  LOOKS: memórias, presets e transição
//==============================================================================
namespace {
inline float easeInOut (double x)
{
	x = std::clamp (x, 0.0, 1.0);
	return static_cast<float> (x * x * (3.0 - 2.0 * x));
}
} // namespace

double MugenVisualizer::transitionSeconds () const
{
	const int idx = normToIndex (uiParam (kParamTransition), kNumTransitions);
	const TransitionLength& len = kTransitionLengths[idx];
	if (len.beats <= 0.0 && len.bars <= 0.0)
		return 0.0;

	// tempo: o da DAW se existir; senão o estimado; senão 120 BPM
	double tempo = 120.0;
	double barLen = 4.0;
	{
		std::lock_guard<std::mutex> lock (uiFetchMutex);
		if (uiFrameCache.hostTransportValid && uiFrameCache.hostTempo > 1.0)
		{
			tempo = uiFrameCache.hostTempo;
			if (uiFrameCache.hostBarLength > 0.0)
				barLen = uiFrameCache.hostBarLength;
		}
		else if (uiFrameCache.bpmEstimate > 1.f)
		{
			tempo = uiFrameCache.bpmEstimate;
		}
	}
	const double quarters = len.beats + len.bars * barLen;
	return std::clamp (quarters * 60.0 / tempo, 0.05, 120.0);
}

float MugenVisualizer::uiMorphProgress () const
{
	if (!morphActive || morphDuration <= 0.0)
		return -1.f;
	const double x = (clockSeconds () - morphStart) / morphDuration;
	return x >= 1.0 ? -1.f : static_cast<float> (std::max (0.0, x));
}

MugenVisualizer::MorphView MugenVisualizer::uiMorphView (ParamId id) const
{
	MorphView v;
	v.to = uiParam (id);
	v.from = v.to;
	if (!morphActive || id >= kNumParams || !paramInLook (id) || morphDuration <= 0.0)
		return v;
	const double x = (clockSeconds () - morphStart) / morphDuration;
	if (x >= 1.0)
		return v;
	v.from = morphFrom[id];
	v.t = easeInOut (x);
	v.active = true;
	return v;
}

double MugenVisualizer::uiDisplayParam (ParamId id) const
{
	const MorphView v = uiMorphView (id);
	if (!v.active)
		return v.to;
	const ParamKind kind = paramSpec (id).kind;
	if (kind == ParamKind::List || kind == ParamKind::Toggle)
		return v.t < 0.5f ? v.from : v.to;
	if (kind == ParamKind::Degrees)
	{
		// matiz: pelo caminho mais curto à volta do círculo
		double d = v.to - v.from;
		if (d > 0.5)
			d -= 1.0;
		else if (d < -0.5)
			d += 1.0;
		double r = v.from + d * v.t;
		r -= std::floor (r);
		return r;
	}
	return v.from + (v.to - v.from) * v.t;
}

uint32_t MugenVisualizer::uiDisplayColor (int index) const
{
	const uint32_t to = customColor (index);
	const float p = uiMorphProgress ();
	if (p < 0.f || index < 0 || index >= kNumCustomColors)
		return to;
	const float t = easeInOut (p);
	const uint32_t from = morphFromColors[index];
	uint32_t out = 0;
	for (int sh = 0; sh <= 16; sh += 8)
	{
		const double a = (from >> sh) & 0xFFu;
		const double b = (to >> sh) & 0xFFu;
		out |= static_cast<uint32_t> (std::lround (a + (b - a) * t)) << sh;
	}
	return out;
}

Look MugenVisualizer::captureLook () const
{
	Look look;
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		const ParamId id = static_cast<ParamId> (i);
		if (!paramInLook (id))
			continue;
		look.values[i] = uiParam (id);
		look.has[i] = true;
	}
	for (int k = 0; k < kNumCustomColors; ++k)
		look.colors[k] = customColor (k);
	look.hasColors = true;
	return look;
}

void MugenVisualizer::setParamFromUI (ParamId id, double value)
{
	value = std::clamp (value, 0.0, 1.0);
	if (std::fabs (uiParam (id) - value) < 1.0e-9)
		return;
	beginEdit (id);
	setParamNormalized (id, value);
	performEdit (id, value);
	endEdit (id);
}

void MugenVisualizer::uiApplyLook (const Look& look, bool morph, const std::string& label)
{
	// 1) fotografar o que se vê AGORA (pode estar a meio de outra transição)
	const double seconds = morph ? transitionSeconds () : 0.0;
	if (seconds > 0.0)
	{
		for (int i = 0; i < static_cast<int> (kNumParams); ++i)
			morphFrom[i] = uiDisplayParam (static_cast<ParamId> (i));
		for (int k = 0; k < kNumCustomColors; ++k)
			morphFromColors[k] = uiDisplayColor (k);
	}

	// 2) mudar os parâmetros (a DAW vê os valores novos)
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		const ParamId id = static_cast<ParamId> (i);
		if (paramInLook (id))
			setParamFromUI (id, look.valueOrDefault (id));
	}
	if (look.hasColors)
	{
		for (int k = 0; k < kNumCustomColors; ++k)
			uiSetCustomColor (k, look.colors[k]);
	}

	// 3) arrancar a transição visual
	morphLabel = label;
	morphActive = seconds > 0.0;
	morphStart = clockSeconds ();
	morphDuration = seconds;
}

bool MugenVisualizer::memoryFilled (int slot) const
{
	if (slot < 0 || slot >= kNumMemories)
		return false;
	std::lock_guard<std::mutex> lock (memMutex);
	return memoryUsed[slot];
}

int MugenVisualizer::currentMemory () const
{
	return normToIndex (uiParam (kParamMemory), kNumMemoryItems);
}

void MugenVisualizer::uiStoreMemory (int slot, bool select)
{
	if (slot < 0 || slot >= kNumMemories)
		return;
	Look look = captureLook ();
	look.name = std::string ("Memória ") + kMemoryNames[slot + 1];
	{
		std::lock_guard<std::mutex> lock (memMutex);
		memories[slot] = look;
		memoryUsed[slot] = true;
	}
	if (select)
	{
		appliedMemory = slot + 1;
		setParamFromUI (kParamMemory, indexToNorm (slot + 1, kNumMemoryItems));
	}
	markDirty ();
}

void MugenVisualizer::uiClearMemory (int slot)
{
	if (slot < 0 || slot >= kNumMemories)
		return;
	{
		std::lock_guard<std::mutex> lock (memMutex);
		memories[slot] = Look ();
		memoryUsed[slot] = false;
	}
	if (currentMemory () == slot + 1)
	{
		appliedMemory = 0;
		setParamFromUI (kParamMemory, 0.0);
	}
	markDirty ();
}

void MugenVisualizer::uiRecallMemory (int slot)
{
	if (slot < 0 || slot >= kNumMemories)
		return;
	Look look;
	{
		std::lock_guard<std::mutex> lock (memMutex);
		if (!memoryUsed[slot])
			return;
		look = memories[slot];
	}
	uiApplyLook (look, true, std::string ("Memória ") + kMemoryNames[slot + 1]);
	appliedMemory = slot + 1;
	// registar na DAW (fica na automação se estiveres a gravar)
	setParamFromUI (kParamMemory, indexToNorm (slot + 1, kNumMemoryItems));
}

void MugenVisualizer::uiPollAutomation ()
{
	// gatilho Aleatório vindo da DAW (automação ou botão mapeado)
	const uint32_t rseq = randomTriggerSeq.load (std::memory_order_acquire);
	if (rseq != handledRandomSeq)
	{
		handledRandomSeq = rseq;
		uiRandomize (RandomMode::All);
	}

	// notas MIDI → cena
	const uint32_t sseq = pendingSceneSeq.load (std::memory_order_acquire);
	if (sseq != handledSceneSeq)
	{
		handledSceneSeq = sseq;
		const int cmd = pendingSceneCmd.load (std::memory_order_relaxed);
		const int current = normToIndex (uiParam (kParamScene), kNumScenes);
		if (cmd == 100)
			uiSetSceneMorph ((current + kNumScenes - 1) % kNumScenes);
		else if (cmd == 101)
			uiSetSceneMorph ((current + 1) % kNumScenes);
		else
			uiSetSceneMorph (cmd);
	}
	// notas MIDI → memória
	const uint32_t mseq = pendingMidiMemorySeq.load (std::memory_order_acquire);
	if (mseq != handledMidiMemorySeq)
	{
		handledMidiMemorySeq = mseq;
		const int slot = pendingMidiMemory.load (std::memory_order_relaxed);
		if (memoryFilled (slot))
			uiRecallMemory (slot);
	}

	const uint32_t seq = pendingSeq.load (std::memory_order_acquire);
	if (seq == handledSeq)
		return;
	handledSeq = seq;
	const int idx = pendingMemory.load (std::memory_order_relaxed);
	if (idx == appliedMemory)
		return;
	appliedMemory = idx;
	if (idx < 1 || idx > kNumMemories)
		return; // "Manual": não muda nada

	Look look;
	{
		std::lock_guard<std::mutex> lock (memMutex);
		if (!memoryUsed[idx - 1])
			return;
		look = memories[idx - 1];
	}
	uiApplyLook (look, true, std::string ("Memória ") + kMemoryNames[idx]);
}

//==============================================================================
//  NOTAS MIDI
//    Cenas:     Dó=Nagasaki  Dó#=Gaia  Ré=Draco  Ré#=Imagem  Mi=Astra
//               Lá#=cena anterior  Si=cena seguinte   (em qualquer oitava)
//    Memórias:  Dó..Sol (8 notas: Dó Dó# Ré Ré# Mi Fá Fá# Sol) = A..H
//    Em todos os modos (menos Off) cada nota dá um pulso com a sua velocity.
//==============================================================================
void MugenVisualizer::handleMidiEvents (IEventList* events)
{
	if (!events)
		return;
	const int mode = normToIndex (audioParams[kParamMidiMode].load (std::memory_order_relaxed), kNumMidiModes);
	if (mode == kMidiOff)
		return;

	const int32 count = events->getEventCount ();
	for (int32 i = 0; i < count; ++i)
	{
		Event e {};
		if (events->getEvent (i, e) != kResultOk || e.type != Event::kNoteOnEvent)
			continue;
		if (e.noteOn.velocity <= 0.f)
			continue; // velocity 0 = note off em alguns teclados
		const int pc = ((e.noteOn.pitch % 12) + 12) % 12;

		midiPulseVelocity.store (std::clamp (e.noteOn.velocity, 0.f, 1.f), std::memory_order_relaxed);
		midiPulseSeq.fetch_add (1, std::memory_order_release);

		if (mode == kMidiScenes)
		{
			int cmd = -1;
			// Dó, Dó#, Ré, Ré# = as 4 cenas (as outras notas até Lá não fazem nada)
			if (pc < kNumScenes)
				cmd = pc;
			else if (pc == 10)
				cmd = 100;
			else if (pc == 11)
				cmd = 101;
			if (cmd >= 0)
			{
				pendingSceneCmd.store (cmd, std::memory_order_relaxed);
				pendingSceneSeq.fetch_add (1, std::memory_order_release);
			}
		}
		else if (mode == kMidiMemories && pc < kNumMemories)
		{
			pendingMidiMemory.store (pc, std::memory_order_relaxed);
			pendingMidiMemorySeq.fetch_add (1, std::memory_order_release);
		}
	}
}

//==============================================================================
//  ALEATÓRIO
//==============================================================================
void MugenVisualizer::uiRandomize (RandomMode mode, int group)
{
	const Look current = captureLook ();
	RandomOptions options;
	options.locked = lockedParams;
	options.group = group;
	const Look next = randomizer.next (current, mode, hasImage (), options);
	undoLook = current;
	hasUndoLook = true;
	uiApplyLook (next, true, next.name);
}

int MugenVisualizer::uiResetLook (int group)
{
	const Look current = captureLook ();
	Look next = current;
	const int scene = normToIndex (current.valueOrDefault (kParamScene), kNumScenes);
	int changed = 0;
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		const ParamId id = static_cast<ParamId> (i);
		if (!paramInLook (id) || id == kParamScene || lockedParams[i])
			continue;
		if (group >= 0 && paramGroup (id) != group)
			continue;
		if (group == kGroupSceneOwn && paramSceneOwner (id) != scene)
			continue;
		const double def = sceneDefault (id, scene);   // 0.0.18: o ponto de partida da cena
		if (std::fabs (current.valueOrDefault (id) - def) > 1.0e-9)
			++changed;
		next.values[i] = def;
		next.has[i] = true;
	}
	if (changed == 0)
		return 0;
	undoLook = current;
	hasUndoLook = true;
	uiApplyLook (next, true, group < 0 ? std::string ("Repor") : std::string ("Repor ") + kGroupNames[group]);
	return changed;
}

void MugenVisualizer::uiRandomScene (bool withLook)
{
	const Look current = captureLook ();
	const int scene = normToIndex (current.valueOrDefault (kParamScene), kNumScenes);
	const int target = lockedParams[kParamScene] ? scene : randomizer.pickScene (scene, hasImage ());
	Look base = current;
	base.values[kParamScene] = indexToNorm (target, kNumScenes);
	base.has[kParamScene] = true;
	Look next = base;
	if (withLook)
	{
		RandomOptions options;
		options.locked = lockedParams;
		next = randomizer.next (base, RandomMode::AllButScene, hasImage (), options);
		next.values[kParamScene] = base.values[kParamScene];
	}
	undoLook = current;
	hasUndoLook = true;
	uiApplyLook (next, true, std::string ("Cena ") + kSceneNames[target]);
}

void MugenVisualizer::uiAutoSceneTick (bool running, double quarters, double barLength)
{
	const int bars = kAutoSceneBars[normToIndex (uiParam (kParamAutoScene), kNumAutoScene)];
	const int mode = normToIndex (uiParam (kParamAutoMode), kNumAutoModes);
	if (bars <= 0 || mode == kAutoSequence)
	{
		autoPrimed = false;
		return;
	}
	if (barLength <= 0.0)
		barLength = 4.0;
	long block;
	if (running)
		block = static_cast<long> (std::floor (std::max (0.0, quarters) / (barLength * bars)));
	else
		block = static_cast<long> (std::floor (clockSeconds () / (bars * barLength * 0.5)));   // 120 BPM
	// ao ligar, ao dar play ou ao parar: só começa a contar (nada de saltos)
	if (!autoPrimed || running != autoRunning)
	{
		autoPrimed = true;
		autoRunning = running;
		autoBlock = block;
		return;
	}
	if (block == autoBlock)
		return;
	autoBlock = block;
	uiRandomScene (mode == kAutoRandomLook);
}

void MugenVisualizer::uiSetLocked (ParamId id, bool locked)
{
	if (id >= kNumParams || lockedParams[id] == locked)
		return;
	lockedParams[id] = locked;
	markDirty ();
}

int MugenVisualizer::uiLockedCount () const
{
	int n = 0;
	for (bool b : lockedParams)
		n += b ? 1 : 0;
	return n;
}

void MugenVisualizer::uiClearLocks ()
{
	if (uiLockedCount () == 0)
		return;
	std::fill (std::begin (lockedParams), std::end (lockedParams), false);
	markDirty ();
}

void MugenVisualizer::uiUndoRandom ()
{
	if (!hasUndoLook)
		return;
	hasUndoLook = false;
	uiApplyLook (undoLook, true, "Look anterior");
}

bool MugenVisualizer::uiMidiPulse (uint32_t& lastSeq, float& velocity) const
{
	const uint32_t seq = midiPulseSeq.load (std::memory_order_acquire);
	if (seq == lastSeq)
		return false;
	lastSeq = seq;
	velocity = midiPulseVelocity.load (std::memory_order_relaxed);
	return true;
}

void MugenVisualizer::uiSetSceneMorph (int scene)
{
	scene = std::clamp (scene, 0, kNumScenes - 1);
	const double target = indexToNorm (scene, kNumScenes);
	if (std::fabs (uiParam (kParamScene) - target) < 1.0e-9)
		return;
	const double seconds = transitionSeconds ();
	if (seconds > 0.0)
	{
		for (int i = 0; i < static_cast<int> (kNumParams); ++i)
			morphFrom[i] = uiDisplayParam (static_cast<ParamId> (i));
		for (int k = 0; k < kNumCustomColors; ++k)
			morphFromColors[k] = uiDisplayColor (k);
	}
	setParamFromUI (kParamScene, target);
	morphLabel = std::string ("Cena ") + kSceneNames[scene];
	morphActive = seconds > 0.0;
	morphStart = clockSeconds ();
	morphDuration = seconds;
}

//==============================================================================
//  PINCEL
//==============================================================================
void MugenVisualizer::uiInkPoint (float x, float y, float pressure, bool start)
{
	InkPoint& pt = inkPoints[inkHead];
	pt.x = std::clamp (x, 0.f, 1.f);
	pt.y = std::clamp (y, 0.f, 1.f);
	pt.pressure = std::clamp (pressure, 0.05f, 1.f);
	pt.time = clockSeconds ();
	pt.start = start;
	inkHead = (inkHead + 1) % kMaxInkPoints;
	inkCount = std::min (inkCount + 1, static_cast<int> (kMaxInkPoints));
}

int MugenVisualizer::uiInkSnapshot (float* out4, int maxPoints) const
{
	if (!out4 || maxPoints <= 0)
		return 0;
	const double now = clockSeconds ();
	const int n = std::min (inkCount, maxPoints);
	// só interessa se houver algum ponto recente (o rasto fica no feedback)
	bool anyFresh = false;
	for (int i = 0; i < n; ++i)
	{
		const InkPoint& pt = inkPoints[(inkHead - n + i + kMaxInkPoints) % kMaxInkPoints];
		const double age = now - pt.time;
		out4[i * 4 + 0] = pt.x;
		out4[i * 4 + 1] = pt.y;
		out4[i * 4 + 2] = static_cast<float> (std::clamp (age, 0.0, 999.0));
		out4[i * 4 + 3] = pt.start ? -pt.pressure : pt.pressure;
		if (age < 0.4)
			anyFresh = true;
	}
	return anyFresh ? n : 0;
}

//------------------------------------------------------------------------------
tresult PLUGIN_API MugenVisualizer::setParamNormalized (ParamID tag, ParamValue value)
{
	// O host atualiza aqui o "lado do controlador". Como somos um só objeto,
	// mantemos também a cópia do áudio coerente (ex.: ao carregar presets).
	if (tag < kNumParams)
		audioParams[tag].store (std::clamp (value, 0.0, 1.0), std::memory_order_relaxed);
	return SingleComponentEffect::setParamNormalized (tag, value);
}

//------------------------------------------------------------------------------
IPlugView* PLUGIN_API MugenVisualizer::createView (FIDString name)
{
	if (name && FIDStringsEqual (name, ViewType::kEditor))
		return createVisualView (this);
	return nullptr;
}

//------------------------------------------------------------------------------
bool MugenVisualizer::fetchVisualFrame (VisualFrame& out)
{
	// Várias vistas (editor + Palco) podem pedir dados: a mais recente fica
	// guardada aqui e todas recebem a mesma cópia.
	std::lock_guard<std::mutex> lock (uiFetchMutex);
	uiLastFetch.store (nowSeconds (), std::memory_order_relaxed);   // "há visuais abertos"

	// frequência nova / plugin reativado → recomeçar a análise
	const double sr = tapSampleRate.load (std::memory_order_relaxed);
	const uint32_t resetSeq = tapResetSeq.load (std::memory_order_acquire);
	if (sr != analyzerRate || resetSeq != tapResetSeen)
	{
		if (sr != analyzerRate)
			analyzer.prepare (sr);
		analyzer.reset ();
		analyzerRate = sr;
		tapResetSeen = resetSeq;
		appliedSensitivity = -1.0;
		appliedSmoothing = -1.0;
		tapReadPos = tapWritePos.load (std::memory_order_acquire);
	}
	applyAnalyzerParams ();
	if (transportBuffer.fetch ())
		analyzer.setTransport (transportBuffer.readBuffer ());

	// analisar o som que chegou desde a última imagem (em pedaços contíguos)
	const uint32_t w = tapWritePos.load (std::memory_order_acquire);
	uint32_t avail = w - tapReadPos;
	if (avail > kTapMaxBacklog)
	{
		tapReadPos = w - kTapMaxBacklog;   // esteve parado: só interessa o fim
		avail = kTapMaxBacklog;
	}
	while (avail > 0)
	{
		const uint32_t k = tapReadPos & (kTapSize - 1);
		const uint32_t n = std::min (avail, kTapSize - k);
		analyzer.pushAudio (tapL + k, tapR + k, static_cast<int> (n));
		tapReadPos += n;
		avail -= n;
	}
	const bool fresh = analyzer.fetchLatest (uiFrameCache);
	out = uiFrameCache;
	return fresh;
}

//------------------------------------------------------------------------------
double MugenVisualizer::clockSeconds ()
{
	using namespace std::chrono;
	return duration<double> (steady_clock::now ().time_since_epoch ()).count ();
}

//------------------------------------------------------------------------------
void MugenVisualizer::readTransport (const ProcessContext* ctx, double blockTime)
{
	AudioAnalyzer::Transport t;
	t.wallTime = blockTime;
	if (ctx)
	{
		const uint32 st = ctx->state;
		const bool haveTempo = (st & ProcessContext::kTempoValid) != 0 && ctx->tempo > 1.0;
		const bool havePos = (st & ProcessContext::kProjectTimeMusicValid) != 0;
		if (haveTempo && havePos)
		{
			t.valid = true;
			t.playing = (st & ProcessContext::kPlaying) != 0;
			t.tempo = ctx->tempo;
			t.quarters = ctx->projectTimeMusic;

			double barLen = 4.0;
			if ((st & ProcessContext::kTimeSigValid) != 0 && ctx->timeSigNumerator > 0 &&
			    ctx->timeSigDenominator > 0)
				barLen = 4.0 * ctx->timeSigNumerator / static_cast<double> (ctx->timeSigDenominator);
			t.barLength = barLen;

			if ((st & ProcessContext::kBarPositionValid) != 0)
				t.barStart = ctx->barPositionMusic;
			else
				t.barStart = std::floor (t.quarters / barLen) * barLen;
		}
	}
	// para a interface (sem bloqueios)
	transportBuffer.writeBuffer () = t;
	transportBuffer.publish ();
}

double MugenVisualizer::uiParam (ParamId id) const
{
	if (id >= kNumParams)
		return 0.0;
	return const_cast<MugenVisualizer*> (this)->getParamNormalized (id);
}

void MugenVisualizer::uiBeginEdit (ParamId id)
{
	beginEdit (id);
}

void MugenVisualizer::uiPerformEdit (ParamId id, double normValue)
{
	normValue = std::clamp (normValue, 0.0, 1.0);
	setParamNormalized (id, normValue);
	performEdit (id, normValue);
}

void MugenVisualizer::uiEndEdit (ParamId id)
{
	endEdit (id);
}

double MugenVisualizer::secondsSinceLastProcess () const
{
	const double last = lastProcessTime.load (std::memory_order_relaxed);
	if (last <= 0.0)
		return 1.0e9;
	return nowSeconds () - last;
}

} // namespace Mugen
