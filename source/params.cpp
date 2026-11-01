// =============================================================================
//  Mugen Visualizer — tabela de parâmetros
// =============================================================================
#include "params.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>

namespace Mugen {

const char* const kSceneNames[kNumScenes] = {
	"Nagasaki", "Gaia", "Draco", "Imagem", "Astra"
};

const char* const kPerformanceNames[kNumPerformance] = { "Eco", "Equilibrado", "Máximo" };
const char* const kMirrorNames[kNumMirrors] = { "Nenhum", "Horizontal", "Vertical", "Quádruplo" };
const char* const kDracoFormNames[kNumDracoForms] = { "Auto", "Serpente", "Espiral", "Trança", "Anel" };
const char* const kAutoModeNames[kNumAutoModes] = { "Sequência", "Cena aleatória", "Cena + look" };

//------------------------------------------------------------------------------
// 0.0.18: ponto de partida de cada cena (escolhido a ver as cenas com vários
// valores): a Gaia fica com o planeta inteiro no ecrã e sem ondular; a Astra
// com a lente mais aberta; o Draco com rasto de néon; a Imagem a derreter um
// pouco.            Nagasaki  Gaia   Draco  Imagem  Astra
static const double kSceneZoom[kNumScenes]  = { 0.62, 0.50, 0.62, 0.62, 0.45 };
static const double kSceneWarp[kNumScenes]  = { 0.15, 0.06, 0.20, 0.30, 0.12 };
static const double kSceneTrail[kNumScenes] = { 0.15, 0.10, 0.30, 0.10, 0.35 };
static const double kSceneBloom[kNumScenes] = { 0.60, 0.55, 0.70, 0.40, 0.75 };
static const double kSceneGlitch[kNumScenes] = { 0.00, 0.00, 0.05, 0.00, 0.00 };

double sceneDefault (ParamId id, int scene)
{
	if (scene >= 0 && scene < kNumScenes)
	{
		switch (id)
		{
			case kParamZoom: return kSceneZoom[scene];
			case kParamWarp: return kSceneWarp[scene];
			case kParamFeedback: return kSceneTrail[scene];
			case kParamBloom: return kSceneBloom[scene];
			case kParamGlitch: return kSceneGlitch[scene];
			default: break;
		}
	}
	return paramSpec (id).defaultNorm;
}

// 0.0.13 → 0.0.14: Relevo 3D, Janela, Blocos→Relevo, Tecido→Mármore, Túnel, Esfera
int convertImageModeV013 (int oldIndex)
{
	static const int kMap[kNumImageModesV013] = { 5, 6, 5, 0, 7, 8 };
	return kMap[std::clamp (oldIndex, 0, kNumImageModesV013 - 1)];
}

bool paramIsImageOnly (ParamId id)
{
	switch (id)
	{
		case kParamImageMode:
		case kParamImageTint:
		case kParamImgSpeed:
		case kParamImgScale:
		case kParamImgDetail:
		case kParamImgFlow:
		case kParamImgContrast:
		case kParamImgMix:
		case kParamImgMirror:
			return true;
		default:
			return false;
	}
}

//------------------------------------------------------------------------------
// 0.0.16: grupos e ajudas do painel
const char* const kGroupNames[kNumGroups] = {
	"Cena", "Extra", "Cor e luz", "Câmara", "Som", "Efeitos", "Sistema"
};

int paramGroup (ParamId id)
{
	if (paramSceneOwner (id) >= 0)
		return kGroupSceneOwn;
	switch (id)
	{
		case kParamScene:
		case kParamTransition:
		case kParamAutoScene:
		case kParamAutoMode:
		case kParamRandomTrigger:
		case kParamMemory:
			return kGroupScene;
		case kParamPalette:
		case kParamHue:
		case kParamBrightness:
		case kParamBloom:
			return kGroupColor;
		case kParamZoom:
		case kParamRotation:
		case kParamTilt:
		case kParamWarp:
		case kParamFeedback:
			return kGroupCamera;
		case kParamSensitivity:
		case kParamSmoothing:
		case kParamBeatReact:
		case kParamTempoSync:
		case kParamMidiMode:
			return kGroupSound;
		case kParamSymmetry:
		case kParamGlitch:
		case kParamLens:
		case kParamLensAmount:
		case kParamGrain:
			return kGroupEffects;
		default:
			return kGroupSystem;
	}
}

const char* paramHelp (ParamId id)
{
	switch (id)
	{
		case kParamScene: return "O mundo visual (também com Tab ou ← →)";
		case kParamTransition: return "Quanto demora a passar de um look para outro";
		case kParamAutoScene: return "De quantos em quantos compassos muda sozinho";
		case kParamAutoMode: return "Por ordem · cena ao calhas · cena e todos os efeitos";
		case kParamRandomTrigger: return "Na automação: Off → On cria um look novo";
		case kParamPalette: return "As cores das luzes e dos acentos";
		case kParamHue: return "Roda todas as cores à volta do círculo";
		case kParamBrightness: return "Exposição geral da imagem";
		case kParamBloom: return "Brilho difuso à volta das luzes fortes";
		case kParamZoom: return "Aproxima ou afasta a câmara";
		case kParamRotation: return "Roda a câmara (na Astra: a nave rola)";
		case kParamTilt: return "Sobe ou desce o olhar da câmara";
		case kParamWarp: return "O espaço ondula como ar quente; graves aumentam";
		case kParamFeedback: return "Eco do movimento: 0 = nítido · 100% = rastos longos";
		case kParamSensitivity: return "Ganho da análise (o som não é alterado)";
		case kParamSmoothing: return "Reação nervosa (0) ↔ lenta e fluida (100%)";
		case kParamBeatReact: return "Força dos pulsos do kick e dos drops";
		case kParamTempoSync: return "Pulsos presos à grelha do tempo da DAW";
		case kParamMidiMode: return "O que fazem as notas MIDI que chegam ao plugin";
		case kParamSymmetry: return "Caleidoscópio: espelha a imagem N vezes";
		case kParamGlitch: return "Cortes e separação RGB nos beats";
		case kParamLens: return "Lente fotográfica por cima de tudo";
		case kParamLensAmount: return "Força da lente escolhida";
		case kParamGrain: return "Grão de película";
		case kParamSafeMode: return "Menos flashes (fotossensibilidade)";
		case kParamPerformance: return "Eco poupa a GPU · Máximo = mais nitidez";
		case kParamImageMode: return "5 efeitos líquidos e 4 em 3D";
		case kParamImageTint: return "Pinta a imagem com a Paleta";
		case kParamImgSpeed: return "Rapidez do fluxo (os graves aceleram)";
		case kParamImgScale: return "Tamanho das formas: manchas ↔ remoinhos";
		case kParamImgDetail: return "Liso ↔ muito detalhado";
		case kParamImgFlow: return "Quanto a imagem derrete (0 = parada)";
		case kParamImgContrast: return "Contraste e cor (50% = original)";
		case kParamImgMix: return "0 = imagem original · 100% = só efeito";
		case kParamImgMirror: return "Espelha a imagem (Quádruplo = Rorschach)";
		case kParamDracoForm: return "Auto muda nos drops; ou fixa uma forma";
		case kParamAstraDensity: return "Quantas estrelas";
		case kParamAstraChroma: return "Separação RGB dos riscos de luz";
		case kParamAstraSpeed: return "Velocidade de cruzeiro (graves e drops aceleram)";
		default: return "";
	}
}

const char* sceneInfo (int scene)
{
	switch (scene)
	{
		case kSceneNagasaki: return "Lago ao anoitecer · kick: ondas · perc.: lanternas · hats: pétalas · melodia: torii";
		case kSceneGaia: return "A Terra · kick e perc.: relâmpagos · hats: auroras · melodia: luzes de vida";
		case kSceneDraco: return "Dragão · kick: pulso · perc.: vértebras · hats: anéis · melodia: cordão";
		case kSceneImage: return "A tua imagem · perc.: contraste · hats: faíscas · melodia: fluxo · efeitos: cor";
		case kSceneAstra: return "Estrelas · kick: acelera · perc.: explosões · hats: cintilar · drop: hiperespaço";
		default: return "";
	}
}

const char* groupInfo (int group, int scene)
{
	switch (group)
	{
		case kGroupScene: return sceneInfo (scene);
		case kGroupSceneOwn:
			if (scene == kSceneDraco) return "Controlos só do Draco";
			if (scene == kSceneAstra) return "Controlos só da Astra";
			if (scene == kSceneImage) return "Controlos só da Imagem";
			return "Esta cena não tem controlos próprios";
		case kGroupColor: return "Cor e luz  ·  as 4 cores da paleta Personalizada estão em cima, em “Cores”";
		case kGroupCamera: return "Como olhas para a cena  ·  duplo-clique num controlo repõe o valor original";
		case kGroupSound: return "Como os visuais ouvem a música  ·  o som que passa no plugin nunca é alterado";
		case kGroupEffects: return "Pós-produção por cima de qualquer cena";
		case kGroupSystem: return "Segurança e desempenho  ·  ficam no projeto, não nos looks";
		default: return "";
	}
}

int paramSceneOwner (ParamId id)
{
	if (paramIsImageOnly (id))
		return kSceneImage;
	switch (id)
	{
		case kParamDracoForm:
			return kSceneDraco;
		case kParamAstraDensity:
		case kParamAstraChroma:
		case kParamAstraSpeed:
			return kSceneAstra;
		default:
			return -1;
	}
}

//------------------------------------------------------------------------------
// Lista antiga (0.0.8):  0 Túnel 1 Nébula 2 Grelha 3 Órbita 4 Onda 5 Maré
// 6 Vitral 7 Raiz 8 Pólen 9 Tinta 10 Flor da Vida 11 Sólidos 12 Yantra
// 13 Áurea 14 Imagem 15 Metatron 16 Toro 17 Templo
int legacySceneCount (int stateVersion)
{
	if (stateVersion < 2) return 5;
	if (stateVersion < 5) return 7;
	if (stateVersion < 6) return 10;
	if (stateVersion < 7) return 15;
	if (stateVersion < 8) return 17;
	// até à 0.0.8 a lista foi crescendo: cada versão guardava menos cenas
	if (stateVersion < 2) return 5;
	if (stateVersion < 5) return 7;
	if (stateVersion < 6) return 10;
	if (stateVersion < 7) return 15;
	if (stateVersion < 8) return 17;
	return sceneListCount (sceneListForState (stateVersion));
}

SceneList sceneListForState (int stateVersion)
{
	if (stateVersion < 9) return SceneList::V008;
	if (stateVersion < 10) return SceneList::V009;
	if (stateVersion < 11) return SceneList::V010;
	if (stateVersion < 12) return SceneList::V011;
	if (stateVersion < 13) return SceneList::V012;
	return SceneList::V013;
}

int sceneListCount (SceneList list)
{
	switch (list)
	{
		case SceneList::V008: return 18;
		case SceneList::V009: return 13;
		case SceneList::V010: return 14;
		case SceneList::V011: return 17;
		case SceneList::V012: return 15;
		case SceneList::V013: return 4;
	}
	return kNumScenes;
}

// Cada lista antiga → lista da 0.0.12 → uma das cenas novas, pelo "espírito":
//   água, vidro e geometria sagrada → Nagasaki · natureza e nuvens → Gaia ·
//   túneis, metal e máquinas → Draco · Imagem → Imagem
static int sceneToV012 (int oldIndex, SceneList list)
{
	switch (list)
	{
		case SceneList::V008: return legacySceneToCurrent (oldIndex);   // (a 0.0.12 manteve 0..12)
		case SceneList::V009: return oldIndex;
		case SceneList::V010: return oldIndex == 13 ? 12 : oldIndex;
		case SceneList::V011:
		{
			static const int kMap[17] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 12, 13, 14, 1 };
			return kMap[oldIndex];
		}
		case SceneList::V012: return oldIndex;
		case SceneList::V013: return oldIndex;   // (não passa por aqui: ver convertScene)
	}
	return 0;
}

