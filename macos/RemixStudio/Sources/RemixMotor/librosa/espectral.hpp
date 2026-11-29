// mfcc e effects.harmonic (HPSS) do librosa 0.11.0 (tarefa 18.3).
#pragma once

#include <cstddef>
#include <vector>

#include "librosa/mel.hpp"

namespace remix::librosa {

// librosa.feature.mfcc(y=y, sr=sr, n_mfcc=...): power_to_db(melspectrogram) e DCT-II ortonormal; forma (n_mfcc, n_frames), float32.
MatrizFloat mfcc(const float *y, std::size_t n, double sr = 22050.0, int n_mfcc = 20);

// librosa.effects.harmonic(y, margin=...): STFT de 2048/512, medianas de 31 pontos (tempo e frequência, borda refletida),
// máscara suave com potência 2 e ISTFT com o comprimento de y.
std::vector<float> harmonic(const float *y, std::size_t n, double margin = 1.0);

}  // namespace remix::librosa
