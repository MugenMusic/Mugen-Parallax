// =============================================================================
//  Mugen Visualizer — geometria 3D dos Sólidos (calculada no CPU, 1× por frame)
//
//  Cinco sólidos encaixados: dodecaedro ⊃ icosaedro ⊃ cubo ⊃ estrela-tetraedro
//  ⊃ estrela pequena (em sentido contrário). O CPU roda e projeta os 56
//  vértices; a GPU só desenha as 96 arestas. Assim a cena pode ser muito mais
//  complexa sem pesar.  Código portável (sem macOS).
// =============================================================================
#pragma once

namespace Mugen {

constexpr int kSolidVertexCount = 56;

struct SolidsInput
{
	float time = 0.f;       // segundos
	float bassPhase = 0.f;  // fase acumulada dos graves
	float bass = 0.f;       // 0..1
	float mid = 0.f;        // 0..1
	float accentPulse = 0.f;// 0..1 (decai depois de cada acento)
	float accentSeed = 0.f; // muda a cada acento
};

// out: kSolidVertexCount × 4 floats: x, y (espaço do ecrã, altura = 1),
//      profundidade (≈2..4.5), índice do sólido (0..4)
void computeSolids (const SolidsInput& in, float* out);

} // namespace Mugen