int convertScene (int oldIndex, SceneList list)
{
	const int n = sceneListCount (list);
	oldIndex = std::clamp (oldIndex, 0, n - 1);
	// 0.0.13–0.0.14: as 4 cenas mantêm o número (a Astra entrou no fim)
	if (list == SceneList::V013)
		return oldIndex;
	// 0.0.12: 0 Túnel 1 Nébula 2 Órbita 3 Maré 4 Vitral 5 Pólen 6 Sólidos 7 Yantra
	//         8 Áurea 9 Imagem 10 Metatron 11 Toro 12 Templo 13 Mercúrio 14 Giroscópio
	static const int kToNew[15] = {
		kSceneDraco, kSceneGaia, kSceneDraco, kSceneNagasaki, kSceneNagasaki, kSceneGaia, kSceneDraco,
		kSceneNagasaki, kSceneGaia, kSceneImage, kSceneDraco, kSceneDraco, kSceneDraco, kSceneDraco, kSceneDraco
	};
	return kToNew[std::clamp (sceneToV012 (oldIndex, list), 0, 14)];
}

int legacySceneToCurrent (int oldIndex)
{
	static const int kMap[18] = {
		0,  // Túnel
		1,  // Nébula
		4,  // Grelha        → Vitral (também é feita de células)
		2,  // Órbita
		3,  // Onda          → Maré (também é uma onda)
		3,  // Maré
		4,  // Vitral
		5,  // Raiz          → Pólen (orgânica)
		5,  // Pólen
		1,  // Tinta         → Nébula (manchas fluidas)
		10, // Flor da Vida  → Metatron (geometria sagrada de círculos)
		6,  // Sólidos
		7,  // Yantra
		8,  // Áurea
		9,  // Imagem
		10, // Metatron
		11, // Toro
		12  // Templo
	};
	if (oldIndex < 0)
		return 0;
	if (oldIndex > 17)
		return kNumScenes - 1;
	return kMap[oldIndex];
}

