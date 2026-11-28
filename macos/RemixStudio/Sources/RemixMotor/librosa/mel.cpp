#include "librosa/mel.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

#include "comum/erros.hpp"
#include "librosa/conversoes.hpp"

namespace remix::librosa {

MatrizFloat mel_filterbank(double sr, int n_fft, int n_mels, double fmin, std::optional<double> fmax, bool htk,
                           bool norm_slaney) {
    if (sr <= 0.0 || n_fft <= 0 || n_mels <= 0) {
        throw ErroDeEntrada("mel_filterbank: sr, n_fft e n_mels precisam ser positivos.");
    }
    const double fmax_efetivo = fmax.value_or(sr / 2.0);
    if (fmin < 0.0 || fmax_efetivo < fmin) {
        throw ErroDeEntrada("mel_filterbank: faixa [fmin, fmax] inválida.");
    }

    const std::size_t n_freqs = static_cast<std::size_t>(1 + n_fft / 2);
    const auto fftfreqs = fft_frequencies(sr, n_fft);
    const auto mel_f = mel_frequencies(n_mels + 2, fmin, fmax_efetivo, htk);

    MatrizFloat weights(static_cast<std::size_t>(n_mels), n_freqs, 0.0f);
    for (int i = 0; i < n_mels; ++i) {
        const std::size_t ui = static_cast<std::size_t>(i);
        const double fdiff_lo = mel_f[ui + 1] - mel_f[ui];
        const double fdiff_hi = mel_f[ui + 2] - mel_f[ui + 1];
        const double enorm = norm_slaney ? (2.0 / (mel_f[ui + 2] - mel_f[ui])) : 1.0;

        for (std::size_t f = 0; f < n_freqs; ++f) {
            const double lower = (fftfreqs[f] - mel_f[ui]) / fdiff_lo;       // -(mel_f[i] - fftfreqs[f]) / fdiff[i]
            const double upper = (mel_f[ui + 2] - fftfreqs[f]) / fdiff_hi;   // (mel_f[i+2] - fftfreqs[f]) / fdiff[i+1]
            const double tri = std::max(0.0, std::min(lower, upper));
            // Em librosa: weights[i] é float32 e depois weights *= enorm[:, None] (enorm float64)
            const float w_f32 = static_cast<float>(tri);
            weights.em(ui, f) = static_cast<float>(static_cast<double>(w_f32) * enorm);
        }
    }
    return weights;
}

MatrizFloat melspectrogram_de_stft(const dsp::MatrizEspectral &S, const OpcoesMel &op) {
    const int n_fft = static_cast<int>((S.frequencias - 1) * 2);
    const auto mel_basis = mel_filterbank(op.sr, n_fft, op.n_mels, op.fmin, op.fmax, op.htk, op.norm_slaney);
    const std::size_t n_mels = mel_basis.linhas;
    const std::size_t n_freqs = S.frequencias;
    const std::size_t n_frames = S.quadros;

    // Potência do espectrograma: |S|^power em float32 (para power=2, re^2 + im^2 direto)
    std::vector<float> pot(n_freqs * n_frames);
    const bool pot2 = (op.power == 2.0);
    const bool pot1 = (op.power == 1.0);
    for (std::size_t idx = 0; idx < pot.size(); ++idx) {
        const float re = S.dados[idx].real();
        const float im = S.dados[idx].imag();
        if (pot2) {
            pot[idx] = re * re + im * im;
        } else if (pot1) {
            pot[idx] = std::hypot(re, im);
        } else {
            pot[idx] = static_cast<float>(std::pow(static_cast<double>(std::hypot(re, im)), op.power));
        }
    }

    // Multiplicação esparsa: cada banda mel só tem pesos não nulos num intervalo contíguo de bins FFT.
    // Acumula linha-por-linha sobre `t` contíguo (vetorização SIMD natural e >50x mais rápido que denso).
    MatrizFloat saida(n_mels, n_frames, 0.0f);
    for (std::size_t m = 0; m < n_mels; ++m) {
        float *dst = &saida.dados[m * n_frames];
        const float *w_row = &mel_basis.dados[m * n_freqs];
        for (std::size_t f = 0; f < n_freqs; ++f) {
            const float w = w_row[f];
            if (w == 0.0f) continue;
            const float *src = &pot[f * n_frames];
            for (std::size_t t = 0; t < n_frames; ++t) {
                dst[t] += w * src[t];
            }
        }
    }
    return saida;
}

MatrizFloat melspectrogram(const float *y, std::size_t n, const OpcoesMel &op) {
    if (op.n_fft < 2 || op.hop_length < 1) {
        throw ErroDeEntrada("melspectrogram: n_fft e hop_length inválidos.");
    }
    const auto S = dsp::stft(y, n, static_cast<std::size_t>(op.n_fft), static_cast<std::size_t>(op.hop_length));
    return melspectrogram_de_stft(S, op);
}

MatrizFloat power_to_db(const MatrizFloat &S, const OpcoesPowerToDb &op) {
    if (op.amin <= 0.0) throw ErroDeEntrada("power_to_db: amin precisa ser estritamente positivo.");
    if (op.top_db.has_value() && *op.top_db < 0.0) {
        throw ErroDeEntrada("power_to_db: top_db não pode ser negativo.");
    }

    MatrizFloat saida(S.linhas, S.colunas, 0.0f);
    if (S.dados.empty()) return saida;

    double ref_val = std::abs(op.ref);
    if (op.ref_max) {
        float mx = S.dados[0];
        for (float v : S.dados) {
            if (v > mx) mx = v;
        }
        ref_val = static_cast<double>(mx);
    }

    const float amin_f = static_cast<float>(op.amin);
    const float ref_db = static_cast<float>(10.0 * std::log10(std::max(op.amin, ref_val)));

    float max_db = -std::numeric_limits<float>::infinity();
    for (std::size_t i = 0; i < S.dados.size(); ++i) {
        const float mag = std::max(amin_f, S.dados[i]);
        const float db = 10.0f * std::log10(mag) - ref_db;
        saida.dados[i] = db;
        if (db > max_db) max_db = db;
    }

    if (op.top_db.has_value()) {
        const float piso = max_db - static_cast<float>(*op.top_db);
        for (float &v : saida.dados) {
            if (v < piso) v = piso;
        }
    }
    return saida;
}

}  // namespace remix::librosa
