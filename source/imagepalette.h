// =============================================================================
//  Mugen Visualizer — tirar as cores principais de uma imagem
//
//  Recebe uma imagem pequena (ex.: 64×64, RGBA 8 bits) e devolve as 4 cores
//  mais representativas (k-means), ordenadas da mais escura para a mais clara,
//  prontas para a paleta Personalizada.
//  Código portável (sem macOS).
// =============================================================================
#pragma once

#include <cstdint>

namespace Mugen {

// rgba: w*h píxeis RGBA (4 bytes cada). out: 4 cores 0xRRGGBB.
// Devolve false se a imagem não tiver píxeis utilizáveis.
bool extractPalette (const uint8_t* rgba, int w, int h, uint32_t out[4]);

} // namespace Mugen
