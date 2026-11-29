// FFT complexa em float64 (radix-2 iterativa) para as portas do librosa que o NumPy faz em double (autocorrelação do tempograma, filtros do CQT).
// `n` precisa ser potência de 2. A inversa já divide por n, como np.fft.ifft.
#pragma once

#include <complex>
#include <cstddef>
#include <vector>

namespace remix::librosa {

using Complexo64 = std::complex<double>;

std::size_t proxima_potencia_de_2(std::size_t n);
void fft64(std::vector<Complexo64> &a, bool inversa = false);

}  // namespace remix::librosa
