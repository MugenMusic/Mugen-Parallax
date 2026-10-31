// =============================================================================
//  Mugen Visualizer — tirar as cores principais de uma imagem (implementação)
// =============================================================================
#include "imagepalette.h"

#include <algorithm>
#include <cmath>
#include <vector>

namespace Mugen {

namespace {

struct Col
{
	float r, g, b;
};

inline float dist2 (const Col& a, const Col& b)
{
	const float dr = a.r - b.r, dg = a.g - b.g, db = a.b - b.b;
	// pesos aproximados da sensibilidade do olho
	return 0.30f * dr * dr + 0.59f * dg * dg + 0.11f * db * db;
}

inline float luma (const Col& c)
{
	return 0.2126f * c.r + 0.7152f * c.g + 0.0722f * c.b;
}

inline float saturation (const Col& c)
{
	const float mx = std::max (c.r, std::max (c.g, c.b));
	const float mn = std::min (c.r, std::min (c.g, c.b));
	return mx > 1.0e-4f ? (mx - mn) / mx : 0.f;
}

} // namespace

bool extractPalette (const uint8_t* rgba, int w, int h, uint32_t out[4])
{
	constexpr int K = 4;
	if (!rgba || w <= 0 || h <= 0)
		return false;

	// 1) recolher píxeis (ignorar transparentes)
	std::vector<Col> px;
	px.reserve (static_cast<size_t> (w) * static_cast<size_t> (h));
	for (int i = 0; i < w * h; ++i)
	{
		const uint8_t* p = rgba + i * 4;
		if (p[3] < 32)
			continue;
		px.push_back ({p[0] / 255.f, p[1] / 255.f, p[2] / 255.f});
	}
	if (px.empty ())
		return false;

	// 2) sementes "farthest point": a mais saturada e depois as mais distantes
	std::vector<Col> centers;
	size_t best = 0;
	float bestScore = -1.f;
	for (size_t i = 0; i < px.size (); ++i)
	{
		const float sc = saturation (px[i]) * 0.7f + luma (px[i]) * 0.3f;
		if (sc > bestScore)
		{
			bestScore = sc;
			best = i;
		}
	}
	centers.push_back (px[best]);
	while (static_cast<int> (centers.size ()) < K)
	{
		size_t far = 0;
		float farD = -1.f;
		for (size_t i = 0; i < px.size (); ++i)
		{
			float d = 1.0e9f;
			for (const Col& c : centers)
				d = std::min (d, dist2 (px[i], c));
			if (d > farD)
			{
				farD = d;
				far = i;
			}
		}
		centers.push_back (px[far]);
	}

	// 3) k-means (poucas iterações chegam)
	std::vector<int> assign (px.size (), 0);
	std::vector<int> counts (K, 0);
	for (int iter = 0; iter < 12; ++iter)
	{
		for (size_t i = 0; i < px.size (); ++i)
		{
			int bi = 0;
			float bd = dist2 (px[i], centers[0]);
			for (int k = 1; k < K; ++k)
			{
				const float d = dist2 (px[i], centers[k]);
				if (d < bd)
				{
					bd = d;
					bi = k;
				}
			}
			assign[i] = bi;
		}
		std::vector<Col> sum (K, Col {0.f, 0.f, 0.f});
		std::fill (counts.begin (), counts.end (), 0);
		for (size_t i = 0; i < px.size (); ++i)
		{
			Col& s = sum[assign[i]];
			s.r += px[i].r;
			s.g += px[i].g;
			s.b += px[i].b;
			counts[assign[i]]++;
		}
		for (int k = 0; k < K; ++k)
			if (counts[k] > 0)
				centers[k] = {sum[k].r / counts[k], sum[k].g / counts[k], sum[k].b / counts[k]};
	}

	// 4) ordenar da mais escura para a mais clara
	std::sort (centers.begin (), centers.end (), [] (const Col& a, const Col& b) { return luma (a) < luma (b); });

	for (int k = 0; k < K; ++k)
	{
		auto to8 = [] (float v) { return static_cast<uint32_t> (std::lround (std::clamp (v, 0.f, 1.f) * 255.f)); };
		out[k] = (to8 (centers[k].r) << 16) | (to8 (centers[k].g) << 8) | to8 (centers[k].b);
	}
	return true;
}

} // namespace Mugen
