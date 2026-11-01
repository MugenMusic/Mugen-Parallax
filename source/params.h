// =============================================================================
//  Mugen Visualizer — definição de todos os parâmetros
//
//  Uma única tabela descreve cada parâmetro (nome, valor por defeito, tipo).
//  O processador, o estado guardado e a interface lêem todos daqui, por isso
//  acrescentar um parâmetro novo é só mexer neste ficheiro e em params.cpp.
// =============================================================================
#pragma once

#include "pluginterfaces/base/ftypes.h"
#include <cstddef>

namespace Mugen {

// A ORDEM e os NÚMEROS destes IDs não podem mudar depois de publicado:
// as automações gravadas no Ableton/Bitwig referem-se a estes números.
enum ParamId : Steinberg::uint32
{
	kParamBypass = 0,
	kParamScene,       // cena visual
	kParamPalette,     // paleta de cor
	kParamSymmetry,    // espelhos / caleidoscópio
	kParamSensitivity, // ganho da análise (não mexe no som)
	kParamSmoothing,   // quão suave/lenta é a reação
	kParamFeedback,    // rasto (persistência da imagem anterior)
	kParamZoom,        // zoom do feedback (túnel para dentro/fora)
	kParamRotation,    // rotação do feedback
	kParamWarp,        // distorção do espaço
	kParamGlitch,      // separação RGB / cortes no beat
	kParamBeatReact,   // força da reação aos beats
	kParamHue,         // rotação de cor
	kParamBrightness,  // brilho geral

	// --- novos na 0.0.2 (acrescentados no fim para não estragar automações) ---
	kParamTempoSync,   // sincronizar com o tempo/compasso da DAW
	kParamAutoScene,   // mudar de cena sozinho a cada N compassos
	kParamSafeMode,    // Modo seguro: limita flashes

	// --- novos na 0.0.3 ---
	kParamLens,        // lente fotográfica
	kParamLensAmount,  // intensidade da lente
	kParamGrain,       // grão de película (soma-se a qualquer lente)

	// --- novos na 0.0.4 ---
	kParamMemory,      // memória ativa (Manual, A..H) — automatizável
	kParamTransition,  // duração da transição entre looks (em tempos/compassos)

	// --- novos na 0.0.5 ---
	kParamMidiMode,    // o que as notas MIDI fazem (Off, Cenas, Memórias, Só pulsos)

	// --- novos na 0.0.6 ---
	kParamImageMode,   // tratamento da cena Imagem

	// --- novos na 0.0.7 ---
	kParamImageTint,   // quanto a paleta tinge a imagem (0 = cores originais)
	kParamRandomTrigger, // gatilho: ao passar de Off para On, gera um look aleatório

	// --- novos na 0.0.8 ---
	kParamLineStyle,   // estilo do traço da geometria sagrada
	kParamTilt,        // inclinação 3D da geometria sagrada

	// --- novos na 0.0.10 ---
	kParamPerformance, // Desempenho: Eco · Equilibrado · Máximo (era "Abertura" na 0.0.10–0.0.11)

	// --- novos na 0.0.11 ---
	kParamBloom,       // brilho difuso à volta das luzes fortes (todas as cenas)

