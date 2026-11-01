// =============================================================================
//  Mugen Visualizer — motor de análise de áudio (implementação)
// =============================================================================
#include "dsp/audioanalyzer.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace Mugen {

namespace {

constexpr float kMinFreq = 30.f;     // Hz — banda mais grave
constexpr float kMaxFreq = 18000.f;  // Hz — banda mais aguda
constexpr float kFloorDb = -70.f;    // abaixo disto = 0
constexpr float kCeilDb = -6.f;      // acima disto = 1
constexpr float kTiltDbPerOct = 3.f; // compensa a queda natural dos agudos na música
constexpr float kAttackSeconds = 0.010f;
constexpr float kMinBeatGap = 0.11f; // segundos — evita beats duplicados

inline float clamp01 (float v) noexcept { return v < 0.f ? 0.f : (v > 1.f ? 1.f : v); }

inline float dbToNorm (float db) noexcept { return clamp01 ((db - kFloorDb) / (kCeilDb - kFloorDb)); }

inline float ampToDb (float a) noexcept { return 20.f * std::log10 (std::max (a, 1.0e-9f)); }

// Coeficiente de um filtro de 1.ª ordem para uma constante de tempo
inline float smoothingCoef (float seconds, float dt) noexcept
{
	if (seconds <= 0.f)
		return 1.f;
	return 1.f - std::exp (-dt / seconds);
}

inline float follow (float current, float target, float attackCoef, float releaseCoef) noexcept
{
	const float c = (target > current) ? attackCoef : releaseCoef;
	return current + (target - current) * c;
}

} // namespace

//------------------------------------------------------------------------------
AudioAnalyzer::AudioAnalyzer ()
{
	prepare (44100.0);
}

//------------------------------------------------------------------------------
void AudioAnalyzer::prepare (double newSampleRate)
{
	sampleRate = (newSampleRate > 1000.0) ? newSampleRate : 44100.0;

	// ~94 análises por segundo, independentemente da frequência de amostragem
	hopSize = std::clamp (static_cast<int> (std::lround (sampleRate / 94.0)), 128, kFFTSize / 2);

	// Janela de Hann
	const double twoPi = 6.283185307179586476925286766559;
	for (int i = 0; i < kFFTSize; ++i)
		window[i] = static_cast<float> (0.5 - 0.5 * std::cos (twoPi * i / (kFFTSize - 1)));

	// Bandas logarítmicas
	const float nyquist = static_cast<float> (sampleRate * 0.5);
	const float maxFreq = std::min (kMaxFreq, nyquist * 0.95f);
	const float binHz = static_cast<float> (sampleRate / kFFTSize);
	const float ratio = maxFreq / kMinFreq;
	for (int b = 0; b < kNumBands; ++b)
	{
		const float fLo = kMinFreq * std::pow (ratio, static_cast<float> (b) / kNumBands);
		const float fHi = kMinFreq * std::pow (ratio, static_cast<float> (b + 1) / kNumBands);
		const float fCenter = std::sqrt (fLo * fHi);
		bandBinLo[b] = fLo / binHz;
		bandBinHi[b] = fHi / binHz;
		bandTiltDb[b] = kTiltDbPerOct * std::log2 (fCenter / 1000.f);
		bandGroup[b] = (fCenter < 250.f) ? 0 : (fCenter < 2000.f ? 1 : 2);
		bandIsKick[b] = (fCenter >= 35.f && fCenter < 180.f);
		bandRole[b] = (fCenter >= 900.f && fCenter < 5000.f) ? 1 : (fCenter >= 6500.f ? 2 : 0);
		bandIsTonal[b] = (fCenter >= 250.f && fCenter < 4000.f);
	}

	reset ();
}

