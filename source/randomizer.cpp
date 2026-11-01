// =============================================================================
//  Mugen Visualizer — gerador de looks aleatórios (implementação)
// =============================================================================
#include "randomizer.h"

#include <algorithm>
#include <chrono>
#include <cmath>

namespace Mugen {

namespace {

constexpr size_t kHistorySize = 1024;
constexpr float kMinDistance = 0.12f;   // abaixo disto conta como "repetido"
constexpr int kAttempts = 60;

uint32_t hsvToRgb (double h, double s, double v)
{
	h = h - std::floor (h);
	const double i = std::floor (h * 6.0);
	const double f = h * 6.0 - i;
	const double p = v * (1.0 - s);
	const double q = v * (1.0 - f * s);
	const double t = v * (1.0 - (1.0 - f) * s);
	double r = v, g = t, b = p;
	switch (static_cast<int> (i) % 6)
	{
		case 0: r = v; g = t; b = p; break;
		case 1: r = q; g = v; b = p; break;
		case 2: r = p; g = v; b = t; break;
		case 3: r = p; g = q; b = v; break;
		case 4: r = t; g = p; b = v; break;
		default: r = v; g = p; b = q; break;
	}
	auto to8 = [] (double x) { return static_cast<uint32_t> (std::lround (std::clamp (x, 0.0, 1.0) * 255.0)); };
	return (to8 (r) << 16) | (to8 (g) << 8) | to8 (b);
}

} // namespace

//------------------------------------------------------------------------------
bool paramRelevant (ParamId id, const Look& look)
{
	const int owner = paramSceneOwner (id);
	if (owner >= 0)
		return owner == normToIndex (look.valueOrDefault (kParamScene), kNumScenes);
	if (id == kParamLensAmount)
		return normToIndex (look.valueOrDefault (kParamLens), kNumLenses) != 0;
	return true;
}

//------------------------------------------------------------------------------
bool randomModeTouches (RandomMode mode, ParamId id)
{
	if (!paramInLook (id))
		return false;
	switch (mode)
	{
		case RandomMode::All:
			return true;
		case RandomMode::AllButScene:
			return id != kParamScene;
		case RandomMode::SceneColors:
			return id == kParamScene || id == kParamPalette || id == kParamHue || id == kParamImageTint;
		case RandomMode::Motion:
			return id == kParamFeedback || id == kParamZoom || id == kParamRotation || id == kParamWarp ||
			       id == kParamSmoothing || id == kParamBeatReact || id == kParamDracoForm || id == kParamAstraSpeed;
		case RandomMode::Effects:
			return id == kParamGlitch || id == kParamLens || id == kParamLensAmount || id == kParamGrain ||
			       id == kParamSymmetry || id == kParamImageMode || id == kParamLineStyle || id == kParamTilt ||
			       id == kParamBloom || id == kParamAstraDensity || id == kParamAstraChroma;
		case RandomMode::Image:
			return id == kParamScene || id == kParamImageMode || id == kParamImageTint || id == kParamZoom ||
			       id == kParamRotation || id == kParamWarp || id == kParamHue || id == kParamPalette ||
			       id == kParamLens || id == kParamLensAmount || id == kParamGrain || id == kParamGlitch ||
			       id == kParamSymmetry || id == kParamFeedback || id == kParamBeatReact ||
			       id == kParamImgSpeed || id == kParamImgScale || id == kParamImgDetail || id == kParamImgFlow ||
			       id == kParamImgContrast || id == kParamImgMix || id == kParamImgMirror;
		case RandomMode::Group:
			return false;   // (decidido em next(), pelo separador)
	}
	return false;
}

//------------------------------------------------------------------------------
Randomizer::Randomizer ()
{
	// semente diferente sempre que o plugin abre
	std::random_device rd;
	const uint64_t t = static_cast<uint64_t> (std::chrono::high_resolution_clock::now ().time_since_epoch ().count ());
	const uint64_t addr = static_cast<uint64_t> (reinterpret_cast<uintptr_t> (this));
	rng.seed ((static_cast<uint64_t> (rd ()) << 32) ^ rd () ^ t ^ (addr << 7));
}

double Randomizer::uni (double a, double b)
{
	return std::uniform_real_distribution<double> (a, b) (rng);
}

int Randomizer::pick (int n)
{
	return n <= 1 ? 0 : std::uniform_int_distribution<int> (0, n - 1) (rng);
}

//------------------------------------------------------------------------------
void Randomizer::randomizeParam (Look& out, ParamId id, bool hasImage)
{
	double v = paramSpec (id).defaultNorm;
	// 0.0.18: a câmara, o rasto, a distorção e o bloom são escolhidos à volta do
	// ponto de partida da cena (a cena já foi escolhida: vem antes no ciclo)
	const int scene = normToIndex (out.values[kParamScene], kNumScenes);
	const double sd = sceneDefault (id, scene);
	switch (id)
	{
		case kParamScene:
		{
			int s;
			if (hasImage && uni (0, 1) < 0.3)
				s = kSceneImage;
			else
			{
				s = pick (kNumScenes - 1); // todas menos a Imagem
				if (s >= kSceneImage)
					++s;
			}
			v = indexToNorm (s, kNumScenes);
			break;
		}
		case kParamPalette:
			v = indexToNorm (uni (0, 1) < 0.3 ? kPaletteCustom : pick (kNumPalettes - 1), kNumPalettes);
			break;
		case kParamSymmetry:
			v = indexToNorm (uni (0, 1) < 0.5 ? 0 : 1 + pick (kNumSymmetries - 1), kNumSymmetries);
			break;
		case kParamSmoothing:   v = uni (0.2, 0.8); break;
		case kParamFeedback:    v = uni (std::max (0.0, sd - 0.12), std::min (0.75, sd + 0.3)); break; // Rasto
		case kParamZoom:        v = uni (sd - 0.15, sd + 0.15); break;
		case kParamRotation:    v = uni (0.38, 0.66); break;
		case kParamWarp:        v = uni (0.0, std::min (0.7, sd * 2.5 + 0.1)); break;
		case kParamGlitch:
		{
			// quase sempre pouco, às vezes médio, raramente forte
			const double r = uni (0, 1);
			v = (r < 0.55) ? uni (0.0, 0.15) : (r < 0.85 ? uni (0.15, 0.5) : uni (0.5, 1.0));
			break;
		}
		case kParamBeatReact:   v = uni (0.4, 1.0); break;
		case kParamHue:         v = uni (0.0, 1.0); break;
		case kParamBrightness:  v = uni (0.48, 0.75); break;
		case kParamLens:
			v = indexToNorm (uni (0, 1) < 0.35 ? 0 : 1 + pick (kNumLenses - 1), kNumLenses);
			break;
		case kParamLensAmount:  v = uni (0.25, 0.8); break;
		case kParamGrain:       v = uni (0, 1) < 0.5 ? uni (0.0, 0.1) : uni (0.1, 0.5); break;
		case kParamImageMode:   // quase sempre um dos líquidos
			v = indexToNorm (uni (0, 1) < 0.75 ? pick (kFirstImage3DMode) : kFirstImage3DMode + pick (kNumImageModes - kFirstImage3DMode), kNumImageModes);
			break;
		case kParamImgSpeed:    v = uni (0.2, 0.7); break;
		case kParamImgScale:    v = uni (0.15, 0.7); break;
		case kParamImgDetail:   v = uni (0.35, 0.95); break;
		case kParamImgFlow:     v = uni (0.3, 0.9); break;
		case kParamImgContrast: v = uni (0.35, 0.8); break;
		case kParamImgMix:      v = uni (0, 1) < 0.85 ? 1.0 : uni (0.6, 1.0); break;
		case kParamImgMirror:   v = indexToNorm (uni (0, 1) < 0.55 ? 0 : 1 + pick (kNumMirrors - 1), kNumMirrors); break;
		case kParamImageTint:   v = uni (0, 1) < 0.5 ? 0.0 : uni (0.2, 0.8); break;
		case kParamLineStyle:   v = indexToNorm (1 + pick (kNumLineStyles - 1), kNumLineStyles); break;
		case kParamTilt:        v = uni (0, 1) < 0.3 ? uni (0.0, 0.1) : uni (0.15, 0.7); break;
		case kParamBloom:       v = uni (std::max (0.2, sd - 0.2), std::min (0.9, sd + 0.15)); break;
		case kParamDracoForm:   // metade das vezes "Auto" (muda de forma sozinho nos drops)
			v = indexToNorm (uni (0, 1) < 0.5 ? 0 : 1 + pick (kNumDracoForms - 1), kNumDracoForms);
			break;
		case kParamAstraDensity: v = uni (0.3, 0.85); break;
		case kParamAstraChroma:  v = uni (0.15, 0.85); break;
		case kParamAstraSpeed:   v = uni (0, 1) < 0.2 ? uni (0.7, 0.95) : uni (0.2, 0.65); break;
		default: break;
	}
	out.values[id] = std::clamp (v, 0.0, 1.0);
	out.has[id] = true;
}

//------------------------------------------------------------------------------
int Randomizer::pickScene (int current, bool hasImage)
{
	int options[kNumScenes];
	int n = 0;
	for (int s = 0; s < kNumScenes; ++s)
		if (s != current && (s != kSceneImage || hasImage))
			options[n++] = s;
	return n > 0 ? options[pick (n)] : current;
}

//------------------------------------------------------------------------------
// Paleta harmoniosa: escura → média → destaque → clara
void Randomizer::randomColors (Look& out)
{
	const double h = uni (0, 1);
	double h2, h3;
	switch (pick (4))
	{
		case 0: h2 = h + uni (0.06, 0.1); h3 = h - uni (0.06, 0.1); break;   // análogas
		case 1: h2 = h + 0.5; h3 = h + uni (0.04, 0.08); break;              // complementar
		case 2: h2 = h + 1.0 / 3.0; h3 = h + 2.0 / 3.0; break;               // tríade
		default: h2 = h + 0.42; h3 = h + 0.58; break;                        // complementar dividida
	}
	out.colors[0] = hsvToRgb (h, uni (0.5, 0.9), uni (0.08, 0.2));
	out.colors[1] = hsvToRgb (h2, uni (0.55, 0.9), uni (0.45, 0.7));
	out.colors[2] = hsvToRgb (h3, uni (0.6, 1.0), uni (0.85, 1.0));
	out.colors[3] = hsvToRgb (h + uni (-0.05, 0.05), uni (0.05, 0.25), uni (0.92, 1.0));
	out.hasColors = true;
}

//------------------------------------------------------------------------------
float Randomizer::distance (const Look& a, const Look& b)
{
	float sum = 0.f;
	int n = 0;
	for (int i = 0; i < static_cast<int> (kNumParams); ++i)
	{
		const ParamId id = static_cast<ParamId> (i);
		if (!paramInLook (id))
			continue;
		// 0.0.16: só conta o que se vê (senão um look "novo" podia ser igual à vista)
		if (!paramRelevant (id, a) && !paramRelevant (id, b))
			continue;
		const double va = a.valueOrDefault (id);
		const double vb = b.valueOrDefault (id);
		const ParamSpec& spec = paramSpec (id);
		float d;
		if (spec.kind == ParamKind::List)
			d = normToIndex (va, spec.numItems) == normToIndex (vb, spec.numItems) ? 0.f : 1.f;
		else if (spec.kind == ParamKind::Degrees)
		{
			double x = std::fabs (va - vb);
			d = static_cast<float> (std::min (x, 1.0 - x) * 2.0);
		}
		else
			d = static_cast<float> (std::fabs (va - vb));
		// a cena e a paleta pesam mais (são o que mais se nota)
		const float w = (id == kParamScene || id == kParamPalette) ? 3.f : 1.f;
		sum += d * w;
		n += static_cast<int> (w);
	}
	return n > 0 ? sum / static_cast<float> (n) : 0.f;
}

//------------------------------------------------------------------------------
Look Randomizer::next (const Look& current, RandomMode mode, bool hasImage, const RandomOptions& options)
{
	auto isLocked = [&] (int i) { return options.locked && options.locked[i]; };
	Look best;
	float bestScore = -1.f;

	for (int attempt = 0; attempt < kAttempts; ++attempt)
	{
		// começa no look atual e muda só o que o modo pede
		Look cand = current;
		for (int i = 0; i < static_cast<int> (kNumParams); ++i)
		{
			const ParamId id = static_cast<ParamId> (i);
			if (!paramInLook (id))
				continue;
			if (!cand.has[i])
			{
				cand.values[i] = current.valueOrDefault (id);
				cand.has[i] = true;
			}
			// a cena e a lente vêm antes no ciclo: já se sabe o que vai estar à vista
			bool touch = mode == RandomMode::Group
			                 ? (paramGroup (id) == options.group && id != kParamScene)
			                 : randomModeTouches (mode, id);
			if (touch && !isLocked (i) && (id == kParamScene || paramRelevant (id, cand)))
				randomizeParam (cand, id, hasImage);
		}
		if (mode == RandomMode::Image)
		{
			// só a imagem: fica sempre na cena Imagem, com zoom/rotação pensados
			// para fotografias (o "zero" destes controlos na imagem é 0.62 / 0.55)
			cand.values[kParamScene] = indexToNorm (kSceneImage, kNumScenes);
			cand.values[kParamZoom] = uni (0.40, 0.65);
			cand.values[kParamRotation] = uni (0.42, 0.58);
			cand.values[kParamWarp] = uni (0.1, 0.6);
			cand.values[kParamSymmetry] = indexToNorm (uni (0, 1) < 0.85 ? 0 : 1 + pick (kNumSymmetries - 1), kNumSymmetries);
		}
		// cadeados: o que tem cadeado fica exatamente como estava
		for (int i = 0; i < static_cast<int> (kNumParams); ++i)
			if (isLocked (i))
				cand.values[i] = current.valueOrDefault (static_cast<ParamId> (i));
		const bool colorsAllowed = (mode == RandomMode::All || mode == RandomMode::AllButScene ||
		                            mode == RandomMode::SceneColors || mode == RandomMode::Image ||
		                            (mode == RandomMode::Group && options.group == kGroupColor)) &&
		                           !isLocked (kParamPalette);
		if (colorsAllowed && normToIndex (cand.values[kParamPalette], kNumPalettes) == kPaletteCustom)
			randomColors (cand);
		else if (!cand.hasColors && current.hasColors)
		{
			std::copy (current.colors, current.colors + kNumCustomColors, cand.colors);
			cand.hasColors = true;
		}

		// quão diferente é do atual e de tudo o que já saiu?
		float score = distance (cand, current);
		for (const Look& h : history)
			score = std::min (score, distance (cand, h));
		if (score > bestScore)
		{
			bestScore = score;
			best = cand;
		}
		if (score >= kMinDistance)
			break;
	}

	++generated;
	best.name = "Aleatório #" + std::to_string (generated);
	history.push_back (best);
	if (history.size () > kHistorySize)
		history.erase (history.begin ());
	return best;
}

} // namespace Mugen