	kNumParams
};

enum class ParamKind
{
	Toggle,   // on/off
	List,     // lista de opções
	Percent,  // 0..100 %
	Bipolar,  // -100..+100 %
	Decibel,  // dB num intervalo
	Degrees   // 0..360°
};

struct ParamSpec
{
	ParamId id;
	const char* name;        // nome completo (UTF-8)
	const char* shortName;   // nome curto para a interface
	ParamKind kind;
	double defaultNorm;      // valor por defeito, normalizado 0..1
	int numItems;            // só para listas
	const char* const* items;
	double minPlain;         // para Decibel
	double maxPlain;
	bool automatable;
};

// Opções das listas
// 0.0.9: saíram Grelha, Onda, Raiz, Tinta e Flor da Vida → 13 cenas
// 0.0.10: nova cena Réptil no fim → 14 cenas
// 0.0.11: Mercúrio, Giroscópio e Medusa no fim → 17 cenas
// 0.0.12: saíram a Réptil e a Medusa → 15 cenas
constexpr int kNumScenes = 15;
constexpr int kSceneImage = 9;     // índice da cena "Imagem"
constexpr int kSceneMercury = 13;
constexpr int kSceneGyro = 14;
constexpr int kFirst3DScene = 13;  // a partir daqui: cenas 3D de estúdio
// Cenas com um "objeto" 3D (ou a Imagem): o feedback fica curto para não escorrer
inline bool sceneIsObject (int s)
{
	return s == kSceneImage || s >= kFirst3DScene;
}

// Listas de cenas antigas, para converter projetos e presets
enum class SceneList
{
	V008,   // até à 0.0.8 (18 cenas)
	V009,   // 0.0.9 (13)
	V010,   // 0.0.10 (14: + Réptil)
	V011    // 0.0.11 (17: + Mercúrio, Giroscópio, Medusa)
};
int sceneListCount (SceneList list);
// Número de uma cena numa lista antiga → número na lista atual
int convertScene (int oldIndex, SceneList list);
// Que lista usava cada versão do estado do projeto
SceneList sceneListForState (int stateVersion);

// (compatibilidade) número de cenas guardadas por cada versão do estado
int legacySceneCount (int stateVersion);
// (compatibilidade) lista de 18 (≤0.0.8) → lista atual
int legacySceneToCurrent (int oldIndex);
constexpr int kNumPalettes = 5;
constexpr int kNumPalettesV002 = 4; // número de paletas até à 0.0.2 (para converter projetos antigos)
constexpr int kPaletteCustom = 4;   // índice da paleta "Personalizada"
constexpr int kNumCustomColors = 4; // cores do editor de paleta
constexpr int kNumLenses = 6;
constexpr int kNumMemories = 8;             // memórias A..H guardadas no projeto
constexpr int kNumMemoryItems = kNumMemories + 1; // + "Manual"
constexpr int kNumTransitions = 7;
constexpr int kNumMidiModes = 4;
constexpr int kNumImageModes = 8;
constexpr int kNumImageModesV007 = 5;
constexpr int kNumLineStyles = 5;
constexpr int kNumPerformance = 3;   // Eco · Equilibrado · Máximo
enum PerformanceMode { kPerfEco = 0, kPerfBalanced, kPerfMax };
enum MidiMode { kMidiOff = 0, kMidiScenes, kMidiMemories, kMidiPulses };
constexpr int kNumSymmetries = 8;
constexpr int kNumAutoScene = 4;

extern const char* const kSceneNames[kNumScenes];
extern const char* const kPaletteNames[kNumPalettes];
extern const char* const kSymmetryNames[kNumSymmetries];
extern const int kSymmetrySegments[kNumSymmetries];
extern const char* const kAutoSceneNames[kNumAutoScene];
extern const char* const kLensNames[kNumLenses];
extern const char* const kMemoryNames[kNumMemoryItems];
extern const char* const kTransitionNames[kNumTransitions];
extern const char* const kMidiModeNames[kNumMidiModes];
extern const char* const kImageModeNames[kNumImageModes];
extern const char* const kLineStyleNames[kNumLineStyles];
extern const char* const kPerformanceNames[kNumPerformance];

// Duração de cada opção de Transição: tempos (semínimas) e compassos.
// Duração total = beats + bars * comprimento do compasso.
struct TransitionLength
{
	double beats;
	double bars;
};
extern const TransitionLength kTransitionLengths[kNumTransitions];

// Faz parte do "look" (o que as memórias e presets guardam)?
// Ficam de fora: Bypass, Sensibilidade (calibração), Sinc. DAW, Auto cena,
// Modo seguro, Memória e Transição.
bool paramInLook (ParamId id);

// Nome curto em ASCII usado nos ficheiros de preset (nunca muda).
const char* paramKey (ParamId id);
extern const unsigned int kDefaultCustomColors[kNumCustomColors]; // 0xRRGGBB
extern const int kAutoSceneBars[kNumAutoScene]; // 0 = desligado

const ParamSpec& paramSpec (ParamId id);

// Número de passos para o VST3 (0 = contínuo)
int paramStepCount (const ParamSpec& spec);

// Converte valor normalizado → índice da lista (0..numItems-1)
int normToIndex (double norm, int numItems);
double indexToNorm (int index, int numItems);

// Converte valor normalizado → valor "real" (dB, %, graus...)
double normToPlain (const ParamSpec& spec, double norm);
double plainToNorm (const ParamSpec& spec, double plain);

// Texto para mostrar (UTF-8). Escreve em 'out' (tamanho 'size').
void formatParam (const ParamSpec& spec, double norm, char* out, size_t size);

// Interpreta texto escrito pelo utilizador. Devolve false se não percebeu.
bool parseParam (const ParamSpec& spec, const char* text, double& normOut);

} // namespace Mugen
