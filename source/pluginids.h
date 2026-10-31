// =============================================================================
//  Mugen Visualizer — identificadores únicos
//  ATENÇÃO: nunca mudar o UID depois de usares o plugin em projetos,
//  senão o Ableton/Bitwig deixam de o reconhecer nas sessões antigas.
// =============================================================================
#pragma once

#include "pluginterfaces/base/funknown.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"

namespace Mugen {

static const Steinberg::FUID kMugenVisualizerUID (0x2DC95310, 0x49254ED1, 0x8D18B071, 0x6CCD8C13);

// Categoria: efeito / analisador
#define MugenVisualizerCategory "Fx|Analyzer"

} // namespace Mugen
