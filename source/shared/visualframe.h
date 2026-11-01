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

	// Acento forte: um beat depois de uma pausa ou com um salto grande de
	// energia (tipicamente o "drop"). Usado para mudanças de estrutura.
	uint32_t accentCount = 0;

	// 0.0.15: mais elementos da música além do kick
	uint32_t percCount = 0;    // golpes de caixa / palmas / toms / percussão (1–5 kHz)
	float percStrength = 0.f;  // força do último (0..1)
	uint32_t hatCount = 0;     // hi-hats, shakers, pratos (> 6 kHz)
	float hatStrength = 0.f;
	float melody = 0.f;        // 0..1 — energia tonal sustentada (voz, synths, acordes: 250 Hz – 4 kHz)
	float air = 0.f;           // 0..1 — "ar"/efeitos: movimento rápido nos agudos (risers, ruído, FX)

	// Transporte da DAW (tempo e posição na música)
	bool hostTransportValid = false; // a DAW enviou tempo e posição
	bool hostPlaying = false;
	double hostTempo = 0.0;          // BPM
	double hostQuarters = 0.0;       // posição em semínimas desde o início
	double hostBarStart = 0.0;       // posição (semínimas) do início do compasso atual
	double hostBarLength = 4.0;      // duração do compasso em semínimas (4/4 = 4)
	double hostWallTime = 0.0;       // relógio (s) do momento a que a posição se refere

	uint64_t frameIndex = 0; // contador de análises (para saber se há dados novos)
	float sampleRate = 44100.f;
};

} // namespace Mugen