const char* const kPaletteNames[kNumPalettes] = {
	"Espectro", "Mono", "Neon", "Térmico", "Personalizada"
};

const char* const kLensNames[kNumLenses] = {
	"Nenhuma", "Película", "Fuga de luz", "Bokeh", "Dupla exposição", "Reflexo"
};

const char* const kMemoryNames[kNumMemoryItems] = {
	"Manual", "A", "B", "C", "D", "E", "F", "G", "H"
};

const char* const kTransitionNames[kNumTransitions] = {
	"Corte", "1 tempo", "2 tempos", "1 compasso", "2 compassos", "4 compassos", "8 compassos"
};

const char* const kMidiModeNames[kNumMidiModes] = {
	"Off", "Cenas", "Memórias", "Só pulsos"
};

const char* const kImageModeNames[kNumImageModes] = {
	"Mármore", "Arrasto", "Derreter", "Redemoinho", "Cromado",
	"Relevo 3D", "Janela", "Túnel", "Esfera"
};

const char* const kLineStyleNames[kNumLineStyles] = {
	"Clássico", "Néon", "Giz", "Ouro", "Tinta"
};

const TransitionLength kTransitionLengths[kNumTransitions] = {
	{ 0.0, 0.0 }, { 1.0, 0.0 }, { 2.0, 0.0 }, { 0.0, 1.0 }, { 0.0, 2.0 }, { 0.0, 4.0 }, { 0.0, 8.0 }
};