//------------------------------------------------------------------------------
void AudioAnalyzer::reset ()
{
	std::memset (ring, 0, sizeof (ring));
	std::memset (linear, 0, sizeof (linear));
	std::memset (re, 0, sizeof (re));
	std::memset (im, 0, sizeof (im));
	std::memset (mag, 0, sizeof (mag));
	std::memset (bands, 0, sizeof (bands));
	std::memset (bandsPeak, 0, sizeof (bandsPeak));
	std::memset (prevRaw, 0, sizeof (prevRaw));
	std::memset (fluxHistory, 0, sizeof (fluxHistory));
	std::memset (intervals, 0, sizeof (intervals));
	std::memset (waveform, 0, sizeof (waveform));

	ringPos = 0;
	samplesSinceHop = 0;
	sumSq = sumL2 = sumR2 = sumLR = 0.0;
	hopPeak = 0.f;
	rms = peak = low = mid = high = centroid = flux = width = 0.f;
	fluxHistoryPos = fluxHistoryCount = 0;
	wasAboveThreshold = false;
	secondsSinceBeat = 10.0;
	beatStrength = 0.f;
	intervalPos = intervalCount = 0;
	bpm = 0.f;
	longRms = 0.f;
	signalSeconds = 0.f;
	secondsSinceAccent = 10.0;
	percOnset.reset ();
	hatOnset.reset ();
	melody = air = melodyLong = 0.f;
	// beatCount, accentCount e frameIndex continuam a contar (a interface usa-os para detetar mudanças)
}

//------------------------------------------------------------------------------
void AudioAnalyzer::setSensitivityDb (float db) noexcept
{
	sensitivityDb = std::clamp (db, -48.f, 48.f);
	sensitivityGain = std::pow (10.f, sensitivityDb / 20.f);
}

void AudioAnalyzer::setSmoothing (float amount01) noexcept
{
	smoothing = clamp01 (amount01);
}

//------------------------------------------------------------------------------
void AudioAnalyzer::pushAudio (const float* left, const float* right, int numSamples) noexcept
{
	for (int i = 0; i < numSamples; ++i)
	{
		float l = 0.f, r = 0.f;
		if (left)
		{
			l = left[i];
			r = right ? right[i] : l;
			// proteção contra valores inválidos vindos do host
			if (!std::isfinite (l)) l = 0.f;
			if (!std::isfinite (r)) r = 0.f;
		}
		const float m = 0.5f * (l + r);

		ring[ringPos] = m;
		ringPos = (ringPos + 1) & (kFFTSize - 1);

		sumSq += static_cast<double> (m) * m;
		sumL2 += static_cast<double> (l) * l;
		sumR2 += static_cast<double> (r) * r;
		sumLR += static_cast<double> (l) * r;
		const float a = std::max (std::fabs (l), std::fabs (r));
		if (a > hopPeak)
			hopPeak = a;

		if (++samplesSinceHop >= hopSize)
		{
			analyze ();
			samplesSinceHop = 0;
			sumSq = sumL2 = sumR2 = sumLR = 0.0;
			hopPeak = 0.f;
		}
	}
}

