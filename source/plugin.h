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
#include "randomizer.h"
#include "dsp/audioanalyzer.h"
#include "shared/triplebuffer.h"
#include "shared/visualframe.h"

#include "public.sdk/source/vst/vstsinglecomponenteffect.h"

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <vector>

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
	// vindas da automação da DAW e as notas MIDI (cenas/memórias).
	void uiPollAutomation ();

	// Muda de cena com a transição escolhida (usado pelas notas MIDI)
	void uiSetSceneMorph (int scene);

	// ---- Notas MIDI → pulsos (velocity 0..1) ---------------------------------
	// Devolve true se houve uma nota nova desde 'lastSeq' (e atualiza-o).
	bool uiMidiPulse (uint32_t& lastSeq, float& velocity) const;

	// ---- Pincel: desenho com rato / trackpad / caneta (thread principal) -----
	// x, y em 0..1 (0,0 = canto superior esquerdo); start = início de traço
	void uiInkPoint (float x, float y, float pressure, bool start);
	// Copia os pontos (do mais antigo ao mais recente) como 4 floats cada:
	// x, y, idade em segundos, pressão (negativa = início de traço).
	int uiInkSnapshot (float* out4, int maxPoints) const;
	static constexpr int kMaxInkPoints = 64;

	// ---- Imagem (arrastar / colar) ------------------------------------------
	// Guardada no projeto como JPEG (já reduzida a no máximo 3840 px).
	static constexpr size_t kMaxImageBytes = 24u * 1024u * 1024u;
	void uiSetImage (std::vector<uint8_t> jpeg, int width, int height);
	void uiClearImage ();
	bool hasImage () const;
	uint32_t imageVersion () const { return imageSeq.load (std::memory_order_acquire); }
	// Copia a imagem se mudou desde 'version' (e atualiza-o). out vazio = sem imagem.
	bool uiImageIfChanged (uint32_t& version, std::vector<uint8_t>& out, int& w, int& h) const;
	void imageSize (int& w, int& h) const;

	// ---- Aleatório (botão 🎲 e gatilho automatizável) ------------------------
	// 'group' só conta com RandomMode::Group (o separador do painel)
	void uiRandomize (RandomMode mode, int group = -1);
	bool canUndoRandom () const { return hasUndoLook; }
	void uiUndoRandom ();
	uint32_t randomCount () const { return randomizer.count (); }

	// ---- 0.0.16: Repor e cadeados ---------------------------------------------
	// Repor os valores originais: group = -1 → todos os controlos do look
	// (menos a cena); senão só esse separador. Os controlos com cadeado ficam.
	// Pode-se desfazer como o aleatório. Devolve quantos controlos mudaram.
	int uiResetLook (int group);
	// 0.0.18: muda para uma cena ao calhas (diferente da atual). withLook = true
	// também sorteia todos os efeitos para essa cena (respeita os cadeados; com
	// cadeado na Cena, só os efeitos mudam).
	void uiRandomScene (bool withLook);
	// 0.0.18: Cena automática aleatória — a vista principal chama isto a cada
	// imagem; muda de cena a cada N compassos (com a DAW parada conta o tempo a 120 BPM)
	void uiAutoSceneTick (bool running, double quarters, double barLength);
	// Cadeado: o aleatório (botão, separador, gatilho da DAW) e o Repor não mexem
	// nesse controlo. Fica guardado no projeto.
	bool uiIsLocked (ParamId id) const { return id < kNumParams && lockedParams[id]; }
	void uiSetLocked (ParamId id, bool locked);
	int uiLockedCount () const;
	void uiClearLocks ();

	// ---- Estado da janela do editor (só a UI usa; dura enquanto o plugin existir)
	bool uiPanelVisible = false;  // painel de controlos à vista?
	bool uiPanelDocked = false;   // a janela cresceu para o painel caber por baixo?
	int uiPanelTab = 0;           // 0.0.16: separador do painel aberto (ver ParamGroup)
	int uiViewWidth = 720;        // último tamanho da janela do editor
	int uiViewHeight = 720;

