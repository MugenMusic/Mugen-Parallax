// =============================================================================
//  Mugen Visualizer — ponto de entrada da interface gráfica
//
//  Cada sistema operativo tem a sua implementação:
//    * macOS   → visualview_mac.mm (Cocoa + Metal)
//    * Windows → (fase 2) visualview_win.cpp (Direct3D 11)
//  Noutros sistemas não há interface (o plugin funciona na mesma).
// =============================================================================
#pragma once

#include "pluginterfaces/gui/iplugview.h"

namespace Mugen {

class MugenVisualizer;

// Tamanho inicial e mínimo da janela (em pontos)
constexpr int kViewDefaultWidth = 960;
constexpr int kViewDefaultHeight = 680;
constexpr int kViewMinWidth = 640;
constexpr int kViewMinHeight = 440;
constexpr int kViewMaxWidth = 3840;
constexpr int kViewMaxHeight = 2400;

#if defined(__APPLE__)
Steinberg::IPlugView* createVisualView (MugenVisualizer* plugin);
#else
inline Steinberg::IPlugView* createVisualView (MugenVisualizer*) { return nullptr; }
#endif

} // namespace Mugen