// Cores por defeito da paleta Personalizada: violeta, magenta, laranja, creme
const unsigned int kDefaultCustomColors[kNumCustomColors] = {
	0x2B0B5E, 0xE0218A, 0xFF8C42, 0xFFF1C1
};

const char* const kSymmetryNames[kNumSymmetries] = {
	"Off", "2", "3", "4", "5", "6", "8", "12"
};

const int kSymmetrySegments[kNumSymmetries] = { 1, 2, 3, 4, 5, 6, 8, 12 };

const char* const kAutoSceneNames[kNumAutoScene] = {
	"Off", "4 compassos", "8 compassos", "16 compassos"
};

const int kAutoSceneBars[kNumAutoScene] = { 0, 4, 8, 16 };

// valor normalizado de uma opção de lista (usado na tabela abaixo)
static constexpr double indexToNormStatic (int index, int numItems)
{
	return numItems > 1 ? static_cast<double> (index) / static_cast<double> (numItems - 1) : 0.0;
}

static const ParamSpec kSpecs[kNumParams] = {
	// id                 nome completo          curto          tipo               def   n  itens            min    max   autom.
	{ kParamBypass,      "Bypass",              "Bypass",      ParamKind::Toggle,  0.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamScene,       "Cena",                "Cena",        ParamKind::List,    0.0,  kNumScenes, kSceneNames, 0.0, 0.0, true },
	{ kParamPalette,     "Paleta",              "Paleta",      ParamKind::List,    0.0,  kNumPalettes, kPaletteNames, 0.0, 0.0, true },
	{ kParamSymmetry,    "Simetria",            "Simetria",    ParamKind::List,    0.0,  kNumSymmetries, kSymmetryNames, 0.0, 0.0, true },
	{ kParamSensitivity, "Sensibilidade",       "Sensib.",     ParamKind::Decibel, 0.5,  0, nullptr,        -24.0,  24.0,  true },
	{ kParamSmoothing,   "Suavidade",           "Suavidade",   ParamKind::Percent, 0.45, 0, nullptr,          0.0,   1.0,  true },
	{ kParamFeedback,    "Rasto",               "Rasto",       ParamKind::Percent, 0.25, 0, nullptr,          0.0,   1.0,  true },   // era "Feedback" (0.0.16)
	{ kParamZoom,        "Zoom",                "Zoom",        ParamKind::Bipolar, 0.62, 0, nullptr,          0.0,   1.0,  true },
	{ kParamRotation,    "Rotação",             "Rotação",     ParamKind::Bipolar, 0.55, 0, nullptr,          0.0,   1.0,  true },
	{ kParamWarp,        "Distorção",           "Distorção",   ParamKind::Percent, 0.30, 0, nullptr,          0.0,   1.0,  true },
	{ kParamGlitch,      "Glitch",              "Glitch",      ParamKind::Percent, 0.20, 0, nullptr,          0.0,   1.0,  true },
	{ kParamBeatReact,   "Reação ao beat",      "Beat",        ParamKind::Percent, 0.60, 0, nullptr,          0.0,   1.0,  true },
	{ kParamHue,         "Matiz",               "Matiz",       ParamKind::Degrees, 0.0,  0, nullptr,          0.0, 360.0,  true },
	{ kParamBrightness,  "Brilho",              "Brilho",      ParamKind::Percent, 0.60, 0, nullptr,          0.0,   1.0,  true },
	{ kParamTempoSync,   "Sincronizar com DAW", "Sinc. DAW",   ParamKind::Toggle,  1.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamAutoScene,   "Cena automática",     "Auto cena",   ParamKind::List,    0.0,  kNumAutoScene, kAutoSceneNames, 0.0, 0.0, true },
	{ kParamSafeMode,    "Modo seguro",         "Modo seguro", ParamKind::Toggle,  0.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamLens,        "Lente",               "Lente",       ParamKind::List,    0.0,  kNumLenses, kLensNames, 0.0, 0.0, true },
	{ kParamLensAmount,  "Intensidade da lente","Lente int.",  ParamKind::Percent, 0.5,  0, nullptr,          0.0,   1.0,  true },
	{ kParamGrain,       "Grão",                "Grão",        ParamKind::Percent, 0.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamMemory,      "Memória",             "Memória",     ParamKind::List,    0.0,  kNumMemoryItems, kMemoryNames, 0.0, 0.0, true },
	{ kParamTransition,  "Transição",           "Transição",   ParamKind::List,    indexToNormStatic (3, kNumTransitions), kNumTransitions, kTransitionNames, 0.0, 0.0, true },
	{ kParamMidiMode,    "Notas MIDI",          "Notas MIDI",  ParamKind::List,    indexToNormStatic (1, kNumMidiModes), kNumMidiModes, kMidiModeNames, 0.0, 0.0, true },
	{ kParamImageMode,   "Modo de imagem",      "Imagem",      ParamKind::List,    0.0,  kNumImageModes, kImageModeNames, 0.0, 0.0, true },
	{ kParamImageTint,   "Tingir imagem",       "Tingir",      ParamKind::Percent, 0.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamRandomTrigger, "Aleatório (gatilho)", "Aleatório",  ParamKind::Toggle,  0.0,  0, nullptr,          0.0,   1.0,  true },
	{ kParamLineStyle,   "Traço",               "Traço",       ParamKind::List,    indexToNormStatic (1, kNumLineStyles), kNumLineStyles, kLineStyleNames, 0.0, 0.0, true },
	{ kParamTilt,        "Inclinação",          "Inclinação",  ParamKind::Percent, 0.25, 0, nullptr,          0.0,   1.0,  true },
	{ kParamPerformance, "Desempenho",          "Desempenho",  ParamKind::List,    indexToNormStatic (1, kNumPerformance), kNumPerformance, kPerformanceNames, 0.0, 0.0, false },
	{ kParamBloom,       "Bloom (brilho difuso)", "Bloom",     ParamKind::Percent, 0.50, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgSpeed,    "Imagem: velocidade",  "Velocidade",  ParamKind::Percent, 0.40, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgScale,    "Imagem: escala",      "Escala",      ParamKind::Percent, 0.35, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgDetail,   "Imagem: detalhe",     "Detalhe",     ParamKind::Percent, 0.60, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgFlow,     "Imagem: fluidez",     "Fluidez",     ParamKind::Percent, 0.55, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgContrast, "Imagem: contraste",   "Contraste",   ParamKind::Percent, 0.50, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgMix,      "Imagem: mistura",     "Mistura",     ParamKind::Percent, 1.00, 0, nullptr,          0.0,   1.0,  true },
	{ kParamImgMirror,   "Imagem: espelho",     "Espelho",     ParamKind::List,    0.0,  kNumMirrors, kMirrorNames, 0.0, 0.0, true },
	{ kParamDracoForm,   "Draco: forma",        "Forma",       ParamKind::List,    0.0,  kNumDracoForms, kDracoFormNames, 0.0, 0.0, true },
	{ kParamAstraDensity, "Astra: densidade",   "Densidade",   ParamKind::Percent, 0.55, 0, nullptr,          0.0,   1.0,  true },
	{ kParamAstraChroma, "Astra: dispersão cromática", "Dispersão", ParamKind::Percent, 0.45, 0, nullptr,     0.0,   1.0,  true },
	{ kParamAstraSpeed,  "Astra: velocidade",   "Velocidade",  ParamKind::Percent, 0.45, 0, nullptr,          0.0,   1.0,  true },
	{ kParamAutoMode,    "Modo automático",     "Modo auto",   ParamKind::List,    0.0,  kNumAutoModes, kAutoModeNames, 0.0, 0.0, true },
};

