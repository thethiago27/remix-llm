#include "sintese/sintese.hpp"

#include <algorithm>
#include <cmath>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "comum/pcg64.hpp"
#include "dsp/filtros.hpp"

namespace remix::sintese {
namespace {

constexpr double PI = 3.141592653589793238462643383279502884;
using Vetor = std::vector<double>;

Vetor tempo(std::int64_t n, double sr) {  // np.arange(n) / sr
    Vetor t(static_cast<std::size_t>(n));
    for (std::int64_t i = 0; i < n; ++i) t[static_cast<std::size_t>(i)] = static_cast<double>(i) / sr;
    return t;
}

Vetor normais(std::uint64_t semente, std::size_t n) {
    Pcg64 rng(semente);
    Vetor v(n);
    for (auto &x : v) x = rng.standard_normal();
    return v;
}

Vetor passa_banda(const Vetor &x, double baixa, double alta, double sr) {
    return dsp::sosfilt(dsp::butter(2, {baixa, alta}, "bandpass", sr), x.data(), x.size());
}
Vetor passa_alta(const Vetor &x, int ordem, double corte, double sr) {
    return dsp::sosfilt(dsp::butter(ordem, {corte}, "highpass", sr), x.data(), x.size());
}

// np.cumsum(a)
Vetor soma_acumulada(const Vetor &a) {
    Vetor r(a.size());
    double acc = 0.0;
    for (std::size_t i = 0; i < a.size(); ++i) {
        acc += a[i];
        r[i] = acc;
    }
    return r;
}

// np.sin(2 * np.pi * np.cumsum(f) / sr)
Vetor seno_da_fase(const Vetor &frequencia, double sr) {
    auto c = soma_acumulada(frequencia);
    for (auto &x : c) x = std::sin(2 * PI * x / sr);
    return c;
}

Audio normalizar(const Vetor &x) {  // (x / (np.abs(x).max() + 1e-9)).astype(np.float32)
    double pico = 0.0;
    for (double v : x) pico = std::max(pico, std::fabs(v));
    Audio a(1, static_cast<std::int64_t>(x.size()), SR);
    for (std::size_t i = 0; i < x.size(); ++i) a.canal(0)[i] = static_cast<float>(x[i] / (pico + 1e-9));
    return a;
}
void escalar(Audio &a, float k) {
    for (int c = 0; c < a.canais; ++c)
        for (std::int64_t i = 0; i < a.amostras; ++i) a.canal(c)[i] *= k;
}

std::int64_t inteiro(double x) { return static_cast<std::int64_t>(x); }  // int() do Python

// ---- kit house ----

Audio kick_house(double sr) {
    const auto t = tempo(inteiro(0.35 * sr), sr);
    Vetor f(t.size()), corpo(t.size()), x(t.size());
    const auto ruido = normais(1, t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 48 + 110 * std::exp(-t[i] / 0.03);
    const auto seno = seno_da_fase(f, sr);
    for (std::size_t i = 0; i < t.size(); ++i) {
        corpo[i] = seno[i] * std::exp(-t[i] / 0.13);
        const double clique = ruido[i] * std::exp(-t[i] / 0.002) * 0.2;
        x[i] = std::tanh(1.8 * (corpo[i] + clique));
    }
    return normalizar(x);
}

Audio clap_house(double sr) {
    const auto t = tempo(inteiro(0.25 * sr), sr);
    Vetor envelope(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) envelope[i] = std::exp(-t[i] / 0.06);
    for (double atraso : {0.0, 0.011, 0.022}) {  // três "mãos" quase juntas
        for (std::size_t i = 0; i < t.size(); ++i) {
            const double recorte = std::max(t[i] - atraso, 0.0);  // np.clip(t - atraso, 0, None)
            envelope[i] += 0.8 * std::exp(-recorte / 0.004) * (t[i] >= atraso ? 1.0 : 0.0);
        }
    }
    auto ruido = passa_banda(normais(2, t.size()), 900, 5000, sr);
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] *= envelope[i];
    return normalizar(ruido);
}

Audio hat_house(double sr) {
    const auto t = tempo(inteiro(0.08 * sr), sr);
    auto ruido = passa_alta(normais(3, t.size()), 4, 7000, sr);
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] *= std::exp(-t[i] / 0.018);
    auto a = normalizar(ruido);
    escalar(a, 0.6f);
    return a;
}

Audio tambor_house(double sr) {
    const auto t = tempo(inteiro(0.3 * sr), sr);
    Vetor f1(t.size()), f2(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        f1[i] = 190 + 60 * std::exp(-t[i] / 0.015);
        f2[i] = f1[i] * 2.3;
    }
    const auto s1 = seno_da_fase(f1, sr), s2 = seno_da_fase(f2, sr);
    auto tapa = passa_banda(normais(4, t.size()), 800, 3500, sr);
    Vetor x(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        double corpo = s1[i] * std::exp(-t[i] / 0.09);
        corpo += 0.3 * s2[i] * std::exp(-t[i] / 0.04);
        tapa[i] *= std::exp(-t[i] / 0.012);
        x[i] = std::tanh(1.4 * (corpo + 0.5 * tapa[i]));
    }
    return normalizar(x);
}

// ---- kit funk ----

void rampa_final(Vetor &x, std::int64_t n) {  // som[-n:] *= np.linspace(1, 0, n)
    const auto r = linspace(1.0, 0.0, n);
    for (std::int64_t i = 0; i < n; ++i) x[x.size() - static_cast<std::size_t>(n) + static_cast<std::size_t>(i)] *= r[static_cast<std::size_t>(i)];
}

Audio kick_funk(double sr) {
    const auto t = tempo(inteiro(0.22 * sr), sr);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 50 + 240 * std::exp(-t[i] / 0.011);
    const auto seno = seno_da_fase(f, sr);
    auto clique = passa_alta(normais(11, t.size()), 2, 2000, sr);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double corpo = seno[i] * std::exp(-t[i] / 0.07);
        clique[i] = clique[i] * std::exp(-t[i] / 0.0015) * 0.6;
        som[i] = std::tanh(4.0 * (corpo + clique[i])) * std::exp(-t[i] / 0.045);
    }
    rampa_final(som, inteiro(0.01 * sr));
    return normalizar(som);
}