//------------------------------------------------------------------------------
void AudioAnalyzer::analyze () noexcept
{
	const float dt = static_cast<float> (hopSize / sampleRate);
	const float attack = smoothingCoef (kAttackSeconds, dt);
	const float releaseSeconds = 0.035f + smoothing * smoothing * 1.2f;
	const float release = smoothingCoef (releaseSeconds, dt);

	// 1) copiar o buffer circular para ordem linear (amostra mais antiga primeiro)
	for (int i = 0; i < kFFTSize; ++i)
		linear[i] = ring[(ringPos + i) & (kFFTSize - 1)];

	// 2) janela + FFT
	for (int i = 0; i < kFFTSize; ++i)
	{
		re[i] = linear[i] * window[i] * sensitivityGain;
		im[i] = 0.f;
	}
	fft.forward (re, im);

	// Magnitude normalizada: um seno de amplitude 1 dá ~1.0
	const float norm = 4.f / kFFTSize;
	double weightedSum = 0.0, magSum = 0.0;
	const float binHz = static_cast<float> (sampleRate / kFFTSize);
	for (int k = 0; k <= kFFTSize / 2; ++k)
	{
		const float m = std::sqrt (re[k] * re[k] + im[k] * im[k]) * norm;
		mag[k] = m;
		if (k > 0)
		{
			weightedSum += static_cast<double> (k * binHz) * m;
			magSum += m;
		}
	}

	// 3) bandas
	float groupSum[3] = {0.f, 0.f, 0.f};
	int groupCount[3] = {0, 0, 0};
	float fluxSum = 0.f, fluxWeight = 0.f;
	float lowFluxSum = 0.f;
	int lowFluxCount = 0;
	float percFlux = 0.f, hatFlux = 0.f, tonalSum = 0.f;
	int percN = 0, hatN = 0, tonalN = 0;
	const int maxBin = kFFTSize / 2;

	for (int b = 0; b < kNumBands; ++b)
	{
		const float lo = bandBinLo[b];
		const float hi = bandBinHi[b];
		float m = 0.f;

		const int first = static_cast<int> (std::ceil (lo));
		const int last = std::min (static_cast<int> (std::floor (hi)), maxBin);
		if (last >= first)
		{
			for (int k = first; k <= last; ++k)
				m = std::max (m, mag[k]);
		}
		else
		{
			// banda mais estreita que um bin: interpolar no centro
			const float c = std::min (0.5f * (lo + hi), static_cast<float> (maxBin - 1));
			const int k0 = static_cast<int> (c);
			const float f = c - k0;
			m = mag[k0] * (1.f - f) + mag[k0 + 1] * f;
		}

		const float raw = dbToNorm (ampToDb (m) + bandTiltDb[b]);

		// transientes (spectral flux), com mais peso nos graves para apanhar o kick
		const float w = (b < 16) ? 1.6f : 1.f;
		const float rise = std::max (0.f, raw - prevRaw[b]);
		fluxSum += rise * w;
		fluxWeight += w;
		if (bandIsKick[b])
		{
			lowFluxSum += rise;
			++lowFluxCount;
		}
		if (bandRole[b] == 1)
		{
			percFlux += rise;
			++percN;
		}
		else if (bandRole[b] == 2)
		{
			hatFlux += rise;
			++hatN;
		}
		if (bandIsTonal[b])
		{
			tonalSum += raw;
			++tonalN;
		}
		prevRaw[b] = raw;

		bands[b] = follow (bands[b], raw, attack, release);
		bandsPeak[b] = std::max (bands[b], bandsPeak[b] - dt * 0.45f);

		groupSum[bandGroup[b]] += raw;
		groupCount[bandGroup[b]]++;
	}

	auto groupAvg = [&] (int g) { return groupCount[g] > 0 ? groupSum[g] / groupCount[g] : 0.f; };
	low = follow (low, clamp01 (groupAvg (0) * 1.25f), attack, release);
	mid = follow (mid, clamp01 (groupAvg (1) * 1.25f), attack, release);
	high = follow (high, clamp01 (groupAvg (2) * 1.35f), attack, release);

	// 4) volume
	const float hopRms = static_cast<float> (std::sqrt (sumSq / std::max (1, hopSize))) * sensitivityGain;
	rms = follow (rms, clamp01 ((ampToDb (hopRms) + 60.f) / 60.f), attack, release);
	peak = std::max (clamp01 ((ampToDb (hopPeak * sensitivityGain) + 60.f) / 60.f), peak - dt * 1.2f);
	// volume "de fundo" lento (~4 s): serve de referência para detetar o drop
	// quanto tempo seguido há som (o volume de fundo só é fiável após uns segundos)
	if (rms > 0.12f)
		signalSeconds += dt;
	else if (rms < 0.05f)
		signalSeconds = 0.f;
	// nos primeiros segundos de som, o volume de fundo apanha-o depressa;
	// depois passa a mover-se devagar (~4 s) para servir de referência
	longRms += (rms - longRms) * smoothingCoef (signalSeconds < 3.f ? 0.3f : 4.0f, dt);

	// 5) brilho do som (centro espetral) em escala logarítmica
	float c01 = 0.f;
	if (magSum > 1.0e-7)
	{
		const float c = static_cast<float> (weightedSum / magSum);
		c01 = clamp01 (std::log2 (std::max (c, kMinFreq) / kMinFreq) / std::log2 (kMaxFreq / kMinFreq));
	}
	centroid = follow (centroid, c01, smoothingCoef (0.05f, dt), smoothingCoef (0.25f, dt));

	// 6) largura estéreo: 1 - correlação
	float w01 = 0.f;
	const double denom = std::sqrt (sumL2 * sumR2);
	if (denom > 1.0e-12)
	{
		const float corr = static_cast<float> (sumLR / denom);
		w01 = clamp01 ((1.f - corr) * 0.5f);
	}
	width = follow (width, w01, smoothingCoef (0.05f, dt), smoothingCoef (0.3f, dt));

	// 7) transientes e beats
	const float fluxNow = (fluxWeight > 0.f) ? fluxSum / fluxWeight : 0.f;
	flux = follow (flux, clamp01 (fluxNow * 4.f), 1.f, smoothingCoef (0.08f, dt));
	// os beats seguem o kick/baixo (não os hi-hats): só bandas graves
	detectBeat (lowFluxCount > 0 ? lowFluxSum / lowFluxCount : fluxNow, dt);

	// 7b) os outros elementos: percussão, hi-hats, melodia e "ar"
	const bool loud = rms > 0.10f;
	const float pfRaw = percN > 0 ? percFlux / percN : 0.f;
	const float hfRaw = hatN > 0 ? hatFlux / hatN : 0.f;
	// separar pela forma do som: a caixa tem mais 1–5 kHz, o hi-hat mais > 6 kHz
	const float pf = std::max (0.f, pfRaw - 0.8f * hfRaw);
	const float hf = std::max (0.f, hfRaw - 0.5f * pfRaw);
	percOnset.feed (pf, dt, 1.6f, 0.010f, 0.13f, loud);
	hatOnset.feed (hf, dt, 1.4f, 0.008f, 0.05f, loud);
	// melodia: energia tonal acima do seu nível médio lento (sobe quando entra a voz / o synth)
	const float tonal = tonalN > 0 ? tonalSum / tonalN : 0.f;
	melodyLong += (tonal - melodyLong) * smoothingCoef (6.0f, dt);
	const float melTarget = clamp01 (tonal * 1.3f * 0.6f + std::max (0.f, tonal - melodyLong) * 2.5f);
	melody = follow (melody, melTarget, smoothingCoef (0.08f, dt), smoothingCoef (0.5f, dt));
	// ar / efeitos: movimento contínuo nos agudos (risers, ruído, reverbs que abrem)
	air = follow (air, clamp01 (hf * 6.0f + std::max (0.f, high - 0.35f)), smoothingCoef (0.05f, dt), smoothingCoef (0.35f, dt));

	// 8) forma de onda estabilizada
	buildWaveform (linear);

	// 9) publicar para a interface
	VisualFrame& f = output.writeBuffer ();
	std::memcpy (f.bands, bands, sizeof (bands));
	std::memcpy (f.bandsPeak, bandsPeak, sizeof (bandsPeak));
	std::memcpy (f.waveform, waveform, sizeof (waveform));
	f.rms = rms;
	f.peak = peak;
	f.low = low;
	f.mid = mid;
	f.high = high;
	f.centroid = centroid;
	f.flux = flux;
	f.stereoWidth = width;
	f.beatCount = beatCount;
	f.beatStrength = beatStrength;
	f.bpmEstimate = bpm;
	f.accentCount = accentCount;
	f.percCount = percOnset.count;
	f.percStrength = percOnset.strength;
	f.hatCount = hatOnset.count;
	f.hatStrength = hatOnset.strength;
	f.melody = melody;
	f.air = air;
	f.hostTransportValid = transport.valid;
	f.hostPlaying = transport.playing;
	f.hostTempo = transport.tempo;
	f.hostQuarters = transport.quarters;
	f.hostBarStart = transport.barStart;
	f.hostBarLength = transport.barLength;
	f.hostWallTime = transport.wallTime;
	f.frameIndex = ++frameIndex;
	f.sampleRate = static_cast<float> (sampleRate);
	output.publish ();
}

