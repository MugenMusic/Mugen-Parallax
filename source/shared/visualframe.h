// =============================================================================
//  Mugen Visualizer — "fotografia" da análise de áudio
//
//  O motor de áudio preenche um VisualFrame ~90 vezes por segundo e a
//  interface lê o mais recente a 60 fps. Só contém números simples (sem
//  ponteiros), por isso pode ser copiado em segurança.
// =============================================================================
#pragma once

#include <cstdint>

namespace Mugen {

constexpr int kNumBands = 64;       // bandas de frequência (escala logarítmica)
constexpr int kWaveformSize = 256;  // pontos da forma de onda

struct VisualFrame
{
	float bands[kNumBands] {};         // 0..1 — espetro suavizado (graves → agudos)
	float bandsPeak[kNumBands] {};     // 0..1 — picos que descem devagar
	float waveform[kWaveformSize] {};  // -1..1 — forma de onda estabilizada

	float rms = 0.f;       // 0..1 — volume médio (normalizado)
	float peak = 0.f;      // 0..1 — pico
	float low = 0.f;       // 0..1 — energia dos graves   (< 250 Hz)
	float mid = 0.f;       // 0..1 — energia dos médios   (250 Hz – 2 kHz)
	float high = 0.f;      // 0..1 — energia dos agudos   (> 2 kHz)
	float centroid = 0.f;  // 0..1 — "brilho" do som (centro espetral)
	float flux = 0.f;      // 0..1 — quanto o som mudou (transientes)
	float stereoWidth = 0.f; // 0..1 — largura estéreo (0 = mono)

	uint32_t beatCount = 0;  // incrementa a cada beat detetado
	float beatStrength = 0.f; // força do último beat (0..1)
	float bpmEstimate = 0.f;  // estimativa simples de BPM (0 = desconhecido)

	uint64_t frameIndex = 0; // contador de análises (para saber se há dados novos)
	float sampleRate = 44100.f;
};

} // namespace Mugen
