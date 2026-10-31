// =============================================================================
//  Mugen Visualizer — Triple buffer sem bloqueios (lock-free)
//
//  Permite que a thread de áudio (tempo real) publique dados para a interface
//  sem NUNCA esperar por ela, e sem a interface ler dados a meio de serem
//  escritos.
//
//  Três cópias: uma onde o áudio escreve, uma onde a interface lê, e uma
//  "do meio" que é trocada atomicamente. Um único escritor e um único leitor.
// =============================================================================
#pragma once

#include <atomic>
#include <cstdint>

namespace Mugen {

template <typename T>
class TripleBuffer
{
public:
	TripleBuffer () = default;
	TripleBuffer (const TripleBuffer&) = delete;
	TripleBuffer& operator= (const TripleBuffer&) = delete;

	// ---- lado do ESCRITOR (thread de áudio) --------------------------------
	T& writeBuffer () noexcept { return buffers[writeIndex]; }

	// Publica o buffer escrito; o escritor recebe outro buffer livre.
	void publish () noexcept
	{
		const uint32_t previous = middle.exchange (writeIndex | kDirtyBit, std::memory_order_acq_rel);
		writeIndex = previous & kIndexMask;
	}

	// ---- lado do LEITOR (interface) ----------------------------------------
	// Devolve true se havia dados novos (e passa a lê-los).
	bool fetch () noexcept
	{
		if ((middle.load (std::memory_order_acquire) & kDirtyBit) == 0)
			return false;
		const uint32_t previous = middle.exchange (readIndex, std::memory_order_acq_rel);
		readIndex = previous & kIndexMask;
		return true;
	}

	const T& readBuffer () const noexcept { return buffers[readIndex]; }

private:
	static constexpr uint32_t kDirtyBit = 4u;
	static constexpr uint32_t kIndexMask = 3u;

	T buffers[3] {};
	std::atomic<uint32_t> middle {1u};
	uint32_t writeIndex = 0u; // só usado pelo escritor
	uint32_t readIndex = 2u;  // só usado pelo leitor
};

} // namespace Mugen
