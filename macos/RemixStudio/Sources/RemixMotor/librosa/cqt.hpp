// CQT, croma, afinação e piptrack do librosa 0.11.0 (tarefa 18.2). Só o caso que a análise usa: janela Hann, gamma = 0,
// filter_scale = 1, norm = 1, sparsity = 0,01, pad_mode "constant" e decimação por oitava com soxr HQ.
#pragma once

#include <cstddef>
#include <optional>
#include <vector>

#include "librosa/mel.hpp"

namespace remix::librosa {

struct OpcoesCqt {
    double sr = 22050.0;
    int hop_length = 512;
    std::optional<double> fmin = std::nullopt;  // padrão: C1
    int n_bins = 84;
    int bins_per_octave = 12;
    std::optional<double> tuning = 0.0;  // nullopt: estimate_tuning(bins_per_octave)
    double sparsity = 0.01;
};

// np.abs(librosa.cqt(y, ...)): forma (n_bins, n_frames), float32.
MatrizFloat cqt_magnitude(const float *y, std::size_t n, const OpcoesCqt &op = {});

struct OpcoesChromaCqt {
    double sr = 22050.0;
    int hop_length = 512;
    std::optional<double> fmin = std::nullopt;  // padrão: C1
    bool normalizar = true;                     // norm=np.inf (true) ou None (false)
    std::optional<double> tuning = std::nullopt;
    int n_chroma = 12;
    int n_octaves = 7;
    int bins_per_octave = 36;
};

// librosa.feature.chroma_cqt(y=y, ...): forma (12, n_frames), float32. `tuning_usado` recebe a afinação (fração de bin) aplicada.
MatrizFloat chroma_cqt(const float *y, std::size_t n, const OpcoesChromaCqt &op = {}, double *tuning_usado = nullptr);

// librosa.pitch_tuning(frequencies, resolution=0.01, bins_per_octave)
double pitch_tuning(const std::vector<float> &frequencias, double resolution = 0.01, int bins_per_octave = 12);

struct ResultadoPiptrack {
    MatrizFloat pitches, mags;
};
// librosa.piptrack(y=y, sr=sr, n_fft=2048, hop_length=n_fft/4, fmin=150, fmax=4000, threshold=0.1)
ResultadoPiptrack piptrack(const float *y, std::size_t n, double sr = 22050.0, int n_fft = 2048);

// librosa.estimate_tuning(y=y, sr=sr, bins_per_octave=...)
double estimate_tuning(const float *y, std::size_t n, double sr = 22050.0, int bins_per_octave = 12);

}  // namespace remix::librosa
