// autocorrelate, tempograma, tempo e beat_track do librosa 0.11.0 (tarefa 18.1).
#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <vector>

namespace remix::librosa {

// librosa.autocorrelate(y): autocorrelação linear pelos espectros de potência, em double (o NumPy faz em float32 quando y é float32;
// a diferença fica abaixo de 1e-6 relativo).
std::vector<double> autocorrelate(const std::vector<float> &y, std::optional<std::size_t> max_size = std::nullopt);

// librosa.feature.tempo(onset_envelope=..., sr, hop_length, start_bpm) com os padrões (ac_size 8 s, std_bpm 1, max_tempo 320, média no tempo).
double tempo(const std::vector<float> &onset_envelope, double sr = 22050.0, int hop_length = 512, double start_bpm = 120.0);

struct ResultadoBeat {
    double tempo = 0.0;
    std::vector<std::int64_t> batidas;  // frames
};

// librosa.beat.beat_track(onset_envelope=..., bpm=..., tightness=100, trim=True), units="frames".
ResultadoBeat beat_track_de_envelope(const std::vector<float> &onset_envelope, double sr = 22050.0, int hop_length = 512,
                                     std::optional<double> bpm = std::nullopt, double tightness = 100.0, bool trim = true);

// librosa.beat.beat_track(y=y, sr=sr[, bpm=bpm], units="time"): o envelope usa agregação por mediana. `tempo` devolve o BPM usado.
struct ResultadoBeatTempo {
    double tempo = 0.0;
    std::vector<double> batidas;  // segundos
};
ResultadoBeatTempo beat_track(const float *y, std::size_t n, double sr = 22050.0, int hop_length = 512,
                              std::optional<double> bpm = std::nullopt);

}  // namespace remix::librosa
