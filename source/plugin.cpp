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
// Projetos antigos são convertidos ao abrir.
constexpr int32 kStateVersion = 3;
constexpr int32 kColorsMagic = 0x4D474331; // 'MGC1'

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
	analyzer.prepare (setup.sampleRate);
	appliedSensitivity = -1.0;
	appliedSmoothing = -1.0;
	return SingleComponentEffect::setupProcessing (setup);
}

tresult PLUGIN_API MugenVisualizer::setActive (TBool state)
{
	if (state)
	{
		analyzer.reset ();
		appliedSensitivity = -1.0;
		appliedSmoothing = -1.0;
	}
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
void MugenVisualizer::applyAudioParams ()
{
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
			}
		}
	}
	applyAudioParams ();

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

	if (data.symbolicSampleSize == kSample32)
		processAudio<Sample32> (inBus.channelBuffers32, outBus.channelBuffers32, inCh, outCh,
		                        data.numSamples, !bypass);
	else
		processAudio<Sample64> (inBus.channelBuffers64, outBus.channelBuffers64, inCh, outCh,
		                        data.numSamples, !bypass);

	// O som não é alterado: as flags de silêncio passam iguais
	outBus.silenceFlags = inBus.silenceFlags;
	return kResultOk;
}

//------------------------------------------------------------------------------
template <typename SampleType>
void MugenVisualizer::processAudio (SampleType** in, SampleType** out, int32 numInChannels,
                                    int32 numOutChannels, int32 numSamples, bool analyzeIt)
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

	// b) analisar (em bypass, a análise recebe silêncio e os visuais apagam-se devagar)
	const bool haveInput = analyzeIt && in && numInChannels > 0 && in[0];
	if (!haveInput)
	{
		analyzer.pushAudio (nullptr, nullptr, numSamples);
		return;
	}

	const SampleType* left = in[0];
	const SampleType* right = (numInChannels > 1 && in[1]) ? in[1] : nullptr;

	if constexpr (sizeof (SampleType) == sizeof (float))
	{
		analyzer.pushAudio (reinterpret_cast<const float*> (left),
		                    reinterpret_cast<const float*> (right), numSamples);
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
			analyzer.pushAudio (l32, r32, n);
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
			if (version < 2 && id == kParamScene)
				value = indexToNorm (normToIndex (value, kNumScenesV001), kNumScenes);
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
	return kResultOk;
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
	if (componentHandler2)
		componentHandler2->setDirty (true);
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
	analyzer.setTransport (t);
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
