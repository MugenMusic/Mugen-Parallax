// =============================================================================
//  Mugen Visualizer — motor de análise de áudio
//
//  Recebe TODO o sinal que passa pelo plugin e transforma-o em números que os
//  visuais usam: espetro em 64 bandas, graves/médios/agudos, volume, brilho
//  do som, transientes, beats e forma de onda.
//
//  Regras de tempo real (thread de áudio):
//    * nenhuma alocação de memória em pushAudio()
//    * nenhum bloqueio (mutex) — os resultados saem por um TripleBuffer
// =============================================================================
#pragma once

#include "dsp/fft.h"
#include "shared/triplebuffer.h"
#include "shared/visualframe.h"

#include <atomic>

namespace Mugen {

class AudioAnalyzer
{
public:
	static constexpr int kFFTSize = 2048;
	static constexpr int kHistory = 48;   // ~0,5 s de histórico de transientes
	static constexpr int kIntervals = 8;  // intervalos entre beats para estimar BPM

	AudioAnalyzer ();

	// Chamar fora da thread de áudio (setupProcessing / setActive).
	void prepare (double sampleRate);
	void reset ();

	// Podem ser chamados na thread de áudio.
	void setSensitivityDb (float db) noexcept;
	void setSmoothing (float amount01) noexcept;

	// Informação de transporte da DAW para o bloco atual (thread de áudio).
	struct Transport
	{
		bool valid = false;
		bool playing = false;
		double tempo = 0.0;
		double quarters = 0.0;
		double barStart = 0.0;
		double barLength = 4.0;
		double wallTime = 0.0;
	};
	void setTransport (const Transport& t) noexcept { transport = t; }

	// Empurra áudio. 'right' pode ser nullptr (mono). 'left' nullptr = silêncio.
	void pushAudio (const float* left, const float* right, int numSamples) noexcept;

	// Lado da interface: vai buscar a análise mais recente.
	// Devolve true se 'out' foi atualizado com dados novos.
	bool fetchLatest (VisualFrame& out) noexcept;

private:
	void analyze () noexcept;
	void buildWaveform (const float* linear) noexcept;
	void detectBeat (float flux, float hopSeconds) noexcept;

	FFT<kFFTSize> fft;
	TripleBuffer<VisualFrame> output;

	// Configuração
	double sampleRate = 44100.0;
	int hopSize = 512;
	float sensitivityDb = 0.f;
	float sensitivityGain = 1.f;
	float smoothing = 0.45f;

	// Janela de Hann e mapeamento de bandas (calculados em prepare)
	float window[kFFTSize];
	float bandBinLo[kNumBands];
	float bandBinHi[kNumBands];
	float bandTiltDb[kNumBands];
	int bandGroup[kNumBands]; // 0 = graves, 1 = médios, 2 = agudos
	bool bandIsKick[kNumBands]; // bandas usadas na deteção de beats (35–180 Hz)

	// Buffer circular de entrada (mono) e área de trabalho
	float ring[kFFTSize];
	int ringPos = 0;
	int samplesSinceHop = 0;
	float linear[kFFTSize];
	float re[kFFTSize];
	float im[kFFTSize];
	float mag[kFFTSize / 2 + 1];

	// Acumuladores por "hop"
	double sumSq = 0.0;
	double sumL2 = 0.0, sumR2 = 0.0, sumLR = 0.0;
	float hopPeak = 0.f;

	// Estado suavizado
	float bands[kNumBands];
	float bandsPeak[kNumBands];
	float prevRaw[kNumBands];
	float rms = 0.f, peak = 0.f, low = 0.f, mid = 0.f, high = 0.f;
	float centroid = 0.f, flux = 0.f, width = 0.f;

	// Deteção de beats
	float fluxHistory[kHistory];
	int fluxHistoryPos = 0;
	int fluxHistoryCount = 0;
	bool wasAboveThreshold = false;
	double secondsSinceBeat = 10.0;
	uint32_t beatCount = 0;
	float beatStrength = 0.f;
	float intervals[kIntervals];
	int intervalPos = 0;
	int intervalCount = 0;
	float bpm = 0.f;

	// Acentos fortes
	float longRms = 0.f;              // volume médio lento (~4 s)
	float signalSeconds = 0.f;        // há quanto tempo há som contínuo
	double secondsSinceAccent = 10.0;
	uint32_t accentCount = 0;

	Transport transport;

	uint64_t frameIndex = 0;
	float waveform[kWaveformSize];
};

} // namespace Mugen