//------------------------------------------------------------------------------
void AudioAnalyzer::detectBeat (float fluxNow, float hopSeconds) noexcept
{
	secondsSinceBeat += hopSeconds;
	secondsSinceAccent += hopSeconds;

	// média e desvio padrão do histórico recente
	float mean = 0.f, var = 0.f;
	const int n = fluxHistoryCount;
	if (n > 0)
	{
		for (int i = 0; i < n; ++i)
			mean += fluxHistory[i];
		mean /= n;
		for (int i = 0; i < n; ++i)
		{
			const float d = fluxHistory[i] - mean;
			var += d * d;
		}
		var /= n;
	}
	const float stdDev = std::sqrt (var);
	const float threshold = mean + 1.5f * stdDev + 0.012f;

	const bool above = (n >= kHistory / 2) && (fluxNow > threshold);
	const bool loudEnough = rms > 0.12f;

	if (above && !wasAboveThreshold && loudEnough && secondsSinceBeat >= kMinBeatGap)
	{
		// guardar intervalo para estimar BPM
		if (secondsSinceBeat < 2.0)
		{
			intervals[intervalPos] = static_cast<float> (secondsSinceBeat);
			intervalPos = (intervalPos + 1) % kIntervals;
			intervalCount = std::min (intervalCount + 1, kIntervals);

			if (intervalCount >= 4)
			{
				float sorted[kIntervals];
				std::memcpy (sorted, intervals, sizeof (float) * intervalCount);
				std::sort (sorted, sorted + intervalCount);
				float median = sorted[intervalCount / 2];
				if (median > 0.f)
				{
					float b = 60.f / median;
					while (b < 70.f) b *= 2.f;
					while (b > 180.f) b *= 0.5f;
					bpm = (bpm <= 0.f) ? b : bpm + (b - bpm) * 0.3f;
				}
			}
		}

		// Acento forte: beat depois de uma pausa, ou salto grande de energia (drop)
		const bool afterRest = secondsSinceBeat >= 1.2;
		const bool energyJump = (signalSeconds > 3.f) && (rms > longRms + 0.12f) && (rms > longRms * 1.25f);
		if ((afterRest || energyJump) && secondsSinceAccent >= 1.5)
		{
			++accentCount;
			secondsSinceAccent = 0.0;
			longRms = rms; // nova referência: o nível do drop passa a ser o "normal"
		}

		secondsSinceBeat = 0.0;
		++beatCount;
		beatStrength = clamp01 (0.35f + (fluxNow - mean) / (4.f * stdDev + 0.05f));
	}
	wasAboveThreshold = above;

	fluxHistory[fluxHistoryPos] = fluxNow;
	fluxHistoryPos = (fluxHistoryPos + 1) % kHistory;
	fluxHistoryCount = std::min (fluxHistoryCount + 1, kHistory);
}

