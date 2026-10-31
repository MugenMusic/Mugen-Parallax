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
#include "presets.h"
#include "dsp/audioanalyzer.h"
#include "shared/visualframe.h"

#include "public.sdk/source/vst/vstsinglecomponenteffect.h"

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>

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

	// ---- Looks: memórias A–H, presets e transição (thread principal) --------
	struct MorphView
	{
		double from = 0.0;  // valor no início da transição
		double to = 0.0;    // valor de destino (o parâmetro atual)
		float t = 1.f;      // progresso já suavizado (0..1)
		bool active = false;
	};

	// O que os visuais devem mostrar AGORA (a meio de uma transição, mistura).
	MorphView uiMorphView (ParamId id) const;
	double uiDisplayParam (ParamId id) const;
	uint32_t uiDisplayColor (int index) const;
	float uiMorphProgress () const;          // <0 = sem transição
	const std::string& uiMorphLabel () const { return morphLabel; }

	Look captureLook () const;
	// Aplica um look (muda os parâmetros e avisa a DAW). Com transição se morph.
	void uiApplyLook (const Look& look, bool morph, const std::string& label);

	bool memoryFilled (int slot) const;
	int currentMemory () const;              // 0 = Manual, 1..8 = A..H
	void uiStoreMemory (int slot, bool select);
	void uiClearMemory (int slot);
	void uiRecallMemory (int slot);

	// Chamar regularmente na thread principal: aplica mudanças da Memória
	// vindas da automação da DAW.
	void uiPollAutomation ();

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

	mutable std::mutex uiFetchMutex;           // vários editores abertos → um de cada vez
	VisualFrame uiFrameCache;          // última análise entregue à interface
	std::atomic<double> lastProcessTime {0.0};
	std::atomic<uint32_t> customColors[kNumCustomColors];

	// Memórias (protegidas por memMutex: a DAW pode guardar o projeto noutra thread)
	mutable std::mutex memMutex;
	Look memories[kNumMemories];
	bool memoryUsed[kNumMemories] {};

	// Automação da Memória: process() avisa, a thread principal aplica
	std::atomic<int> pendingMemory {0};
	std::atomic<uint32_t> pendingSeq {0};
	std::atomic<int> processMemory {0};
	uint32_t handledSeq = 0;
	int appliedMemory = 0;

	// Transição em curso (só thread principal)
	bool morphActive = false;
	double morphStart = 0.0;
	double morphDuration = 0.0;
	double morphFrom[kNumParams] {};
	uint32_t morphFromColors[kNumCustomColors] {};
	std::string morphLabel;

	double transitionSeconds () const;
	void setParamFromUI (ParamId id, double value);
	void markDirty ();
};

} // namespace Mugen
