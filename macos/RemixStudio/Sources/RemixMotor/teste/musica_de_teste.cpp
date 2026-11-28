#include "teste/musica_de_teste.hpp"

#include <algorithm>
#include <cmath>
#include <vector>

#include "comum/numerico.hpp"
#include "comum/pcg64.hpp"
#include "comum/pcm.hpp"
#include "dsp/filtros.hpp"

namespace remix::teste {
namespace {

constexpr double PI = 3.141592653589793238462643383279502884;
constexpr double SR = 44100.0;
using Vetor = std::vector<double>;

double hz(double midi) { return 440.0 * std::pow(2.0, (midi - 69) / 12); }
std::int64_t am(double s) { return static_cast<std::int64_t>(std::nearbyint(s * SR)); }  // int(round(s * SR))

Vetor arange_sobre_sr(std::int64_t n) {
    Vetor t(static_cast<std::size_t>(n));
    for (std::int64_t i = 0; i < n; ++i) t[static_cast<std::size_t>(i)] = static_cast<double>(i) / SR;
    return t;
}

void somar(Vetor &bus, double ini_s, const Vetor &som, double ganho = 1.0) {
    const std::int64_t a = am(ini_s);
    const std::int64_t b = std::min<std::int64_t>(a + static_cast<std::int64_t>(som.size()), static_cast<std::int64_t>(bus.size()));
    for (std::int64_t i = a; i < b; ++i) bus[static_cast<std::size_t>(i)] += som[static_cast<std::size_t>(i - a)] * ganho;
}

Vetor serra(double f, double dur, int n_h) {  // sum(np.sin(2*pi*f*h*t) / h for h in range(1, n_h))
    const auto t = arange_sobre_sr(am(dur));
    Vetor r(t.size(), 0.0);
    for (std::size_t i = 0; i < t.size(); ++i) {
        double acc = 0.0;
        for (int h = 1; h < n_h; ++h) acc += std::sin(2 * PI * f * h * t[i]) / h;
        r[i] = acc;
    }
    return r;
}

Vetor voz(int midi, double dur) {
    const auto t = arange_sobre_sr(am(dur));
    const double f0 = hz(midi);
    Vetor f(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) f[i] = f0 * (1 + 0.006 * std::sin(2 * PI * 5.5 * t[i]));
    Vetor fase(t.size());
    double acc = 0.0;
    for (std::size_t i = 0; i < t.size(); ++i) {
        acc += f[i];
        fase[i] = 2 * PI * acc / SR;
    }
    Vetor fonte(t.size(), 0.0);
    for (std::size_t i = 0; i < t.size(); ++i) {
        double s = 0.0;
        for (int h = 1; h < 25; ++h)
            if (hz(midi) * h < 9000) s += std::sin(h * fase[i]) / h;
        fonte[i] = s;
    }
    Vetor form(t.size(), 0.0);
    const std::pair<double, double> formantes[3] = {{800, 1.0}, {1200, 0.6}, {2600, 0.25}};
    for (const auto &[c, g] : formantes) {
        const auto y = dsp::sosfilt(dsp::butter(2, {c * 0.85, c * 1.15}, "bandpass", SR), fonte.data(), fonte.size());
        for (std::size_t i = 0; i < t.size(); ++i) form[i] += g * y[i];
    }
    Vetor saida(t.size());
    for (std::size_t i = 0; i < t.size(); ++i) {
        const double env = std::min(1.0, std::min(t[i] / 0.03, (dur - t[i]) / 0.06));
        saida[i] = form[i] * std::clamp(env, 0.0, 1.0);
    }
    return saida;
}

struct Nota { int passo, dur, nota; };
const Nota MELODIA_VERSO[] = {{0, 2, 57}, {2, 1, 59}, {3, 1, 60}, {4, 3, 60}, {8, 2, 64}, {10, 2, 62}, {12, 3, 60}};
const Nota MELODIA_REFRAO[] = {{0, 2, 69}, {2, 2, 67}, {4, 3, 64}, {8, 1, 65}, {9, 1, 67}, {10, 2, 69}, {12, 4, 72}};

Audio para_audio(const Vetor &x, double escala) {  // (x / pico).astype(float32) e depois gravar em PCM_16 e ler de volta
    Audio a(1, static_cast<std::int64_t>(x.size()), SR);
    for (std::size_t i = 0; i < x.size(); ++i) a.canal(0)[i] = quantizar_como_wav(static_cast<float>(x[i] / escala), 16);
    return a;
}

}  // namespace

MusicaDeTeste gerar_musica_de_teste(const Cancelamento *cancelamento, Progresso *progresso) {
    const double tempo = 60.0 / 118;
    const double anacruse = 2 * tempo;
    const int acordes[4][3] = {{57, 60, 64}, {53, 57, 60}, {48, 52, 55}, {55, 59, 62}};
    const int raizes[4] = {45, 41, 36, 43};
    struct Parte { int compassos; int tipo; };  // 0 intro, 1 verso, 2 refrão, 3 outro
    const Parte estrutura[] = {{8, 0}, {16, 1}, {8, 2}, {8, 1}, {8, 2}, {4, 3}};
    Pcg64 rng(3);
    auto normais = [&](std::size_t n) {
        Vetor v(n);
        for (auto &x : v) x = rng.standard_normal();
        return v;
    };

    const auto tk = arange_sobre_sr(am(0.3));
    Vetor f_kick(tk.size());
    for (std::size_t i = 0; i < tk.size(); ++i) f_kick[i] = 50 + 90 * std::exp(-tk[i] / 0.04);
    Vetor som_kick(tk.size());
    double acc = 0.0;
    for (std::size_t i = 0; i < tk.size(); ++i) {
        acc += f_kick[i];
        som_kick[i] = std::sin(2 * PI * acc / SR) * std::exp(-tk[i] / 0.15);
    }
    const auto tc = arange_sobre_sr(am(0.2));
    Vetor som_caixa(tc.size());
    {
        const auto n = normais(tc.size());
        const auto filtrado = dsp::sosfilt(dsp::butter(2, {1500.0, 6000.0}, "bandpass", SR), n.data(), n.size());
        for (std::size_t i = 0; i < tc.size(); ++i) som_caixa[i] = (filtrado[i] + 0.4 * std::sin(2 * PI * 190 * tc[i])) * std::exp(-tc[i] / 0.05);
    }
    const auto th = arange_sobre_sr(am(0.05));
    Vetor som_hat(th.size());
    {
        const auto n = normais(th.size());
        const auto filtrado = dsp::sosfilt(dsp::butter(4, {8000.0}, "highpass", SR), n.data(), n.size());
        for (std::size_t i = 0; i < th.size(); ++i) som_hat[i] = filtrado[i] * std::exp(-th[i] / 0.012);
    }

    std::int64_t total_compassos = 0;
    for (const auto &p : estrutura) total_compassos += p.compassos;
    const double total = anacruse + static_cast<double>(total_compassos) * 4 * tempo + 2;  // sum(c)*4*tempo
    const std::size_t n = static_cast<std::size_t>(am(total));
    Vetor bateria(n, 0.0), baixo(n, 0.0), outros(n, 0.0), vocal(n, 0.0);
    somar(bateria, 0, som_hat, 0.3);
    somar(bateria, tempo, som_caixa, 0.3);

    int compasso = 0;
    for (const auto &parte : estrutura) {
        for (int k = 0; k < parte.compassos; ++k) {
            if (cancelamento) cancelamento->verificar();
            if (progresso) progresso->informar(static_cast<double>(compasso) / static_cast<double>(total_compassos), "música de teste");
            const double t0 = anacruse + compasso * 4 * tempo;
            const int ac = compasso % 4;
            for (int t_i = 0; t_i < 4; ++t_i) {
                const double tb = t0 + t_i * tempo;
                if (parte.tipo == 0 || parte.tipo == 3) {
                    if (t_i == 0) somar(bateria, tb, som_kick, 0.9);
                } else {
                    if (t_i == 0 || t_i == 2) somar(bateria, tb, som_kick, 1.0);
                    if (t_i == 1 || t_i == 3) somar(bateria, tb, som_caixa, parte.tipo == 1 ? 0.6 : 0.8);
                }
                for (double meio : {0.0, 0.5}) somar(bateria, tb + meio * tempo, som_hat, parte.tipo != 2 ? 0.25 : 0.35);
                if (parte.tipo != 0) {
                    const std::int64_t nb = am(tempo * 0.9);
                    auto s = serra(hz(raizes[ac]), tempo * 0.9, 8);
                    for (std::int64_t i = 0; i < nb && i < static_cast<std::int64_t>(s.size()); ++i)
                        s[static_cast<std::size_t>(i)] *= std::exp(-(static_cast<double>(i) / SR) / 0.4);
                    somar(baixo, tb, s, 0.5);
                }
            }
            for (int nota : acordes[ac]) somar(outros, t0, serra(hz(nota), 4 * tempo, 6), parte.tipo != 2 ? 0.06 : 0.09);
            if (parte.tipo == 1 || parte.tipo == 2) {
                const bool verso = parte.tipo == 1;
                const int meia = (compasso % 2) * 8;
                for (const auto &m : verso ? MELODIA_VERSO : MELODIA_REFRAO) {
                    if (meia <= m.passo && m.passo < meia + 8)
                        somar(vocal, t0 + (m.passo - meia) * tempo / 2, voz(m.nota, m.dur * tempo / 2), verso ? 0.25 : 0.4);
                }
            }
            ++compasso;
        }
    }

    Vetor soma(n, 0.0);  // sum(stems.values()) = 0 + bateria + baixo + outros + vocal
    for (std::size_t i = 0; i < n; ++i) soma[i] = (((0.0 + bateria[i]) + baixo[i]) + outros[i]) + vocal[i];
    double maximo = 0.0;
    for (double v : soma) maximo = std::max(maximo, std::fabs(v));
    const double pico = std::max(maximo, 1e-9) / 0.9;
    MusicaDeTeste r;
    r.stems = {para_audio(bateria, pico), para_audio(baixo, pico), para_audio(outros, pico), para_audio(vocal, pico)};
    r.mix = para_audio(soma, pico);
    if (progresso) progresso->informar(1.0, "música de teste");
    return r;
}

}  // namespace remix::teste
