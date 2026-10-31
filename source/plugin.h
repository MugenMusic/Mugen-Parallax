// =============================================================================
//  Mugen Visualizer — classe principal do plugin
//
//  Usa o modelo "SingleComponentEffect" do VST3: o processador de áudio e o
//  controlador (parâmetros + interface) são o MESMO objeto. Assim a interface
//  consegue ler a análise de áudio diretamente da memória, sem mensagens.
//
//  O som passa SEMPRE intacto (o plugin não altera o áudio): só o "ouve".
// =============================================================================
#pragma once

#include "params.h"
#include "dsp/audioanalyzer.h"
#include "shared/visualframe.h"

#include "public.sdk/source/vst/vstsinglecomponenteffect.h"

#include <atomic>
#include <cstdint>
#include <mutex>

namespace Mugen {

class MugenVisualizer : public Steinberg::Vst::SingleComponentEffect
{
public:
	MugenVisualizer ();
	~MugenVisualizer () override;

	static Steinberg::FUnknown* createInstance (void*)
	{
		return static_cast<Steinberg::Vst::IAudioProcessor*> (new MugenVisualizer);
	}

	// ---- IComponent / IAudioProcessor ------------------------------------------
	Steinberg::tresult PLUGIN_API initialize (Steinberg::FUnknown* context) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API terminate () SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API setActive (Steinberg::TBool state) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API setupProcessing (Steinberg::Vst::ProcessSetup& setup) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API canProcessSampleSize (Steinberg::int32 symbolicSampleSize) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API setBusArrangements (Steinberg::Vst::SpeakerArrangement* inputs,
	                                                  Steinberg::int32 numIns,
	                                                  Steinberg::Vst::SpeakerArrangement* outputs,
	                                                  Steinberg::int32 numOuts) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API process (Steinberg::Vst::ProcessData& data) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API setState (Steinberg::IBStream* state) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API getState (Steinberg::IBStream* state) SMTG_OVERRIDE;

	// ---- IEditController ------------------------------------------------------
	Steinberg::IPlugView* PLUGIN_API createView (Steinberg::FIDString name) SMTG_OVERRIDE;
	Steinberg::tresult PLUGIN_API setParamNormalized (Steinberg::Vst::ParamID tag,
	                                                  Steinberg::Vst::ParamValue value) SMTG_OVERRIDE;

	// ---- Para a interface (thread principal) ----------------------------------
	// Copia a análise mais recente para 'out'. Devolve true se havia dados novos.
	bool fetchVisualFrame (VisualFrame& out);

	// Valor normalizado (0..1) de um parâmetro, como a interface o vê.
	double uiParam (ParamId id) const;

	// Edição a partir da interface (envia ao host para automação/undo).
	void uiBeginEdit (ParamId id);
	void uiPerformEdit (ParamId id, double normValue);
	void uiEndEdit (ParamId id);

	// Saber se o host está a enviar áudio (para mostrar "sem sinal").
	double secondsSinceLastProcess () const;

	// Relógio comum ao áudio e à interface (segundos, monotónico).
	static double clockSeconds ();

	// Paleta Personalizada: 4 cores 0xRRGGBB guardadas no projeto.
	uint32_t customColor (int index) const;
	void uiSetCustomColor (int index, uint32_t rgb);

private:
	template <typename SampleType>
	void processAudio (SampleType** in, SampleType** out, Steinberg::int32 numInChannels,
	                   Steinberg::int32 numOutChannels, Steinberg::int32 numSamples, bool analyzeIt);

	void applyAudioParams ();
	void readTransport (const Steinberg::Vst::ProcessContext* ctx, double blockTime);

	AudioAnalyzer analyzer;

	// Valores dos parâmetros para a thread de áudio (escritos por process()
	// e por setState(); lidos por process()).
	std::atomic<double> audioParams[kNumParams];
	double appliedSensitivity = -1.0;
	double appliedSmoothing = -1.0;

	std::mutex uiFetchMutex;           // vários editores abertos → um de cada vez
	VisualFrame uiFrameCache;          // última análise entregue à interface
	std::atomic<double> lastProcessTime {0.0};
	std::atomic<uint32_t> customColors[kNumCustomColors];
};

} // namespace Mugen
