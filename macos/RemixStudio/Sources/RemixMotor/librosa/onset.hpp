// onset_strength, onset_detect, peak_pick, onset_backtrack, match_events e localmin do librosa 0.11.0.
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

#include "librosa/mel.hpp"

namespace remix::librosa {

enum class AgregacaoOnset { media, mediana };

struct OpcoesOnsetStrength {
    double sr = 22050.0;
    int n_fft = 2048;
    int hop_length = 512;
    int lag = 1;
    int max_size = 1;
    bool detrend = false;
    bool center = true;
    int n_mels = 128;
    double fmin = 0.0;
    std::optional<double> fmax = std::nullopt;  // padrão: 0.5 * sr
    AgregacaoOnset agregacao = AgregacaoOnset::media;
};

struct OpcoesOnsetDetect {
    double sr = 22050.0;
    int hop_length = 512;
    bool backtrack = false;
    bool normalize = true;
    std::optional<int> pre_max = std::nullopt;
    std::optional<int> post_max = std::nullopt;
    std::optional<int> pre_avg = std::nullopt;
    std::optional<int> post_avg = std::nullopt;
    std::optional<float> delta = std::nullopt;
    std::optional<int> wait = std::nullopt;
};

// librosa.onset.onset_strength(y=y, sr=sr, ...)
std::vector<float> onset_strength(const float *y, std::size_t n, const OpcoesOnsetStrength &op = {});

// librosa.onset.onset_strength(S=S_db, ...) a partir de um espectrograma já em dB (mel ou outro).
std::vector<float> onset_strength_de_espectrograma(const MatrizFloat &S_db, int n_fft = 2048, int hop_length = 512,
                                                   int lag = 1, int max_size = 1, bool detrend = false,
                                                   bool center = true,
                                                   AgregacaoOnset agregacao = AgregacaoOnset::media);

// librosa.util.peak_pick(x, pre_max, post_max, pre_avg, post_avg, delta, wait, sparse=True)
std::vector<std::int64_t> peak_pick(const float *x, std::size_t n, int pre_max, int post_max, int pre_avg,
                                    int post_avg, float delta, int wait);
std::vector<std::int64_t> peak_pick(const double *x, std::size_t n, int pre_max, int post_max, int pre_avg,
                                    int post_avg, float delta, int wait);

// librosa.onset.onset_detect(onset_envelope=..., ...)
std::vector<std::int64_t> onset_detect(const std::vector<float> &onset_envelope, const OpcoesOnsetDetect &op = {},
                                       const std::vector<float> *energy = nullptr);

// librosa.util.match_events(events_from, events_to, left=True, right=True)
std::vector<std::int64_t> match_events(const std::vector<std::int64_t> &events_from,
                                       const std::vector<std::int64_t> &events_to, bool left = true,
                                       bool right = true);

// librosa.onset.onset_backtrack(events, energy)
std::vector<std::int64_t> onset_backtrack(const std::vector<std::int64_t> &events,
                                          const std::vector<float> &energy);

// librosa.util.localmin(x) ao longo de um vetor 1-D
std::vector<bool> localmin(const double *x, std::size_t n);

}  // namespace remix::librosa
