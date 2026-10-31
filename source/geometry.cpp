// =============================================================================
//  Mugen Visualizer — geometria 3D dos Sólidos (implementação)
// =============================================================================
#include "geometry.h"

#include <cmath>

namespace Mugen {

namespace {

// GERADO por script — não editar à mão. Vértices unitários dos 5 sólidos, pela ordem:
// dodecaedro 0..19, icosaedro 20..31, cubo 32..39, estrela-tetraedro 40..47, estrela pequena 48..55
static const float kSolidVerts[56][3] = {
	{ -0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, -0.577350f, 0.577350f },
	{ -0.577350f, 0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, -0.577350f },
	{ 0.577350f, -0.577350f, 0.577350f },
	{ 0.577350f, 0.577350f, -0.577350f },
	{ 0.577350f, 0.577350f, 0.577350f },
	{ 0.000000f, -0.356822f, -0.934172f },
	{ -0.356822f, -0.934172f, 0.000000f },
	{ -0.934172f, 0.000000f, -0.356822f },
	{ 0.000000f, -0.356822f, 0.934172f },
	{ -0.356822f, 0.934172f, 0.000000f },
	{ -0.934172f, 0.000000f, 0.356822f },
	{ 0.000000f, 0.356822f, -0.934172f },
	{ 0.356822f, -0.934172f, 0.000000f },
	{ 0.934172f, 0.000000f, -0.356822f },
	{ 0.000000f, 0.356822f, 0.934172f },
	{ 0.356822f, 0.934172f, 0.000000f },
	{ 0.934172f, 0.000000f, 0.356822f },
	{ 0.000000f, -0.525731f, -0.850651f },
	{ -0.525731f, -0.850651f, 0.000000f },
	{ -0.850651f, 0.000000f, -0.525731f },
	{ 0.000000f, -0.525731f, 0.850651f },
	{ -0.525731f, 0.850651f, 0.000000f },
	{ 0.850651f, 0.000000f, -0.525731f },
	{ 0.000000f, 0.525731f, -0.850651f },
	{ 0.525731f, -0.850651f, 0.000000f },
	{ -0.850651f, 0.000000f, 0.525731f },
	{ 0.000000f, 0.525731f, 0.850651f },
	{ 0.525731f, 0.850651f, 0.000000f },
	{ 0.850651f, 0.000000f, 0.525731f },
	{ -0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, -0.577350f, 0.577350f },
	{ -0.577350f, 0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, -0.577350f },
	{ 0.577350f, -0.577350f, 0.577350f },
	{ 0.577350f, 0.577350f, -0.577350f },
	{ 0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, -0.577350f },
	{ -0.577350f, -0.577350f, 0.577350f },
	{ -0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, 0.577350f },
	{ 0.577350f, 0.577350f, -0.577350f },
	{ 0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, -0.577350f },
	{ -0.577350f, -0.577350f, 0.577350f },
	{ -0.577350f, -0.577350f, -0.577350f },
	{ -0.577350f, 0.577350f, 0.577350f },
	{ 0.577350f, -0.577350f, 0.577350f },
	{ 0.577350f, 0.577350f, -0.577350f }
};
static const int kSolidFirst[6] = { 0, 20, 32, 40, 48, 56 };

struct V3
{
	float x, y, z;
};

V3 rotate (V3 v, float yaw, float pitch, float roll)
{
	const float cy = std::cos (yaw), sy = std::sin (yaw);
	const float cp = std::cos (pitch), sp = std::sin (pitch);
	const float cr = std::cos (roll), sr = std::sin (roll);
	v = {cy * v.x + sy * v.z, v.y, -sy * v.x + cy * v.z};
	v = {v.x, cp * v.y - sp * v.z, sp * v.y + cp * v.z};
	v = {cr * v.x - sr * v.y, sr * v.x + cr * v.y, v.z};
	return v;
}

} // namespace

void computeSolids (const SolidsInput& in, float* out)
{
	// tamanho de cada sólido e sentido de rotação
	static const float kSize[5] = {0.60f, 0.48f, 0.35f, 0.26f, 0.13f};
	static const float kDir[5] = {1.f, -1.f, 1.f, -1.f, 1.f};

	const float spin = in.time * (0.12f + 0.1f * in.mid) + in.bassPhase * 0.15f + in.accentSeed * 0.7f;
	for (int s = 0; s < 5; ++s)
	{
		const float fs = static_cast<float> (s);
		// os acentos "explodem" os sólidos (os de dentro mais)
		const float size = kSize[s] * (1.f + 0.1f * in.bass) * (1.f + in.accentPulse * 0.25f * (1.f + fs * 0.6f));
		const float yaw = spin * kDir[s] * (1.f + 0.25f * fs);
		const float pitch = spin * 0.7f + fs * 0.55f;
		const float roll = spin * 0.2f * kDir[s];
		for (int i = kSolidFirst[s]; i < kSolidFirst[s + 1]; ++i)
		{
			V3 v = {kSolidVerts[i][0] * size, kSolidVerts[i][1] * size, kSolidVerts[i][2] * size};
			v = rotate (v, yaw, pitch, roll);
			const float z = v.z + 3.2f;
			out[i * 4 + 0] = v.x * (2.4f / z);
			out[i * 4 + 1] = v.y * (2.4f / z);
			out[i * 4 + 2] = z;
			out[i * 4 + 3] = fs;
		}
	}
}

} // namespace Mugen