Audio tapa_funk(double sr) {
    const auto t = tempo(inteiro(0.14 * sr), sr);
    auto ruido = passa_banda(normais(12, t.size()), 1500, 7500, sr);
    double pico = 0.0;
    for (std::size_t i = 0; i < t.size(); ++i) {
        ruido[i] *= std::exp(-t[i] / 0.028);
        pico = std::max(pico, std::fabs(ruido[i]));
    }
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double corpo = std::sin(2 * PI * 230 * t[i]) * std::exp(-t[i] / 0.022) * 0.7;
        som[i] = std::tanh(3.0 * (ruido[i] / (pico + 1e-9) + corpo));
    }
    rampa_final(som, inteiro(0.008 * sr));
    return normalizar(som);
}

Audio hat_funk(double sr) {
    const auto t = tempo(inteiro(0.035 * sr), sr);
    auto ruido = passa_alta(normais(13, t.size()), 4, 8500, sr);
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] *= std::exp(-t[i] / 0.006);
    auto a = normalizar(ruido);
    escalar(a, 0.6f);
    return a;
}

Audio tambor_funk(double sr) {
    const auto t = tempo(inteiro(0.12 * sr), sr);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 205 + 130 * std::exp(-t[i] / 0.008);
    const auto seno = seno_da_fase(f, sr);
    auto tapa = passa_banda(normais(14, t.size()), 1000, 4500, sr);
    double pico = 0.0;
    for (std::size_t i = 0; i < t.size(); ++i) {
        tapa[i] *= std::exp(-t[i] / 0.005);
        pico = std::max(pico, std::fabs(tapa[i]));
    }
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double corpo = seno[i] * std::exp(-t[i] / 0.055);
        som[i] = std::tanh(3.0 * (corpo + 0.9 * tapa[i] / (pico + 1e-9)));
    }
    rampa_final(som, inteiro(0.008 * sr));
    return normalizar(som);
}

// ---- kit rock ----

Audio kick_rock(double sr) {
    const auto t = tempo(inteiro(0.30 * sr), sr);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 48 + 95 * std::exp(-t[i] / 0.026);
    const auto seno = seno_da_fase(f, sr);
    const auto clique = passa_alta(normais(31, t.size()), 2, 2600, sr);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double corpo = seno[i] * std::exp(-t[i] / 0.11);
        const double ataque = clique[i] * std::exp(-t[i] / 0.0018) * 0.32;
        som[i] = std::tanh(2.4 * (corpo + ataque)) * std::exp(-t[i] / 0.18);
    }
    rampa_final(som, inteiro(0.008 * sr));
    return normalizar(som);
}

