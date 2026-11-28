// Loudness integrado, porta do pyloudnorm 0.2.0 (`Meter(rate).integrated_loudness`): filtro K da BS.1770 e as duas portas (absoluta
// de -70 LUFS e relativa de -10 LU). O cálculo é em float64, como o NumPy promove depois do `lfilter` (os fixtures do Python usam
// float64; para áudio float32 a diferença é da ordem de 1e-6 LU, abaixo da tolerância de 0,01 LU).
#pragma once

#include <array>
#include <optional>
#include <vector>

#include "comum/audio.hpp"

namespace remix {

struct Biquad {
    std::array<double, 3> b, a;  // normalizados por a0, como IIRfilter.generate_coefficients
};

// IIRfilter(G, Q, fc, rate, tipo).generate_coefficients() para 'high_shelf' e 'high_pass' (os dois do filtro "K-weighting").
Biquad iir_high_shelf(double G, double Q, double fc, double taxa);
Biquad iir_high_pass(double G, double Q, double fc, double taxa);

// Meter.integrated_loudness. `canais` em float64, 1 a 5 canais (ganhos 1, 1, 1, 1,41, 1,41). nullopt equivale ao -inf do Python.
// Lança ErroDeEntrada("Audio must have length greater than the block size.") abaixo de 0,4 s e para mais de 5 canais.
std::optional<double> lufs_integrado(const std::vector<std::vector<double>> &canais, double taxa);
std::optional<double> lufs_integrado(const Audio &audio);

}  // namespace remix
