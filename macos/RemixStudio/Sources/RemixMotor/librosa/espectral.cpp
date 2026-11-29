#include "librosa/espectral.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <limits>
#include <numbers>

#include "comum/erros.hpp"
#include "dsp/stft.hpp"

namespace remix::librosa {
namespace {

constexpr int N_FFT = 2048;
constexpr int HOP = 512;
constexpr int KERNEL = 31;

long refletir(long i, long n) {  // scipy.ndimage mode="reflect": d c b a | a b c d | d c b a
    if (n == 1) return 0;
    const long periodo = 2 * n;
    i %= periodo;
    if (i < 0) i += periodo;
    return i < n ? i : periodo - i - 1;
}

// median_filter(S, size) ao longo do tempo (eixo das colunas) ou da frequência (eixo das linhas)
MatrizFloat mediana(const MatrizFloat &S, bool ao_longo_do_tempo) {
    MatrizFloat saida(S.linhas, S.colunas);
    const long meio = KERNEL / 2;
    float janela[KERNEL];
    if (ao_longo_do_tempo) {
        const auto n = static_cast<long>(S.colunas);
        for (std::size_t f = 0; f < S.linhas; ++f) {
            for (long t = 0; t < n; ++t) {
                for (long k = 0; k < KERNEL; ++k) janela[k] = S.em(f, static_cast<std::size_t>(refletir(t + k - meio, n)));
                std::nth_element(janela, janela + meio, janela + KERNEL);
                saida.em(f, static_cast<std::size_t>(t)) = janela[meio];
            }
        }
    } else {
        const auto n = static_cast<long>(S.linhas);
        for (std::size_t t = 0; t < S.colunas; ++t) {
            for (long f = 0; f < n; ++f) {
                for (long k = 0; k < KERNEL; ++k) janela[k] = S.em(static_cast<std::size_t>(refletir(f + k - meio, n)), t);
                std::nth_element(janela, janela + meio, janela + KERNEL);
                saida.em(static_cast<std::size_t>(f), t) = janela[meio];
            }
        }
    }
    return saida;
}

// util.softmask(X, X_ref, power=2, split_zeros) em float32
float mascara_suave(float x, float ref, bool dividir_zeros) {
    float z = std::max(x, ref);
    const bool ruim = z < std::numeric_limits<float>::min();
    if (ruim) z = 1.0f;
    if (ruim) return dividir_zeros ? 0.5f : 0.0f;
    const float m = (x / z) * (x / z);
    const float r = (ref / z) * (ref / z);
    return m / (m + r);
}

}  // namespace

MatrizFloat mfcc(const float *y, std::size_t n, double sr, int n_mfcc) {
    OpcoesMel op;
    op.sr = sr;
    const MatrizFloat S = power_to_db(melspectrogram(y, n, op));
    const std::size_t N = S.linhas;
    std::vector<double> base(static_cast<std::size_t>(n_mfcc) * N);
    for (int k = 0; k < n_mfcc; ++k) {
        const double escala = std::sqrt((k == 0 ? 1.0 : 2.0) / static_cast<double>(N));
        for (std::size_t i = 0; i < N; ++i) {
            base[static_cast<std::size_t>(k) * N + i] =
                escala * std::cos(std::numbers::pi * (2.0 * static_cast<double>(i) + 1.0) * k / (2.0 * static_cast<double>(N)));
        }
    }
    MatrizFloat M(static_cast<std::size_t>(n_mfcc), S.colunas);
    for (std::size_t t = 0; t < S.colunas; ++t) {
        for (int k = 0; k < n_mfcc; ++k) {
            double acc = 0.0;
            for (std::size_t i = 0; i < N; ++i) acc += base[static_cast<std::size_t>(k) * N + i] * S.em(i, t);
            M.em(static_cast<std::size_t>(k), t) = static_cast<float>(acc);
        }
    }
    return M;
}

std::vector<float> harmonic(const float *y, std::size_t n, double margin) {
    if (margin < 1.0) throw ErroDeEntrada("Margens precisam ser >= 1.0.");
    auto D = dsp::stft(y, n, N_FFT, HOP);
    MatrizFloat mag(D.frequencias, D.quadros);
    for (std::size_t f = 0; f < D.frequencias; ++f) {
        for (std::size_t t = 0; t < D.quadros; ++t) mag.em(f, t) = std::abs(D.em(f, t));
    }
    const MatrizFloat harm = mediana(mag, true);
    const MatrizFloat perc = mediana(mag, false);
    const bool dividir_zeros = margin == 1.0;
    const auto m = static_cast<float>(margin);
    for (std::size_t f = 0; f < D.frequencias; ++f) {
        for (std::size_t t = 0; t < D.quadros; ++t) {
            const float magnitude = mag.em(f, t);
            const bool zero = magnitude == 0.0f;  // magphase: fase 1+0j onde a magnitude é 0
            const float divisor = magnitude + (zero ? 1.0f : 0.0f);
            const std::complex<float> d = D.em(f, t);
            const std::complex<float> fase(d.real() / divisor + (zero ? 1.0f : 0.0f), d.imag() / divisor);
            const float mascara = mascara_suave(harm.em(f, t), perc.em(f, t) * m, dividir_zeros);
            const float sm = magnitude * mascara;
            D.em(f, t) = std::complex<float>(sm * fase.real(), sm * fase.imag());
        }
    }
    return dsp::istft(D, N_FFT, HOP, n);
}

}  // namespace remix::librosa