Audio snare_rock(double sr) {
    const auto t = tempo(inteiro(0.24 * sr), sr);
    auto ruido = passa_banda(normais(32, t.size()), 450, 9000, sr);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 190 - 35 * std::exp(-t[i] / 0.012);
    const auto corpo = seno_da_fase(f, sr);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double envelopeRuido = std::exp(-t[i] / 0.045);
        const double envelopeCorpo = std::exp(-t[i] / 0.075);
        som[i] = std::tanh(2.3 * (0.72 * ruido[i] * envelopeRuido + 0.65 * corpo[i] * envelopeCorpo));
    }
    rampa_final(som, inteiro(0.01 * sr));
    return normalizar(som);
}

Audio hat_rock(double sr) {
    const auto t = tempo(inteiro(0.075 * sr), sr);
    auto ruido = passa_alta(normais(33, t.size()), 4, 6800, sr);
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] *= std::exp(-t[i] / 0.014);
    auto a = normalizar(ruido);
    escalar(a, 0.62f);
    return a;
}

Audio crash_rock(double sr) {
    const auto t = tempo(inteiro(0.55 * sr), sr);
    auto ruido = passa_alta(normais(34, t.size()), 2, 4200, sr);
    for (std::size_t i = 0; i < t.size(); ++i) ruido[i] *= std::exp(-t[i] / 0.23);
    rampa_final(ruido, inteiro(0.025 * sr));
    auto a = normalizar(ruido);
    escalar(a, 0.58f);
    return a;
}

}  // namespace

KitDeBateria kit_sintetizado(const std::string &estilo, double sr) {
    if (estilo == "funk") return {kick_funk(sr), tapa_funk(sr), hat_funk(sr), tambor_funk(sr)};
    if (estilo == "rock") return {kick_rock(sr), snare_rock(sr), hat_rock(sr), crash_rock(sr)};
    return {kick_house(sr), clap_house(sr), hat_house(sr), tambor_house(sr)};
}

KitDeBateria kit_com_samples(const std::string &estilo, const Audio *samples[4], double sr) {
    KitDeBateria kit = kit_sintetizado(estilo, sr);
    Audio *destino[4] = {&kit.kick, &kit.clap, &kit.hat, &kit.perc};
    for (int i = 0; i < 4; ++i) {
        if (!samples[i]) continue;
        Audio a = *samples[i];
        if (a.canais > 2) {
            a.canais = 2;
            a.dados.resize(2);
        }
        double pico = 0.0;  // _normalizar: pico de todo o array
        for (int c = 0; c < a.canais; ++c)
            for (std::int64_t k = 0; k < a.amostras; ++k) pico = std::max(pico, static_cast<double>(std::fabs(a.canal(c)[k])));
        for (int c = 0; c < a.canais; ++c)
            for (std::int64_t k = 0; k < a.amostras; ++k) a.canal(c)[k] = static_cast<float>(static_cast<double>(a.canal(c)[k]) / (pico + 1e-9));
        *destino[i] = std::move(a);
    }
    return kit;
}

Audio nota_808(int midi, std::int64_t duracao, double sr, bool seco, double desvioSemitons) {
    if (duracao <= 0) return Audio(1, 0, sr);
    const auto t = tempo(duracao, sr);
    const double f0 = 440.0 * std::pow(2.0, (static_cast<double>(midi - 69) + desvioSemitons) / 12);
    const double queda = seco ? 0.012 : 0.025, cauda = seco ? 0.2 : 0.9, drive = seco ? 3.5 : 2.2;
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = f0 * (1 + std::exp(-t[i] / queda));
    const auto seno = seno_da_fase(f, sr);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        som[i] = std::tanh(drive * seno[i] * std::exp(-t[i] / cauda));
        if (seco) som[i] *= std::exp(-t[i] / 0.09);  // o envelope depois da saturação
    }
    const std::int64_t soltura = std::min<std::int64_t>(inteiro(0.02 * sr), duracao / 3);
    if (soltura > 0) {
        const auto r = linspace(1.0, 0.0, soltura);
        for (std::int64_t i = 0; i < soltura; ++i) som[som.size() - static_cast<std::size_t>(soltura) + static_cast<std::size_t>(i)] *= r[static_cast<std::size_t>(i)];
    }
    const std::int64_t ataque = std::min<std::int64_t>(inteiro(0.002 * sr), duracao / 2);
    if (ataque > 0) {
        const auto r = linspace(0.0, 1.0, ataque);
        for (std::int64_t i = 0; i < ataque; ++i) som[static_cast<std::size_t>(i)] *= r[static_cast<std::size_t>(i)];
    }
    Audio a(1, duracao, sr);
    for (std::size_t i = 0; i < som.size(); ++i) a.canal(0)[i] = static_cast<float>(som[i] * 0.85);
    return a;
}

