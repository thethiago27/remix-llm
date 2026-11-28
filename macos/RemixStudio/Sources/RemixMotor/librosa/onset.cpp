#include "librosa/onset.hpp"

#include <algorithm>
#include <cmath>
#include <limits>
#include <numeric>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"

namespace remix::librosa {
namespace {

std::size_t refletir_indice(std::int64_t idx, std::size_t n) {
    // scipy.ndimage mode="reflect": d c b a | a b c d | d c b a
    if (n <= 1) return 0;
    const std::int64_t m = static_cast<std::int64_t>(n);
    while (idx < 0 || idx >= m) {
        if (idx < 0) idx = -idx - 1;
        if (idx >= m) idx = 2 * m - 1 - idx;
    }
    return static_cast<std::size_t>(idx);
}

template <typename T>
std::vector<std::int64_t> peak_pick_impl(const T *x, std::size_t n, int pre_max, int post_max, int pre_avg,
                                         int post_avg, float delta, int wait) {
    if (pre_max < 0 || pre_avg < 0 || delta < 0.0f || wait < 0) {
        throw ErroDeEntrada("peak_pick: pre_max, pre_avg, delta e wait precisam ser não negativos.");
    }
    if (post_max <= 0 || post_avg <= 0) {
        throw ErroDeEntrada("peak_pick: post_max e post_avg precisam ser positivos.");
    }
    std::vector<std::int64_t> picos;
    if (n == 0) return picos;

    const auto n_i = static_cast<std::int64_t>(n);
    auto max_faixa = [&](std::int64_t a, std::int64_t b) -> T {
        T mx = x[a];
        for (std::int64_t k = a + 1; k < b; ++k) {
            if (x[k] > mx) mx = x[k];
        }
        return mx;
    };
    auto media_faixa = [&](std::int64_t a, std::int64_t b) -> double {
        double acc = 0.0;
        for (std::int64_t k = a; k < b; ++k) acc += static_cast<double>(x[k]);
        return acc / static_cast<double>(b - a);
    };

    // Caso especial do quadro 0, igual a librosa.util.utils.__peak_pick
    const bool p0 = (x[0] >= max_faixa(0, std::min<std::int64_t>(post_max, n_i))) &&
                    (static_cast<double>(x[0]) >= media_faixa(0, std::min<std::int64_t>(post_avg, n_i)) + static_cast<double>(delta));
    std::int64_t idx = 1;
    if (p0) {
        picos.push_back(0);
        idx = static_cast<std::int64_t>(wait) + 1;
    }

    while (idx < n_i) {
        const std::int64_t a_max = std::max<std::int64_t>(0, idx - pre_max);
        const std::int64_t b_max = std::min<std::int64_t>(idx + post_max, n_i);
        const T maxn = max_faixa(a_max, b_max);
        if (x[idx] != maxn) {
            ++idx;
            continue;
        }

        const std::int64_t a_avg = std::max<std::int64_t>(0, idx - pre_avg);
        const std::int64_t b_avg = std::min<std::int64_t>(idx + post_avg, n_i);
        const double avgn = media_faixa(a_avg, b_avg);
        if (static_cast<double>(x[idx]) < avgn + static_cast<double>(delta)) {
            ++idx;
            continue;
        }

        picos.push_back(idx);
        idx += static_cast<std::int64_t>(wait) + 1;
    }
    return picos;
}

}  // namespace

std::vector<float> onset_strength_de_espectrograma(const MatrizFloat &S_db, int n_fft, int hop_length, int lag,
                                                   int max_size, bool detrend, bool center,
                                                   AgregacaoOnset agregacao) {
    if (lag <= 0 || max_size <= 0 || hop_length <= 0 || n_fft <= 0) {
        throw ErroDeEntrada("onset_strength: lag, max_size, n_fft e hop_length precisam ser positivos.");
    }
    const std::size_t n_bins = S_db.linhas;
    const std::size_t n_frames = S_db.colunas;
    if (n_bins == 0 || n_frames == 0) return {};

    // Referência: S_db quando max_size == 1, ou maximum_filter1d ao longo do eixo de frequência (mode="reflect")
    const MatrizFloat *ref_ptr = &S_db;
    MatrizFloat ref_storage;
    if (max_size > 1) {
        ref_storage = MatrizFloat(n_bins, n_frames, 0.0f);
        const int metade = max_size / 2;
        const int dir = (max_size - 1) / 2;
        for (std::size_t f = 0; f < n_bins; ++f) {
            for (std::size_t t = 0; t < n_frames; ++t) {
                float mx = -std::numeric_limits<float>::infinity();
                for (int d = -metade; d <= dir; ++d) {
                    const std::size_t rf = refletir_indice(static_cast<std::int64_t>(f) + d, n_bins);
                    const float v = S_db.em(rf, t);
                    if (v > mx) mx = v;
                }
                ref_storage.em(f, t) = mx;
            }
        }
        ref_ptr = &ref_storage;
    }
    const MatrizFloat &ref = *ref_ptr;

    const std::size_t u_lag = static_cast<std::size_t>(lag);
    const std::size_t n_diff = (n_frames > u_lag) ? (n_frames - u_lag) : 0;

    // Diferença retificada max(0, S[f, t + lag] - ref[f, t]) e agregação nos bins de frequência (axis=-2)
    std::vector<float> odf(n_diff, 0.0f);
    std::vector<float> col(n_bins);
    for (std::size_t t = 0; t < n_diff; ++t) {
        for (std::size_t f = 0; f < n_bins; ++f) {
            const float d = S_db.em(f, t + u_lag) - ref.em(f, t);
            col[f] = d > 0.0f ? d : 0.0f;
        }
        if (agregacao == AgregacaoOnset::mediana) {
            odf[t] = mediana(col);
        } else {
            odf[t] = media(col.data(), static_cast<std::int64_t>(n_bins));
        }
    }

    // Compensa o lag e, quando center=True, o deslocamento de centragem n_fft // (2 * hop_length)
    std::size_t pad_width = u_lag;
    if (center) {
        pad_width += static_cast<std::size_t>(n_fft / (2 * hop_length));
    }

    std::vector<float> padded(pad_width + n_diff, 0.0f);
    std::copy(odf.begin(), odf.end(), padded.begin() + static_cast<std::ptrdiff_t>(pad_width));

    if (detrend) {
        std::vector<double> xd(padded.size());
        for (std::size_t i = 0; i < padded.size(); ++i) xd[i] = static_cast<double>(padded[i]);
        const auto filtrada = dsp::lfilter({1.0, -1.0}, {1.0, -0.99}, xd.data(), xd.size());
        for (std::size_t i = 0; i < padded.size(); ++i) padded[i] = static_cast<float>(filtrada[i]);
    }

    if (center && padded.size() > n_frames) {
        padded.resize(n_frames);
    }
    return padded;
}

std::vector<float> onset_strength(const float *y, std::size_t n, const OpcoesOnsetStrength &op) {
    OpcoesMel mel_op;
    mel_op.sr = op.sr;
    mel_op.n_fft = op.n_fft;
    mel_op.hop_length = op.hop_length;
    mel_op.n_mels = op.n_mels;
    mel_op.fmin = op.fmin;
    mel_op.fmax = op.fmax.value_or(0.5 * op.sr);
    mel_op.power = 2.0;

    auto S = melspectrogram(y, n, mel_op);
    for (float &v : S.dados) v = std::abs(v);
    auto S_db = power_to_db(S, OpcoesPowerToDb{});
    return onset_strength_de_espectrograma(S_db, op.n_fft, op.hop_length, op.lag, op.max_size, op.detrend, op.center,
                                           op.agregacao);
}

std::vector<std::int64_t> peak_pick(const float *x, std::size_t n, int pre_max, int post_max, int pre_avg,
                                    int post_avg, float delta, int wait) {
    return peak_pick_impl(x, n, pre_max, post_max, pre_avg, post_avg, delta, wait);
}

std::vector<std::int64_t> peak_pick(const double *x, std::size_t n, int pre_max, int post_max, int pre_avg,
                                    int post_avg, float delta, int wait) {
    return peak_pick_impl(x, n, pre_max, post_max, pre_avg, post_avg, delta, wait);
}

std::vector<std::int64_t> onset_detect(const std::vector<float> &onset_envelope, const OpcoesOnsetDetect &op,
                                       const std::vector<float> *energy) {
    if (op.sr <= 0.0 || op.hop_length <= 0) {
        throw ErroDeEntrada("onset_detect: sr e hop_length precisam ser positivos.");
    }
    if (onset_envelope.empty()) return {};

    std::vector<float> env = onset_envelope;
    if (op.normalize) {
        float mn = env[0];
        for (float v : env) {
            if (v < mn) mn = v;
        }
        for (float &v : env) v -= mn;
        float mx = env[0];
        for (float v : env) {
            if (v > mx) mx = v;
        }
        const float denom = mx + std::numeric_limits<float>::min();  // util.tiny(float32)
        for (float &v : env) v /= denom;
    }

    bool tem_nao_zero = false;
    for (float v : env) {
        if (!std::isfinite(v)) return {};
        if (v != 0.0f) tem_nao_zero = true;
    }
    if (!tem_nao_zero) return {};

    // Padrões exatos de librosa.onset.onset_detect: 0.03 * sr // hop_length etc., depois valid_int(..., cast=ceil)
    const double hop = static_cast<double>(op.hop_length);
    const int pre_max = op.pre_max.value_or(static_cast<int>(std::floor((0.03 * op.sr) / hop)));
    const int post_max = op.post_max.value_or(static_cast<int>(std::floor((0.00 * op.sr) / hop)) + 1);
    const int pre_avg = op.pre_avg.value_or(static_cast<int>(std::floor((0.10 * op.sr) / hop)));
    const int post_avg = op.post_avg.value_or(static_cast<int>(std::floor((0.10 * op.sr) / hop)) + 1);
    const int wait = op.wait.value_or(static_cast<int>(std::floor((0.03 * op.sr) / hop)));
    const float delta = op.delta.value_or(0.07f);

    auto onsets = peak_pick(env.data(), env.size(), pre_max, post_max, pre_avg, post_avg, delta, wait);
    if (op.backtrack && !onsets.empty()) {
        const std::vector<float> &e = energy ? *energy : env;
        onsets = onset_backtrack(onsets, e);
    }
    return onsets;
}

std::vector<std::int64_t> match_events(const std::vector<std::int64_t> &events_from,
                                       const std::vector<std::int64_t> &events_to, bool left, bool right) {
    if (events_from.empty() || events_to.empty()) {
        throw ErroDeEntrada("match_events: listas de eventos não podem ser vazias.");
    }

    std::vector<std::size_t> from_idx(events_from.size());
    std::iota(from_idx.begin(), from_idx.end(), 0);
    std::stable_sort(from_idx.begin(), from_idx.end(),
                     [&](std::size_t a, std::size_t b) { return events_from[a] < events_from[b]; });

    std::vector<std::size_t> to_idx(events_to.size());
    std::iota(to_idx.begin(), to_idx.end(), 0);
    std::stable_sort(to_idx.begin(), to_idx.end(),
                     [&](std::size_t a, std::size_t b) { return events_to[a] < events_to[b]; });

    std::vector<std::int64_t> sorted_from(events_from.size()), sorted_to(events_to.size());
    for (std::size_t i = 0; i < from_idx.size(); ++i) sorted_from[i] = events_from[from_idx[i]];
    for (std::size_t i = 0; i < to_idx.size(); ++i) sorted_to[i] = events_to[to_idx[i]];

    if (!left && sorted_to.back() < sorted_from.back()) {
        throw ErroDeEntrada("match_events: left=false mas max(events_to) < max(events_from).");
    }
    if (!right && sorted_to.front() > sorted_from.front()) {
        throw ErroDeEntrada("match_events: right=false mas min(events_to) > min(events_from).");
    }

    std::vector<std::int64_t> output(events_from.size());
    for (std::size_t ind = 0; ind < sorted_from.size(); ++ind) {
        const std::int64_t val = sorted_from[ind];
        const auto it = std::lower_bound(sorted_to.begin(), sorted_to.end(), val);
        std::size_t middle_ind = static_cast<std::size_t>(it - sorted_to.begin());
        if (middle_ind == sorted_to.size()) middle_ind = sorted_to.size() - 1;

        if (!left && !right && sorted_to[middle_ind] != val) {
            throw ErroDeEntrada("match_events: left=right=false exige correspondência exata.");
        }

        bool left_flag = false, right_flag = false;
        std::size_t left_ind = 0, right_ind = 0;
        if (left && middle_ind > 0) {
            left_ind = middle_ind - 1;
            left_flag = true;
        }
        if (right && middle_ind + 1 < sorted_to.size()) {
            right_ind = middle_ind + 1;
            right_flag = true;
        }

        const std::int64_t mid_diff = std::abs(sorted_to[middle_ind] - val);
        const std::int64_t left_diff = left_flag ? std::abs(sorted_to[left_ind] - val) : 0;
        const std::int64_t right_diff = right_flag ? std::abs(sorted_to[right_ind] - val) : 0;

        if (left_flag && ((!right && (sorted_to[middle_ind] > val)) || (!right_flag && left_diff < mid_diff) ||
                          (left_diff < right_diff && left_diff < mid_diff))) {
            output[ind] = static_cast<std::int64_t>(to_idx[left_ind]);
        } else if (right_flag && (right_diff < mid_diff)) {
            output[ind] = static_cast<std::int64_t>(to_idx[right_ind]);
        } else {
            output[ind] = static_cast<std::int64_t>(to_idx[middle_ind]);
        }
    }

    std::vector<std::int64_t> solutions(events_from.size());
    for (std::size_t i = 0; i < from_idx.size(); ++i) solutions[from_idx[i]] = output[i];
    return solutions;
}

std::vector<std::int64_t> onset_backtrack(const std::vector<std::int64_t> &events,
                                          const std::vector<float> &energy) {
    if (events.empty()) return {};

    // librosa.onset.onset_backtrack:
    // minima = flatnonzero((energy[1:-1] <= energy[:-2]) & (energy[1:-1] < energy[2:]))
    // minima = fix_frames(1 + minima, x_min=0)  -> sempre ordenado, único e começando em 0
    std::vector<std::int64_t> minima;
    minima.push_back(0);
    if (energy.size() >= 3) {
        for (std::size_t i = 1; i + 1 < energy.size(); ++i) {
            if (energy[i] <= energy[i - 1] && energy[i] < energy[i + 1]) {
                minima.push_back(static_cast<std::int64_t>(i));
            }
        }
    }

    const auto matched = match_events(events, minima, true, false);
    std::vector<std::int64_t> results(events.size());
    for (std::size_t i = 0; i < events.size(); ++i) {
        results[i] = minima[static_cast<std::size_t>(matched[i])];
    }
    return results;
}

std::vector<bool> localmin(const double *x, std::size_t n) {
    std::vector<bool> lmin(n, false);
    if (n < 2) return lmin;
    // _localmin_sten: (x[i] < x[i-1]) & (x[i] <= x[i+1]) para 1 <= i <= n-2; borda direita: x[n-1] < x[n-2]
    for (std::size_t i = 1; i + 1 < n; ++i) {
        lmin[i] = (x[i] < x[i - 1]) && (x[i] <= x[i + 1]);
    }
    lmin[n - 1] = (x[n - 1] < x[n - 2]);
    return lmin;
}

}  // namespace remix::librosa
