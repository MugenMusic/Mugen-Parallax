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
// 0.0.10: abre quadrada, só com os visuais (o painel aparece com a tecla C)
constexpr int kViewDefaultWidth = 720;
constexpr int kViewDefaultHeight = 720;
constexpr int kViewMinWidth = 480;
constexpr int kViewMinHeight = 360;
constexpr int kViewMaxWidth = 3840;
constexpr int kViewMaxHeight = 2400;

#if defined(__APPLE__)
Steinberg::IPlugView* createVisualView (MugenVisualizer* plugin);
#else
inline Steinberg::IPlugView* createVisualView (MugenVisualizer*) { return nullptr; }
#endif

} // namespace Mugen