//------------------------------------------------------------------------------
bool paramInLook (ParamId id)
{
	switch (id)
	{
		case kParamBypass:
		case kParamSensitivity:
		case kParamTempoSync:
		case kParamAutoScene:
		case kParamAutoMode:
		case kParamSafeMode:
		case kParamMemory:
		case kParamTransition:
		case kParamMidiMode:
		case kParamRandomTrigger:
		case kParamPerformance:
		case kParamLineStyle:     // (sem uso desde a 0.0.13: era da geometria sagrada)
		case kNumParams:
			return false;
		default:
			return true;
	}
}

const char* paramKey (ParamId id)
{
	switch (id)
	{
		case kParamBypass: return "bypass";
		case kParamScene: return "scene";
		case kParamPalette: return "palette";
		case kParamSymmetry: return "symmetry";
		case kParamSensitivity: return "sensitivity";
		case kParamSmoothing: return "smoothing";
		case kParamFeedback: return "feedback";
		case kParamZoom: return "zoom";
		case kParamRotation: return "rotation";
		case kParamWarp: return "warp";
		case kParamGlitch: return "glitch";
		case kParamBeatReact: return "beat";
		case kParamHue: return "hue";
		case kParamBrightness: return "brightness";
		case kParamTempoSync: return "temposync";
		case kParamAutoScene: return "autoscene";
		case kParamSafeMode: return "safemode";
		case kParamLens: return "lens";
		case kParamLensAmount: return "lensamount";
		case kParamGrain: return "grain";
		case kParamMemory: return "memory";
		case kParamTransition: return "transition";
		case kParamMidiMode: return "midimode";
		case kParamImageMode: return "imagemode";
		case kParamImageTint: return "imagetint";
		case kParamRandomTrigger: return "randomtrigger";
		case kParamLineStyle: return "linestyle";
		case kParamTilt: return "tilt";
		case kParamPerformance: return "performance";
		case kParamBloom: return "bloom";
		case kParamImgSpeed: return "imgspeed";
		case kParamImgScale: return "imgscale";
		case kParamImgDetail: return "imgdetail";
		case kParamImgFlow: return "imgflow";
		case kParamImgContrast: return "imgcontrast";
		case kParamImgMix: return "imgmix";
		case kParamImgMirror: return "imgmirror";
		case kParamDracoForm: return "dracoform";
		case kParamAstraDensity: return "astradensity";
		case kParamAstraChroma: return "astrachroma";
		case kParamAstraSpeed: return "astraspeed";
		case kParamAutoMode: return "automode";
		case kNumParams: break;
	}
	return "";
}