//------------------------------------------------------------------------------
void AudioAnalyzer::Onset::feed (float x, float dt, float k, float floorV, float minGap, bool loud) noexcept
{
	since += dt;
	float mean = 0.f, var = 0.f;
	if (filled > 0)
	{
		for (int i = 0; i < filled; ++i)
			mean += hist[i];
		mean /= filled;
		for (int i = 0; i < filled; ++i)
			var += (hist[i] - mean) * (hist[i] - mean);
		var /= filled;
	}
	const float sd = std::sqrt (var);
	const bool nowAbove = filled >= kHistory / 2 && x > mean + k * sd + floorV;
	if (nowAbove && !above && loud && since >= minGap)
	{
		since = 0.0;
		++count;
		strength = clamp01 (0.35f + (x - mean) / (4.f * sd + 0.04f));
	}
	above = nowAbove;
	hist[pos] = x;
	pos = (pos + 1) % kHistory;
	filled = std::min (filled + 1, kHistory);
}

//------------------------------------------------------------------------------
void AudioAnalyzer::buildWaveform (const float* lin) noexcept
{
	// Mostramos ~1024 amostras (decimadas para 256 pontos). Para a onda não
	// "tremer", começamos num cruzamento por zero a subir (como um osciloscópio).
	constexpr int kSpan = 1024;
	constexpr int kDecim = kSpan / kWaveformSize;
	constexpr int kSearch = 512;

	int start = kFFTSize - kSpan;
	for (int i = kFFTSize - kSpan; i > kFFTSize - kSpan - kSearch; --i)
	{
		if (lin[i - 1] < 0.f && lin[i] >= 0.f)
		{
			start = i;
			break;
		}
	}

	for (int p = 0; p < kWaveformSize; ++p)
	{
		float acc = 0.f;
		const int base = start + p * kDecim;
		for (int k = 0; k < kDecim; ++k)
		{
			const int idx = std::min (base + k, kFFTSize - 1);
			acc += lin[idx];
		}
		// soft clip para nunca sair de -1..1
		waveform[p] = std::tanh ((acc / kDecim) * sensitivityGain * 1.5f);
	}
}

//------------------------------------------------------------------------------
bool AudioAnalyzer::fetchLatest (VisualFrame& out) noexcept
{
	if (!output.fetch ())
		return false;
	out = output.readBuffer ();
	return true;
}

} // namespace Mugen
