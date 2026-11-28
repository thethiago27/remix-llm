// Banco de filtros Mel (Slaney/HTK), melspectrogram e power_to_db do librosa 0.11.0.
#pragma once

#include <cstddef>
#include <optional>
#include <vector>

#include "dsp/stft.hpp"

namespace remix::librosa {

struct MatrizFloat {
    std::size_t linhas = 0;
    std::size_t colunas = 0;
    std::vector<float> dados;  // ordem C: dados[linha * colunas + coluna]

    MatrizFloat() = default;
    MatrizFloat(std::size_t l, std::size_t c, float valor = 0.0f)
        : linhas(l), colunas(c), dados(l * c, valor) {}

    float &em(std::size_t r, std::size_t c) { return dados[r * colunas + c]; }
    const float &em(std::size_t r, std::size_t c) const { return dados[r * colunas + c]; }
};

struct OpcoesMel {
    double sr = 22050.0;
    int n_fft = 2048;
    int hop_length = 512;
    int n_mels = 128;
    double fmin = 0.0;
    std::optional<double> fmax = std::nullopt;  // padrão: sr / 2
    double power = 2.0;
    bool htk = false;
    bool norm_slaney = true;  // true -> "slaney", false -> sem normalização (triângulos de pico 1)
};

struct OpcoesPowerToDb {
    double ref = 1.0;
    bool ref_max = false;  // equivale a ref=np.max
    double amin = 1e-10;
    std::optional<double> top_db = 80.0;
};

// librosa.filters.mel(..., dtype=np.float32) -> forma (n_mels, 1 + n_fft / 2)
MatrizFloat mel_filterbank(double sr, int n_fft, int n_mels = 128, double fmin = 0.0,
                           std::optional<double> fmax = std::nullopt, bool htk = false, bool norm_slaney = true);

// librosa.feature.melspectrogram(y=y, ...) -> forma (n_mels, n_frames), float32
MatrizFloat melspectrogram(const float *y, std::size_t n, const OpcoesMel &op = {});

// Aplica mel_filterbank sobre a STFT já calculada (|S|^power).
MatrizFloat melspectrogram_de_stft(const dsp::MatrizEspectral &S, const OpcoesMel &op = {});

// librosa.power_to_db(S, ref=..., amin=1e-10, top_db=80.0), float32
MatrizFloat power_to_db(const MatrizFloat &S, const OpcoesPowerToDb &op = {});

}  // namespace remix::librosa