Audio nota_de_baixo(int midi, std::int64_t duracao, double sr, double desvioSemitons) {
    if (duracao <= 0) return Audio(1, 0, sr);
    const auto t = tempo(duracao, sr);
    const double f0 = 440.0 * std::pow(2.0, (static_cast<double>(midi - 69) + desvioSemitons) / 12);
    const int ate = std::max<int>(3, std::min<int>(12, static_cast<int>(4000 / f0)));
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double seno = std::sin(2 * PI * f0 * t[i]);
        double serra = 0.0;  // sum(...) do Python começa em 0 e soma na ordem dos harmônicos
        for (int h = 2; h < ate; ++h) serra += std::sin(2 * PI * f0 * h * t[i]) / h;
        som[i] = 0.75 * seno + 0.25 * serra;
    }
    const std::int64_t ataque = std::min<std::int64_t>(inteiro(0.004 * sr), duracao / 2);
    const std::int64_t soltura = std::min<std::int64_t>(inteiro(0.02 * sr), duracao / 4);
    Vetor envelope(t.size(), 0.85);
    if (ataque > 0) {
        const auto r = linspace(0.0, 1.0, ataque);
        for (std::int64_t i = 0; i < ataque; ++i) envelope[static_cast<std::size_t>(i)] = r[static_cast<std::size_t>(i)];
    }
    const std::int64_t fim_decaimento = std::min<std::int64_t>(ataque + inteiro(0.05 * sr), duracao);
    if (fim_decaimento > ataque) {
        const auto r = linspace(1.0, 0.85, fim_decaimento - ataque);
        for (std::int64_t i = 0; i < fim_decaimento - ataque; ++i) envelope[static_cast<std::size_t>(ataque + i)] = r[static_cast<std::size_t>(i)];
    }
    if (soltura > 0) {
        const auto r = linspace(1.0, 0.0, soltura);
        for (std::int64_t i = 0; i < soltura; ++i) envelope[envelope.size() - static_cast<std::size_t>(soltura) + static_cast<std::size_t>(i)] *= r[static_cast<std::size_t>(i)];
    }
    Audio a(1, duracao, sr);
    for (std::size_t i = 0; i < som.size(); ++i) a.canal(0)[i] = static_cast<float>(std::tanh(1.5 * som[i] * envelope[i]) * 0.8);
    return a;
}

Audio sirene(std::int64_t n, double tempo_s, double sr) {
    if (n <= 0) return Audio(1, 0, sr);
    const auto t = tempo(n, sr);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = 950 + 380 * std::sin(2 * PI * t[i] / (2 * tempo_s) - PI / 2);
    auto fase = soma_acumulada(f);
    Vetor som(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        fase[i] = 2 * PI * fase[i] / sr;
        double s = 0.0;
        for (int h : {1, 3, 5, 7}) s += std::sin(h * fase[i]) / h;
        som[i] = s;
    }
    const auto filtrado = dsp::sosfilt(dsp::butter(2, {3500.0}, "lowpass", sr), som.data(), som.size());
    Audio a(1, n, sr);
    for (std::size_t i = 0; i < filtrado.size(); ++i) a.canal(0)[i] = static_cast<float>(filtrado[i] * 0.5);
    const std::int64_t fade_in = std::min<std::int64_t>(inteiro(0.01 * sr), n / 2), fade_out = std::min<std::int64_t>(inteiro(0.02 * sr), n / 2);
    if (fade_in > 0) {
        const auto r = linspace(0.0, 1.0, fade_in);
        for (std::int64_t i = 0; i < fade_in; ++i) a.canal(0)[i] *= static_cast<float>(r[static_cast<std::size_t>(i)]);
    }
    if (fade_out > 0) {
        const auto r = linspace(1.0, 0.0, fade_out);
        for (std::int64_t i = 0; i < fade_out; ++i) a.canal(0)[n - fade_out + i] *= static_cast<float>(r[static_cast<std::size_t>(i)]);
    }
    return a;
}

Audio ruido_branco(std::int64_t n, std::uint64_t semente) {
    Pcg64 rng(semente);
    Audio a(1, n, SR);
    for (std::int64_t i = 0; i < n; ++i) a.canal(0)[i] = static_cast<float>(rng.standard_normal());
    return a;
}

}  // namespace remix::sintese
