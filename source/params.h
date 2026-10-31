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
constexpr int kNumScenes = 7;
constexpr int kNumScenesV001 = 5; // número de cenas na 0.0.1 (para converter projetos antigos)
constexpr int kNumPalettes = 5;
constexpr int kNumPalettesV002 = 4; // número de paletas até à 0.0.2 (para converter projetos antigos)
constexpr int kPaletteCustom = 4;   // índice da paleta "Personalizada"
constexpr int kNumCustomColors = 4; // cores do editor de paleta
constexpr int kNumLenses = 6;
constexpr int kNumSymmetries = 8;
constexpr int kNumAutoScene = 4;

extern const char* const kSceneNames[kNumScenes];
extern const char* const kPaletteNames[kNumPalettes];
extern const char* const kSymmetryNames[kNumSymmetries];
extern const int kSymmetrySegments[kNumSymmetries];
extern const char* const kAutoSceneNames[kNumAutoScene];
extern const char* const kLensNames[kNumLenses];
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