//------------------------------------------------------------------------------
const ParamSpec& paramSpec (ParamId id)
{
	if (static_cast<int> (id) < 0 || id >= kNumParams)
		return kSpecs[0];
	return kSpecs[id];
}

//------------------------------------------------------------------------------
int paramStepCount (const ParamSpec& spec)
{
	switch (spec.kind)
	{
		case ParamKind::Toggle: return 1;
		case ParamKind::List:   return std::max (1, spec.numItems - 1);
		default:                return 0;
	}
}

//------------------------------------------------------------------------------
int normToIndex (double norm, int numItems)
{
	if (numItems <= 1)
		return 0;
	norm = std::clamp (norm, 0.0, 1.0);
	// Igual à regra oficial do VST3: min(steps, floor(norm * (steps + 1)))
	const int steps = numItems - 1;
	return std::min (steps, static_cast<int> (norm * (steps + 1)));
}

double indexToNorm (int index, int numItems)
{
	if (numItems <= 1)
		return 0.0;
	index = std::clamp (index, 0, numItems - 1);
	return static_cast<double> (index) / static_cast<double> (numItems - 1);
}

//------------------------------------------------------------------------------
double normToPlain (const ParamSpec& spec, double norm)
{
	norm = std::clamp (norm, 0.0, 1.0);
	switch (spec.kind)
	{
		case ParamKind::Toggle:  return norm >= 0.5 ? 1.0 : 0.0;
		case ParamKind::List:    return normToIndex (norm, spec.numItems);
		case ParamKind::Percent: return norm * 100.0;
		case ParamKind::Bipolar: return (norm * 2.0 - 1.0) * 100.0;
		case ParamKind::Decibel: return spec.minPlain + norm * (spec.maxPlain - spec.minPlain);
		case ParamKind::Degrees: return norm * 360.0;
	}
	return norm;
}