private:
	template <typename SampleType>
	void processAudio (SampleType** in, SampleType** out, Steinberg::int32 numInChannels,
	                   Steinberg::int32 numOutChannels, Steinberg::int32 numSamples, bool feedVisuals, bool bypass);

	void applyAnalyzerParams ();   // (thread da interface)
	void readTransport (const Steinberg::Vst::ProcessContext* ctx, double blockTime);
	void tapWrite (const float* left, const float* right, int numSamples) noexcept;

	// ---- Ponte áudio → visuais (0.0.12) ---------------------------------------
	// A thread de áudio do host só passa o som e, ENQUANTO houver visuais abertos,
	// copia as amostras para este anel (sem bloqueios, sem alocar). Toda a análise
	// (FFT, bandas, beats, BPM) corre do lado da interface, uma vez por imagem.
	// Com o editor fechado o custo no áudio é praticamente zero.
	static constexpr uint32_t kTapSize = 32768;      // potência de 2 (~0,7 s a 48 kHz)
	static constexpr uint32_t kTapMaxBacklog = 8192;  // a interface nunca analisa mais do que isto de uma vez
	float tapL[kTapSize] {};
	float tapR[kTapSize] {};
	std::atomic<uint32_t> tapWritePos {0};
	uint32_t tapReadPos = 0;                         // só a interface
	std::atomic<double> uiLastFetch {-1.0e9};        // última vez que um visual pediu dados
	std::atomic<double> tapSampleRate {44100.0};
	std::atomic<uint32_t> tapResetSeq {0};
	uint32_t tapResetSeen = 0;                       // só a interface
	double analyzerRate = 0.0;                       // só a interface
	TripleBuffer<AudioAnalyzer::Transport> transportBuffer;

	AudioAnalyzer analyzer;                          // só a interface (sob uiFetchMutex)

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

	// Notas MIDI: process() avisa, a thread principal aplica
	std::atomic<int> pendingSceneCmd {0};      // 0..9 cena, 100 anterior, 101 seguinte
	std::atomic<uint32_t> pendingSceneSeq {0};
	uint32_t handledSceneSeq = 0;
	std::atomic<int> pendingMidiMemory {0};
	std::atomic<uint32_t> pendingMidiMemorySeq {0};
	uint32_t handledMidiMemorySeq = 0;
	std::atomic<uint32_t> midiPulseSeq {0};
	std::atomic<float> midiPulseVelocity {0.f};

	// Pincel (só thread principal)
	struct InkPoint
	{
		float x = 0.f, y = 0.f, pressure = 0.f;
		double time = -1.0e9;
		bool start = true;
	};
	InkPoint inkPoints[kMaxInkPoints];
	int inkHead = 0;   // próxima posição a escrever
	int inkCount = 0;

	// Imagem (protegida por imageMutex: a DAW pode guardar o projeto noutra thread)
	mutable std::mutex imageMutex;
	std::vector<uint8_t> imageJpeg;
	int imageWidth = 0;
	int imageHeight = 0;
	std::atomic<uint32_t> imageSeq {1};

	// Aleatório (só thread principal, exceto os atómicos do gatilho)
	Randomizer randomizer;
	bool lockedParams[kNumParams] = {};   // 0.0.16: cadeados (só a thread da interface)
	long autoBlock = -1;                  // 0.0.18: último bloco de N compassos visto
	bool autoRunning = false;
	bool autoPrimed = false;
	Look undoLook;
	bool hasUndoLook = false;
	std::atomic<uint32_t> randomTriggerSeq {0};
	uint32_t handledRandomSeq = 0;
	bool randomTriggerHigh = false; // thread de áudio: deteta a subida Off→On

	double transitionSeconds () const;
	void handleMidiEvents (Steinberg::Vst::IEventList* events);
	void setParamFromUI (ParamId id, double value);
	void markDirty ();
};

} // namespace Mugen
