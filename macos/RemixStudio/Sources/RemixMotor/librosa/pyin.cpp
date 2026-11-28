#include "librosa/pyin.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstdint>
#include <limits>
#include <vector>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/fft.hpp"
#include "librosa/onset.hpp"

namespace remix::librosa {
namespace {

double betacf(double a, double b, double x) {
    constexpr int max_it = 200;
    constexpr double eps = 3.0e-16;
    constexpr double fpmin = 1.0e-300;

    const double qab = a + b;
    const double qap = a + 1.0;
    const double qam = a - 1.0;
    double c = 1.0;
    double d = 1.0 - qab * x / qap;
    if (std::abs(d) < fpmin) d = fpmin;
    d = 1.0 / d;
    double h = d;

    for (int m = 1; m <= max_it; ++m) {
        const double dm = static_cast<double>(m);
        const double m2 = 2.0 * dm;
        double aa = dm * (b - dm) * x / ((qam + m2) * (a + m2));
        d = 1.0 + aa * d;
        if (std::abs(d) < fpmin) d = fpmin;
        c = 1.0 + aa / c;
        if (std::abs(c) < fpmin) c = fpmin;
        d = 1.0 / d;
        h *= d * c;

        aa = -(a + dm) * (qab + dm) * x / ((a + m2) * (qap + m2));
        d = 1.0 + aa * d;
        if (std::abs(d) < fpmin) d = fpmin;
        c = 1.0 + aa / c;
        if (std::abs(c) < fpmin) c = fpmin;
        d = 1.0 / d;
        const double del = d * c;
        h *= del;
        if (std::abs(del - 1.0) <= eps) break;
    }
    return h;
}

std::size_t proxima_potencia_de_2(std::size_t n) {
    std::size_t p = 1;
    while (p < n) p <<= 1;
    return p;
}

// scipy.signal.windows.triang(M, sym=True)
std::vector<double> janela_triang_simetrica(int M) {
    if (M <= 0) return {};
    if (M == 1) return {1.0};
    const int metade = (M + 1) / 2;
    std::vector<double> w(static_cast<std::size_t>(M));
    if (M % 2 == 0) {
        for (int k = 0; k < metade; ++k) {
            const double val = (2.0 * static_cast<double>(k + 1) - 1.0) / static_cast<double>(M);
            w[static_cast<std::size_t>(k)] = val;
            w[static_cast<std::size_t>(M - 1 - k)] = val;
        }
    } else {
        for (int k = 0; k < metade; ++k) {
            const double val = 2.0 * static_cast<double>(k + 1) / static_cast<double>(M + 1);
            w[static_cast<std::size_t>(k)] = val;
            w[static_cast<std::size_t>(M - 1 - k)] = val;
        }
    }
    return w;
}

// librosa.sequence.transition_local(n_states, width, window="triangle", wrap=False)
// Retorna uma matriz n_states x n_states (ordem C) normalizada por linha.
std::vector<double> transition_local(int n_states, int width) {
    if (n_states <= 1 || width < 1) {
        throw ErroDeEntrada("transition_local: n_states > 1 e width >= 1 obrigatórios.");
    }
    const auto win = janela_triang_simetrica(width);
    const int lpad = (n_states - width) / 2;
    const int half_w = width / 2;

    std::vector<double> T(static_cast<std::size_t>(n_states) * static_cast<std::size_t>(n_states), 0.0);
    std::vector<double> padded(static_cast<std::size_t>(n_states), 0.0);
    for (int k = 0; k < width && lpad + k < n_states; ++k) {
        if (lpad + k >= 0) padded[static_cast<std::size_t>(lpad + k)] = win[static_cast<std::size_t>(k)];
    }

    for (int i = 0; i < n_states; ++i) {
        const int shift = (n_states / 2 + i + 1) % n_states;
        const int lo = std::max(0, i - half_w);
        const int hi = std::min(n_states, i + half_w + 1);
        double soma_linha = 0.0;
        double *row = &T[static_cast<std::size_t>(i) * static_cast<std::size_t>(n_states)];
        for (int j = lo; j < hi; ++j) {
            int src = (j - shift) % n_states;
            if (src < 0) src += n_states;
            const double v = padded[static_cast<std::size_t>(src)];
            row[j] = v;
            soma_linha += v;
        }
        if (soma_linha > 0.0) {
            for (int j = lo; j < hi; ++j) row[j] /= soma_linha;
        }
    }
    return T;
}

}  // namespace

double beta_cdf(double x, double a, double b) {
    if (a <= 0.0 || b <= 0.0) throw ErroDeEntrada("beta_cdf: parâmetros a e b precisam ser positivos.");
    if (x <= 0.0) return 0.0;
    if (x >= 1.0) return 1.0;
    const double bt = std::exp(std::lgamma(a + b) - std::lgamma(a) - std::lgamma(b) +
                               a * std::log(x) + b * std::log(1.0 - x));
    if (x < (a + 1.0) / (a + b + 2.0)) {
        return bt * betacf(a, b, x) / a;
    }
    return 1.0 - bt * betacf(b, a, 1.0 - x) / b;
}

double boltzmann_pmf(int k, double lambda_, int N) {
    if (N <= 0 || k < 0 || k >= N) return 0.0;
    const double fact = (1.0 - std::exp(-lambda_)) / (1.0 - std::exp(-lambda_ * static_cast<double>(N)));
    return fact * std::exp(-lambda_ * static_cast<double>(k));
}

ResultadoPyin pyin(const float *y, std::size_t n, const OpcoesPyin &op) {
    if (op.sr <= 0.0) throw ErroDeEntrada("pyin: sr precisa ser positivo.");
    if (op.fmax > op.sr / 2.0) throw ErroDeEntrada("pyin: fmax não pode exceder sr/2.");
    if (op.fmin <= 0.0 || op.fmin >= op.fmax) throw ErroDeEntrada("pyin: exige 0 < fmin < fmax.");
    if (op.frame_length < 2) throw ErroDeEntrada("pyin: frame_length inválido.");
    if (op.sr / op.fmin >= static_cast<double>(op.frame_length - 1)) {
        throw ErroDeEntrada("pyin: fmin baixo demais para frame_length e sr.");
    }
    if (op.n_thresholds <= 0 || op.resolution <= 0.0 || op.resolution >= 1.0) {
        throw ErroDeEntrada("pyin: n_thresholds ou resolution inválidos.");
    }

    const int hop_length = (op.hop_length > 0) ? op.hop_length : (op.frame_length / 4);
    if (hop_length <= 0) throw ErroDeEntrada("pyin: hop_length inválido.");

    const std::size_t fl = static_cast<std::size_t>(op.frame_length);
    const std::size_t hl = static_cast<std::size_t>(hop_length);
    const std::size_t pad = op.center ? (fl / 2) : 0;
    const std::size_t total = n + 2 * pad;
    if (total < fl) throw ErroDeEntrada("pyin: sinal curto demais para frame_length.");
    const std::size_t n_frames = 1 + (total - fl) / hl;

    const int min_period = static_cast<int>(std::floor(op.sr / op.fmax));
    const int max_period = std::min(static_cast<int>(std::ceil(op.sr / op.fmin)), op.frame_length - 1);
    const std::size_t n_lags = static_cast<std::size_t>(max_period - min_period + 1);

    // 1. Prior sobre os limiares (distribuição Beta)
    const auto thresholds = linspace(0.0, 1.0, static_cast<std::int64_t>(op.n_thresholds) + 1, true);
    std::vector<double> beta_probs(static_cast<std::size_t>(op.n_thresholds));
    double cdf_prev = beta_cdf(thresholds[0], op.beta_a, op.beta_b);
    for (int j = 0; j < op.n_thresholds; ++j) {
        const double cdf_next = beta_cdf(thresholds[static_cast<std::size_t>(j + 1)], op.beta_a, op.beta_b);
        beta_probs[static_cast<std::size_t>(j)] = cdf_next - cdf_prev;
        cdf_prev = cdf_next;
    }

    const int n_bins_per_semitone = static_cast<int>(std::ceil(1.0 / op.resolution));
    const int n_pitch_bins = static_cast<int>(std::floor(12.0 * n_bins_per_semitone * std::log2(op.fmax / op.fmin))) + 1;
    const int n_states = 2 * n_pitch_bins;

    // Pré-cálculo da FFT para autocorrelação linear de cada quadro
    const std::size_t n_pad_fft = proxima_potencia_de_2(2 * fl - 1);
    dsp::FFTReal fft(n_pad_fft);
    std::vector<float> buf_fft(n_pad_fft, 0.0f);
    std::vector<std::complex<float>> spec(n_pad_fft / 2 + 1);
    std::vector<float> acf(n_pad_fft, 0.0f);

    // Buffers reutilizados por quadro
    std::vector<float> cs(fl);
    std::vector<float> diff(static_cast<std::size_t>(max_period) + 1);
    std::vector<double> yin_frame(n_lags);
    std::vector<double> shifts(n_lags);
    std::vector<std::size_t> trough_index;
    trough_index.reserve(n_lags);
    std::vector<double> trough_heights;
    trough_heights.reserve(n_lags);
    std::vector<double> trough_probs;
    trough_probs.reserve(n_lags);
    std::vector<int> n_troughs_thr(static_cast<std::size_t>(op.n_thresholds));

    // Probabilidades de observação por quadro: armazenamos por quadro [t][s] para localidade no Viterbi
    std::vector<double> obs_probs(n_frames * static_cast<std::size_t>(n_states), 0.0);
    std::vector<double> voiced_probs(n_frames, 0.0);

    const double tiny_f64 = std::numeric_limits<double>::min();

    for (std::size_t t = 0; t < n_frames; ++t) {
        // Preenche quadro (com padding de zeros nas bordas quando center=True)
        std::fill(buf_fft.begin(), buf_fft.end(), 0.0f);
        float cs_acc = 0.0f;
        for (std::size_t i = 0; i < fl; ++i) {
            const std::int64_t pos = static_cast<std::int64_t>(t * hl + i) - static_cast<std::int64_t>(pad);
            const float s = (pos >= 0 && static_cast<std::size_t>(pos) < n) ? y[static_cast<std::size_t>(pos)] : 0.0f;
            buf_fft[i] = s;
            cs_acc += s * s;
            cs[i] = cs_acc;
        }

        // Autocorrelação via FFT real
        fft.direta(buf_fft.data(), spec.data());
        for (auto &v : spec) {
            const float p = v.real() * v.real() + v.imag() * v.imag();
            v = {p, 0.0f};
        }
        fft.inversa(spec.data(), acf.data());

        // CMNDF exato do librosa 0.11.0 (pitch.py linhas 394-412):
        // yin_frames[0] = 0; yin_frames[k] = 2 * (acf[0] - acf[k]) - cs_zeroed[k - 1], com cs_zeroed[0] = 0
        diff[0] = 0.0f;
        const float acf0 = acf[0];
        for (int k = 1; k <= max_period; ++k) {
            const float prev_cs = (k == 1) ? 0.0f : cs[static_cast<std::size_t>(k - 1)];
            diff[static_cast<std::size_t>(k)] = 2.0f * (acf0 - acf[static_cast<std::size_t>(k)]) - prev_cs;
        }

        // Acumulado em float32 (cumsum) e divisão por k (int64 -> promove para float64 no NumPy)
        float cumsum_d = 0.0f;
        for (int k = 1; k <= max_period; ++k) {
            cumsum_d += diff[static_cast<std::size_t>(k)];
            if (k >= min_period) {
                const double num = static_cast<double>(diff[static_cast<std::size_t>(k)]);
                const double den = static_cast<double>(cumsum_d) / static_cast<double>(k);
                yin_frame[static_cast<std::size_t>(k - min_period)] = num / (den + tiny_f64);
            }
        }

        // Interpolação parabólica (_parabolic_interpolation)
        shifts[0] = 0.0;
        if (n_lags > 1) shifts[n_lags - 1] = 0.0;
        for (std::size_t r = 1; r + 1 < n_lags; ++r) {
            const double a = yin_frame[r + 1] + yin_frame[r - 1] - 2.0 * yin_frame[r];
            const double b = (yin_frame[r + 1] - yin_frame[r - 1]) * 0.5;
            shifts[r] = (std::abs(b) >= std::abs(a)) ? 0.0 : (-b / a);
        }

        // Vales locais (util.localmin + is_trough[0] = yin_frame[0] < yin_frame[1])
        auto is_trough = localmin(yin_frame.data(), n_lags);
        if (n_lags >= 2) is_trough[0] = (yin_frame[0] < yin_frame[1]);

        trough_index.clear();
        trough_heights.clear();
        for (std::size_t r = 0; r < n_lags; ++r) {
            if (is_trough[r]) {
                trough_index.push_back(r);
                trough_heights.push_back(yin_frame[r]);
            }
        }

        double *obs_t = &obs_probs[t * static_cast<std::size_t>(n_states)];
        if (!trough_index.empty()) {
            const std::size_t M = trough_index.size();
            trough_probs.assign(M, 0.0);

            // Para cada limiar j (comparando contra thresholds[j + 1]), conta vales abaixo e acumula Boltzmann * beta_probs[j]
            for (int j = 0; j < op.n_thresholds; ++j) {
                const double thr = thresholds[static_cast<std::size_t>(j + 1)];
                int cnt = 0;
                for (std::size_t u = 0; u < M; ++u) {
                    if (trough_heights[u] < thr) ++cnt;
                }
                n_troughs_thr[static_cast<std::size_t>(j)] = cnt;
            }

            for (int j = 0; j < op.n_thresholds; ++j) {
                const int N_tr = n_troughs_thr[static_cast<std::size_t>(j)];
                if (N_tr == 0) continue;
                const double thr = thresholds[static_cast<std::size_t>(j + 1)];
                const double bp = beta_probs[static_cast<std::size_t>(j)];
                const double fact = (1.0 - std::exp(-op.boltzmann_parameter)) /
                                    (1.0 - std::exp(-op.boltzmann_parameter * static_cast<double>(N_tr)));
                int pos_tr = 0;
                for (std::size_t u = 0; u < M; ++u) {
                    if (trough_heights[u] < thr) {
                        const double pmf = fact * std::exp(-op.boltzmann_parameter * static_cast<double>(pos_tr));
                        trough_probs[u] += pmf * bp;
                        ++pos_tr;
                    }
                }
            }

            // Mínimo global dos vales recebe no_trough_prob * soma(beta_probs[:n_thresholds_below_min])
            std::size_t global_min = 0;
            for (std::size_t u = 1; u < M; ++u) {
                if (trough_heights[u] < trough_heights[global_min]) global_min = u;
            }
            const double min_h = trough_heights[global_min];
            int n_below = 0;
            for (int j = 0; j < op.n_thresholds; ++j) {
                if (!(min_h < thresholds[static_cast<std::size_t>(j + 1)])) ++n_below;
            }
            double soma_bp = 0.0;
            for (int j = 0; j < n_below; ++j) soma_bp += beta_probs[static_cast<std::size_t>(j)];
            trough_probs[global_min] += op.no_trough_prob * soma_bp;

            // Mapeia cada vale com prob > 0 para o bin de altura (mesma semântica do librosa:
            // atribuição em ordem crescente de yin_period e clip em [0, n_pitch_bins], onde n_pitch_bins cai fora dos sonoros).
            for (std::size_t u = 0; u < M; ++u) {
                const double prob = trough_probs[u];
                if (prob == 0.0) continue;
                const std::size_t r = trough_index[u];
                const double period = static_cast<double>(min_period + static_cast<int>(r)) + shifts[r];
                const double f0_cand = op.sr / period;
                const double bin_f = 12.0 * static_cast<double>(n_bins_per_semitone) * std::log2(f0_cand / op.fmin);
                const int bin_idx = std::clamp(static_cast<int>(arredondar_par(bin_f)), 0, n_pitch_bins);
                if (bin_idx < n_pitch_bins) {
                    obs_t[bin_idx] = prob;
                }
            }
        }

        double vp = 0.0;
        for (int b = 0; b < n_pitch_bins; ++b) vp += obs_t[b];
        vp = std::clamp(vp, 0.0, 1.0);
        voiced_probs[t] = vp;
        const double unvoiced_each = (1.0 - vp) / static_cast<double>(n_pitch_bins);
        for (int b = 0; b < n_pitch_bins; ++b) obs_t[n_pitch_bins + b] = unvoiced_each;
    }

    // 2. Matriz de transição HMM (local triangular x switch voiced/unvoiced)
    const int max_semitones_per_frame =
        static_cast<int>(arredondar_par(op.max_transition_rate * 12.0 * static_cast<double>(hop_length) / op.sr));
    const int transition_width = max_semitones_per_frame * n_bins_per_semitone + 1;
    const auto T_local = transition_local(n_pitch_bins, transition_width);
    const int half_w = transition_width / 2;

    const double p_stay = 1.0 - op.switch_prob;
    const double p_sw = op.switch_prob;
    const double log_eps = std::log(tiny_f64);

    // Pré-computa log(transition + tiny) só na banda [k - half_w, k + half_w] para cada par (mesmo/trocado)
    // Como transition[k, j] = t_switch[sv_k, sv_j] * T_local[b_k, b_j], guardamos por coluna b_j os valores de log_trans:
    //   same_log[b_j * band_len + offset] = log(p_stay * T_local[b_k, b_j] + tiny)
    //   diff_log[b_j * band_len + offset] = log(p_sw   * T_local[b_k, b_j] + tiny)
    const int band_len = 2 * half_w + 1;
    std::vector<double> same_log(static_cast<std::size_t>(n_pitch_bins) * static_cast<std::size_t>(band_len), log_eps);
    std::vector<double> diff_log(static_cast<std::size_t>(n_pitch_bins) * static_cast<std::size_t>(band_len), log_eps);
    for (int bj = 0; bj < n_pitch_bins; ++bj) {
        const int lo = std::max(0, bj - half_w);
        const int hi = std::min(n_pitch_bins - 1, bj + half_w);
        for (int bk = lo; bk <= hi; ++bk) {
            const double tl = T_local[static_cast<std::size_t>(bk) * static_cast<std::size_t>(n_pitch_bins) +
                                      static_cast<std::size_t>(bj)];
            const std::size_t idx =
                static_cast<std::size_t>(bj) * static_cast<std::size_t>(band_len) + static_cast<std::size_t>(bk - (bj - half_w));
            same_log[idx] = std::log(p_stay * tl + tiny_f64);
            diff_log[idx] = std::log(p_sw * tl + tiny_f64);
        }
    }

    // 3. Viterbi em log-probabilidade (matematicamente idêntico ao _viterbi denso, incluindo desempate por menor índice)
    const double log_p_init = std::log(1.0 / static_cast<double>(n_states) + tiny_f64);
    std::vector<double> prev_val(static_cast<std::size_t>(n_states));
    std::vector<double> curr_val(static_cast<std::size_t>(n_states));
    std::vector<std::uint16_t> ptr(n_frames * static_cast<std::size_t>(n_states), 0);

    for (int s = 0; s < n_states; ++s) {
        prev_val[static_cast<std::size_t>(s)] = std::log(obs_probs[static_cast<std::size_t>(s)] + tiny_f64) + log_p_init;
    }

    for (std::size_t t = 1; t < n_frames; ++t) {
        // Melhor estado global em t - 1 (primeiro índice em caso de empate): domina todos os k fora da banda
        int global_best_k = 0;
        double global_best_v = prev_val[0];
        for (int k = 1; k < n_states; ++k) {
            if (prev_val[static_cast<std::size_t>(k)] > global_best_v) {
                global_best_v = prev_val[static_cast<std::size_t>(k)];
                global_best_k = k;
            }
        }
        const double out_score = global_best_v + log_eps;
        const double *obs_t = &obs_probs[t * static_cast<std::size_t>(n_states)];
        std::uint16_t *ptr_t = &ptr[t * static_cast<std::size_t>(n_states)];

        for (int sv_j = 0; sv_j < 2; ++sv_j) {
            const int base_j = sv_j * n_pitch_bins;
            const int same_base_k = sv_j * n_pitch_bins;
            const int diff_base_k = (1 - sv_j) * n_pitch_bins;

            for (int bj = 0; bj < n_pitch_bins; ++bj) {
                const int j = base_j + bj;
                const int lo = std::max(0, bj - half_w);
                const int hi = std::min(n_pitch_bins - 1, bj + half_w);
                const double *sl = &same_log[static_cast<std::size_t>(bj) * static_cast<std::size_t>(band_len)];
                const double *dl = &diff_log[static_cast<std::size_t>(bj) * static_cast<std::size_t>(band_len)];

                // Inicia com o melhor candidato fora da banda (válido quando global_best_k está fora ou T == 0;
                // se global_best_k estiver dentro da banda com T > 0, será estritamente superado no laço abaixo).
                int best_k = global_best_k;
                double best_v = out_score;

                // Percorre a banda em ordem crescente de k (primeiro sonoro [0..P-1], depois surdo [P..2P-1])
                // para preservar exatamente o desempate de np.argmax (menor k vence).
                const double *log_v = (sv_j == 0) ? sl : dl;
                const double *log_u = (sv_j == 0) ? dl : sl;

                for (int bk = lo; bk <= hi; ++bk) {
                    const double v = prev_val[static_cast<std::size_t>(bk)] + log_v[bk - (bj - half_w)];
                    if (v > best_v || (v == best_v && bk < best_k)) {
                        best_v = v;
                        best_k = bk;
                    }
                }
                for (int bk = lo; bk <= hi; ++bk) {
                    const int k = n_pitch_bins + bk;
                    const double v = prev_val[static_cast<std::size_t>(k)] + log_u[bk - (bj - half_w)];
                    if (v > best_v || (v == best_v && k < best_k)) {
                        best_v = v;
                        best_k = k;
                    }
                }
                (void)same_base_k;
                (void)diff_base_k;

                ptr_t[j] = static_cast<std::uint16_t>(best_k);
                curr_val[static_cast<std::size_t>(j)] = std::log(obs_t[j] + tiny_f64) + best_v;
            }
        }
        prev_val.swap(curr_val);
    }

    // Backtracking
    std::vector<std::uint16_t> states(n_frames);
    int last_s = 0;
    double last_v = prev_val[0];
    for (int s = 1; s < n_states; ++s) {
        if (prev_val[static_cast<std::size_t>(s)] > last_v) {
            last_v = prev_val[static_cast<std::size_t>(s)];
            last_s = s;
        }
    }
    states[n_frames - 1] = static_cast<std::uint16_t>(last_s);
    for (std::size_t t = n_frames - 1; t > 0; --t) {
        states[t - 1] = ptr[t * static_cast<std::size_t>(n_states) + states[t]];
    }

    // Frequências de cada bin de altura
    std::vector<double> freqs(static_cast<std::size_t>(n_pitch_bins));
    const double denom = 12.0 * static_cast<double>(n_bins_per_semitone);
    for (int b = 0; b < n_pitch_bins; ++b) {
        freqs[static_cast<std::size_t>(b)] = op.fmin * std::pow(2.0, static_cast<double>(b) / denom);
    }

    ResultadoPyin res;
    res.f0.resize(n_frames);
    res.voiced_flag.resize(n_frames);
    res.voiced_probs = std::move(voiced_probs);
    for (std::size_t t = 0; t < n_frames; ++t) {
        const int s = states[t];
        const bool voiced = (s < n_pitch_bins);
        res.voiced_flag[t] = voiced;
        if (!voiced && op.fill_na.has_value()) {
            res.f0[t] = *op.fill_na;
        } else {
            res.f0[t] = freqs[static_cast<std::size_t>(s % n_pitch_bins)];
        }
    }
    return res;
}

}  // namespace remix::librosa