double plainToNorm (const ParamSpec& spec, double plain)
{
	double n = 0.0;
	switch (spec.kind)
	{
		case ParamKind::Toggle:  n = plain >= 0.5 ? 1.0 : 0.0; break;
		case ParamKind::List:    n = indexToNorm (static_cast<int> (std::lround (plain)), spec.numItems); break;
		case ParamKind::Percent: n = plain / 100.0; break;
		case ParamKind::Bipolar: n = (plain / 100.0 + 1.0) * 0.5; break;
		case ParamKind::Decibel:
			n = (spec.maxPlain > spec.minPlain) ? (plain - spec.minPlain) / (spec.maxPlain - spec.minPlain) : 0.0;
			break;
		case ParamKind::Degrees: n = std::fmod (plain, 360.0) / 360.0; if (n < 0) n += 1.0; break;
	}
	return std::clamp (n, 0.0, 1.0);
}

//------------------------------------------------------------------------------
void formatParam (const ParamSpec& spec, double norm, char* out, size_t size)
{
	if (!out || size == 0)
		return;
	const double plain = normToPlain (spec, norm);
	switch (spec.kind)
	{
		case ParamKind::Toggle:
			std::snprintf (out, size, "%s", plain > 0.5 ? "On" : "Off");
			break;
		case ParamKind::List:
		{
			const int idx = static_cast<int> (plain);
			if (spec.items && idx >= 0 && idx < spec.numItems)
				std::snprintf (out, size, "%s", spec.items[idx]);
			else
				std::snprintf (out, size, "%d", idx);
			break;
		}
		case ParamKind::Percent:
			std::snprintf (out, size, "%.0f %%", plain);
			break;
		case ParamKind::Bipolar:
			std::snprintf (out, size, "%+.0f %%", plain);
			break;
		case ParamKind::Decibel:
			std::snprintf (out, size, "%+.1f dB", plain);
			break;
		case ParamKind::Degrees:
			std::snprintf (out, size, "%.0f°", plain);
			break;
	}
}

//------------------------------------------------------------------------------
bool parseParam (const ParamSpec& spec, const char* text, double& normOut)
{
	if (!text)
		return false;

	// Listas: aceita o nome da opção (ex.: "Neon") ou o número
	if (spec.kind == ParamKind::List && spec.items)
	{
		for (int i = 0; i < spec.numItems; ++i)
		{
			if (std::strcmp (text, spec.items[i]) == 0)
			{
				normOut = indexToNorm (i, spec.numItems);
				return true;
			}
		}
	}
	if (spec.kind == ParamKind::Toggle)
	{
		if (std::strstr (text, "On") || std::strstr (text, "on"))  { normOut = 1.0; return true; }
		if (std::strstr (text, "Off") || std::strstr (text, "off")) { normOut = 0.0; return true; }
	}

	char* end = nullptr;
	const double v = std::strtod (text, &end);
	if (end == text)
		return false;
	normOut = plainToNorm (spec, v);
	return true;
}

} // namespace Mugen
