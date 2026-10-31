// =============================================================================
//  Mugen Visualizer — FFT (Transformada Rápida de Fourier)
//
//  Implementação radix-2 iterativa, sem dependências externas, para que o
//  código seja igual em Mac e Windows. Tamanho fixo em tempo de compilação;
//  as tabelas são calculadas uma vez no construtor (nunca na thread de áudio).
// =============================================================================
#pragma once

#include <cmath>
#include <cstdint>

namespace Mugen {

template <int N>
class FFT
{
	static_assert (N >= 8 && (N & (N - 1)) == 0, "O tamanho da FFT tem de ser potência de 2");

public:
	static constexpr int size = N;

	FFT ()
	{
		int bits = 0;
		while ((1 << bits) < N)
			++bits;

		for (int i = 0; i < N; ++i)
		{
			int r = 0;
			for (int b = 0; b < bits; ++b)
				if (i & (1 << b))
					r |= 1 << (bits - 1 - b);
			bitReverse[i] = r;
		}

		const double twoPi = 6.283185307179586476925286766559;
		for (int i = 0; i < N / 2; ++i)
		{
			cosTable[i] = static_cast<float> (std::cos (twoPi * i / N));
			sinTable[i] = static_cast<float> (-std::sin (twoPi * i / N));
		}
	}

	// Transforma re/im no próprio lugar (tamanho N).
	void forward (float* re, float* im) const noexcept
	{
		// 1) reordenar por bit-reverse
		for (int i = 0; i < N; ++i)
		{
			const int j = bitReverse[i];
			if (j > i)
			{
				float t = re[i]; re[i] = re[j]; re[j] = t;
				t = im[i]; im[i] = im[j]; im[j] = t;
			}
		}

		// 2) borboletas
		for (int len = 2; len <= N; len <<= 1)
		{
			const int half = len >> 1;
			const int step = N / len;
			for (int start = 0; start < N; start += len)
			{
				for (int k = 0; k < half; ++k)
				{
					const float wr = cosTable[k * step];
					const float wi = sinTable[k * step];
					const int a = start + k;
					const int b = a + half;
					const float xr = re[b] * wr - im[b] * wi;
					const float xi = re[b] * wi + im[b] * wr;
					re[b] = re[a] - xr;
					im[b] = im[a] - xi;
					re[a] += xr;
					im[a] += xi;
				}
			}
		}
	}

private:
	int bitReverse[N];
	float cosTable[N / 2];
	float sinTable[N / 2];
};

} // namespace Mugen
