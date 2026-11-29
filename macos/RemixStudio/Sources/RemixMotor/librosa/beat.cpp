#include "librosa/beat.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

#include "dsp/fft.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/fft64.hpp"
#include "librosa/onset.hpp"

namespace remix::librosa {
namespace {

constexpr double TEMPO_MAXIMO = 320.0;
constexpr double TAMANHO_DA_JANELA_S = 8.0;  // ac_size do librosa.feature.tempo

// np.pad(x, p, mode="linear_ramp", end_values=0): a rampa vai de 0 até o valor da borda, sem repetir a borda.
std::vector<double> preencher_rampa(const std::vector<float> &x, std::size_t p) {
    std::vector<double> s(x.size() + 2 * p, 0.0);
    for (std::size_t i = 0; i < p; ++i) {
        const double f = static_cast<double>(i) / static_cast<double>(p);
        s[i] = static_cast<double>(static_cast<float>(f * static_cast<double>(x.front())));
        s[s.size() - 1 - i] = static_cast<double>(static_cast<float>(f * static_cast<double>(x.back())));
    }
    for (std::size_t i = 0; i < x.size(); ++i) s[p + i] = x[i];
    return s;
}

std::vector<double> autocorrelacao_dupla(const double *y, std::size_t n, std::size_t max_size) {
    const std::size_t n_pad = proxima_potencia_de_2(2 * n - 1);
    std::vector<Complexo64> a(n_pad);
    for (std::size_t i = 0; i < n; ++i) a[i] = y[i];
    fft64(a, false);
    for (auto &x : a) x = Complexo64(std::norm(x), 0.0);
    fft64(a, true);
    std::vector<double> r(std::min(max_size, n));
    for (std::size_t i = 0; i < r.size(); ++i) r[i] = a[i].real();
    return r;
}

// librosa.feature.tempogram(onset_envelope=..., win_length, center=True, window="hann", norm=inf), já na média no tempo.
std::vector<double> tempograma_medio(const std::vector<float> &env, std::size_t win_length) {
    const std::size_t n = env.size();
    const std::size_t p = win_length / 2;
    const auto s = preencher_rampa(env, p);
    const auto janela = dsp::hann_periodica(win_length);
    std::vector<double> soma(win_length, 0.0);
    std::vector<double> quadro(win_length);
    for (std::size_t t = 0; t < n; ++t) {
        for (std::size_t k = 0; k < win_length; ++k) quadro[k] = s[t + k] * janela[k];
        auto ac = autocorrelacao_dupla(quadro.data(), win_length, win_length);
        double maximo = 0.0;
        for (double v : ac) maximo = std::max(maximo, std::abs(v));
        if (maximo < std::numeric_limits<double>::min()) maximo = 1.0;  // normalize: comprimento abaixo do tiny não normaliza
        for (std::size_t k = 0; k < win_length; ++k) soma[k] += ac[k] / maximo;
    }
    for (auto &v : soma) v /= static_cast<double>(n);
    return soma;
}

float desvio_amostral_f32(const std::vector<float> &x) {
    double m = 0.0;
    for (float v : x) m += v;
    m /= static_cast<double>(x.size());
    double q = 0.0;
    for (float v : x) q += (static_cast<double>(v) - m) * (static_cast<double>(v) - m);
    return static_cast<float>(std::sqrt(q / static_cast<double>(x.size() - 1)));
}

}  // namespace

std::vector<double> autocorrelate(const std::vector<float> &y, std::optional<std::size_t> max_size) {
    if (y.empty()) return {};
    std::vector<double> d(y.begin(), y.end());
    return autocorrelacao_dupla(d.data(), d.size(), max_size.value_or(d.size()));
}

double tempo(const std::vector<float> &env, double sr, int hop_length, double start_bpm) {
    const auto win_length = static_cast<std::size_t>(time_to_frames(TAMANHO_DA_JANELA_S, sr, hop_length));
    const auto tg = tempograma_medio(env, win_length);
    double melhor = -std::numeric_limits<double>::infinity();
    std::size_t melhor_i = 0;
    std::size_t max_idx = 0;
    // bpms[0] = inf; bpms[k] = 60 sr / (hop k)
    for (std::size_t k = 1; k < win_length; ++k) {
        if (60.0 * sr / (hop_length * static_cast<double>(k)) < TEMPO_MAXIMO) {
            max_idx = k;
            break;
        }
    }
    for (std::size_t k = 1; k < win_length; ++k) {
        if (k < max_idx) continue;
        const double bpm = 60.0 * sr / (hop_length * static_cast<double>(k));
        const double z = (std::log2(bpm) - std::log2(start_bpm)) / 1.0;
        const double valor = std::log1p(1e6 * tg[k]) - 0.5 * z * z;
        if (valor > melhor) {
            melhor = valor;
            melhor_i = k;
        }
    }
    return 60.0 * sr / (hop_length * static_cast<double>(melhor_i));
}

ResultadoBeat beat_track_de_envelope(const std::vector<float> &env, double sr, int hop_length, std::optional<double> bpm_dado,
                                     double tightness, bool trim) {
    ResultadoBeat r;
    const std::size_t N = env.size();
    if (N == 0 || std::none_of(env.begin(), env.end(), [](float v) { return v != 0.0f; })) return r;
    const double bpm = bpm_dado ? *bpm_dado : tempo(env, sr, hop_length);
    r.tempo = bpm;
    const double fpb = std::nearbyint((sr / hop_length) * 60.0 / bpm);

    // __normalize_onsets (float32) e __beat_local_score (double)
    const float desvio = desvio_amostral_f32(env);
    std::vector<double> norm(N);
    for (std::size_t i = 0; i < N; ++i) norm[i] = static_cast<double>(env[i] / (desvio + std::numeric_limits<float>::min()));
    const auto largura = static_cast<std::int64_t>(fpb);
    const std::int64_t K = 2 * largura + 1;
    std::vector<double> janela(static_cast<std::size_t>(K));
    for (std::int64_t k = 0; k < K; ++k) {
        const double x = static_cast<double>(k - largura) * 32.0 / fpb;
        janela[static_cast<std::size_t>(k)] = std::exp(-0.5 * x * x);
    }
    std::vector<double> local(N, 0.0);
    for (std::int64_t i = 0; i < static_cast<std::int64_t>(N); ++i) {
        double acc = 0.0;
        const std::int64_t ini = std::max<std::int64_t>(0, i + K / 2 - static_cast<std::int64_t>(N) + 1);
        const std::int64_t fim = std::min<std::int64_t>(i + K / 2, K);
        for (std::int64_t k = ini; k < fim; ++k) acc += janela[static_cast<std::size_t>(k)] * norm[static_cast<std::size_t>(i + K / 2 - k)];
        local[static_cast<std::size_t>(i)] = acc;
    }

    // __beat_track_dp
    const double limite = 0.01 * *std::max_element(local.begin(), local.end());
    std::vector<std::int32_t> backlink(N);
    std::vector<double> cum(N);
    bool primeira = true;
    backlink[0] = -1;
    cum[0] = local[0];
    const double passo_ini = std::nearbyint(fpb / 2.0);
    const double log_fpb = std::log(fpb);
    for (std::int64_t i = 0; i < static_cast<std::int64_t>(N); ++i) {
        double melhor = -std::numeric_limits<double>::infinity();
        std::int64_t onde = -1;
        const auto de = static_cast<std::int64_t>(i - passo_ini);
        const auto ate = static_cast<std::int64_t>(i - 2 * fpb - 1);
        for (std::int64_t loc = de; loc > ate; --loc) {
            if (loc < 0) break;
            const double d = std::log(static_cast<double>(i - loc)) - log_fpb;
            const double score = cum[static_cast<std::size_t>(loc)] - tightness * d * d;
            if (score > melhor) {
                melhor = score;
                onde = loc;
            }
        }
        const double si = local[static_cast<std::size_t>(i)];
        cum[static_cast<std::size_t>(i)] = onde >= 0 ? si + melhor : si;
        if (primeira && si < limite) {
            backlink[static_cast<std::size_t>(i)] = -1;
        } else {
            backlink[static_cast<std::size_t>(i)] = static_cast<std::int32_t>(onde);
            primeira = false;
        }
    }

    // __last_beat: mediana dos máximos locais e a última posição acima de metade dela
    std::vector<bool> maximo(N, false);
    for (std::size_t i = 1; i + 1 < N; ++i) maximo[i] = cum[i] > cum[i - 1] && cum[i] >= cum[i + 1];
    if (N >= 2) maximo[N - 1] = cum[N - 1] > cum[N - 2];
    std::vector<double> picos;
    for (std::size_t i = 0; i < N; ++i) if (maximo[i]) picos.push_back(cum[i]);
    double mediana = 0.0;
    if (!picos.empty()) {
        std::sort(picos.begin(), picos.end());
        const std::size_t m = picos.size();
        mediana = m % 2 ? picos[m / 2] : 0.5 * (picos[m / 2 - 1] + picos[m / 2]);
    }
    const double limiar_cauda = 0.5 * mediana;
    std::int64_t cauda = static_cast<std::int64_t>(N) - 1;
    for (std::int64_t n = static_cast<std::int64_t>(N) - 1; n >= 0; --n) {
        if (maximo[static_cast<std::size_t>(n)] && cum[static_cast<std::size_t>(n)] >= limiar_cauda) {
            cauda = n;
            break;
        }
    }
    std::vector<bool> batidas(N, false);
    for (std::int64_t n = cauda; n >= 0; n = backlink[static_cast<std::size_t>(n)]) batidas[static_cast<std::size_t>(n)] = true;

    // __trim_beats
    std::vector<bool> aparadas = batidas;
    std::vector<double> valores;
    for (std::size_t i = 0; i < N; ++i) if (batidas[i]) valores.push_back(local[i]);
    const double w[5] = {0.0, 0.5, 1.0, 0.5, 0.0};  // np.hanning(5)
    std::vector<double> conv(valores.size() + 4, 0.0);
    for (std::size_t i = 0; i < valores.size(); ++i) for (std::size_t k = 0; k < 5; ++k) conv[i + k] += valores[i] * w[k];
    double limiar = 0.0;
    if (trim) {
        const std::size_t fim = std::min(N + 2, conv.size());
        double q = 0.0;
        for (std::size_t i = 2; i < fim; ++i) q += conv[i] * conv[i];
        limiar = 0.5 * std::sqrt(q / static_cast<double>(fim - 2));
    }
    for (std::size_t n = 0; n < N && local[n] <= limiar; ++n) aparadas[n] = false;
    for (std::int64_t n = static_cast<std::int64_t>(N) - 1; n >= 0 && local[static_cast<std::size_t>(n)] <= limiar; --n) aparadas[static_cast<std::size_t>(n)] = false;

    for (std::size_t i = 0; i < N; ++i) if (aparadas[i]) r.batidas.push_back(static_cast<std::int64_t>(i));
    return r;
}

ResultadoBeatTempo beat_track(const float *y, std::size_t n, double sr, int hop_length, std::optional<double> bpm) {
    OpcoesOnsetStrength op;
    op.sr = sr;
    op.hop_length = hop_length;
    op.agregacao = AgregacaoOnset::mediana;
    const auto env = onset_strength(y, n, op);
    const auto r = beat_track_de_envelope(env, sr, hop_length, bpm);
    return {r.tempo, frames_to_time(r.batidas, sr, hop_length)};
}

}  // namespace remix::librosa
