// STFT e ISTFT como o librosa 0.11 (Hann periódica, center=True, pad_mode="constant"), em float32.
#pragma once

#include <complex>
#include <cstddef>
#include <vector>

namespace remix::dsp {

struct MatrizEspectral {
    std::size_t frequencias = 0, quadros = 0;
    std::vector<std::complex<float>> dados;  // dados[f * quadros + t]
    std::complex<float> &em(std::size_t f, std::size_t t) { return dados[f * quadros + t]; }
    const std::complex<float> &em(std::size_t f, std::size_t t) const { return dados[f * quadros + t]; }
};

// librosa.stft(y, n_fft, hop_length, window="hann", center=True, pad_mode="constant")
MatrizEspectral stft(const float *y, std::size_t n, std::size_t n_fft, std::size_t hop);
// librosa.istft(S, hop_length, window="hann", center=True, length=comprimento)
std::vector<float> istft(const MatrizEspectral &S, std::size_t n_fft, std::size_t hop, std::size_t comprimento);

}  // namespace remix::dsp
