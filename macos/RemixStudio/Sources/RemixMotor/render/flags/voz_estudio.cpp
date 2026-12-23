// F-VOZ-ESTUDIO: cadeia vocal de estúdio inspirada no CAutoVox / ProcessMainVocalChain (Logic Pro).
#include "render/flags/voz_estudio.hpp"

#include <algorithm>
#include <cmath>
#include <numbers>
#include <string>
#include <vector>

#include "dsp/filtros.hpp"
#include "efeitos/efeitos.hpp"

namespace remix::flags {
namespace {

constexpr double PI = std::numbers::pi;
constexpr double HPF_VOZ_HZ = 95.0;
constexpr double LAMA_LO_HZ = 220.0;
constexpr double LAMA_HI_HZ = 400.0;
constexpr double CORPO_LO_HZ = 250.0;
constexpr double CORPO_HI_HZ = 4000.0;
constexpr double SIBILANCIA_LO_HZ = 5500.0;
constexpr double SIBILANCIA_HI_HZ = 9000.0;
constexpr double DEESSER_MAX_REDUCAO_DB = 6.0;
constexpr double LAMA_MAX_REDUCAO_DB = 3.5;

double energiaAudio(const Audio &a) {
    double s = 0.0;
    for (std::int32_t c = 0; c < a.canais; ++c) {
        const float *p = a.canal(c);
        for (std::int64_t i = 0; i < a.amostras; ++i) {
            const double v = static_cast<double>(p[i]);
            s += v * v;
        }
    }
    return s;
}

dsp::Secao biquadPeakingVoz(double freqHz, double q, double ganhoDb, double sr) {
    const double a = std::pow(10.0, ganhoDb / 40.0);
    const double w0 = 2.0 * PI * freqHz / sr;
    const double cosW0 = std::cos(w0);
    const double alpha = std::sin(w0) / (2.0 * std::max(q, 0.2));
    const double b0 = 1.0 + alpha * a;
    const double b1 = -2.0 * cosW0;
    const double b2 = 1.0 - alpha * a;
    const double a0 = 1.0 + alpha / a;
    const double a1 = -2.0 * cosW0;
    const double a2 = 1.0 - alpha / a;
    return {b0 / a0, b1 / a0, b2 / a0, 1.0, a1 / a0, a2 / a0};
}

dsp::Secao biquadHighShelfVoz(double freqHz, double slope, double ganhoDb, double sr) {
    const double a = std::pow(10.0, ganhoDb / 40.0);
    const double w0 = 2.0 * PI * freqHz / sr;
    const double cosW0 = std::cos(w0);
    const double sinW0 = std::sin(w0);
    const double alpha = sinW0 * 0.5 * std::sqrt(std::max((a + 1.0 / a) * (1.0 / std::max(slope, 0.2) - 1.0) + 2.0, 1e-6));
    const double twoSqrtAAlpha = 2.0 * std::sqrt(a) * alpha;
    const double b0 = a * ((a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha);
    const double b1 = -2.0 * a * ((a - 1.0) + (a + 1.0) * cosW0);
    const double b2 = a * ((a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha);
    const double a0 = (a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha;
    const double a1 = 2.0 * ((a - 1.0) - (a + 1.0) * cosW0);
    const double a2 = (a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha;
    return {b0 / a0, b1 / a0, b2 / a0, 1.0, a1 / a0, a2 / a0};
}

std::vector<double> envelopeSuave(const std::vector<double> &sinal, double ataqueMs, double releaseMs, double sr) {
    const double cA = std::exp(-1.0 / std::max(1.0, ataqueMs * 0.001 * sr));
    const double cR = std::exp(-1.0 / std::max(1.0, releaseMs * 0.001 * sr));
    std::vector<double> env(sinal.size(), 0.0);
    double y = 0.0;
    for (std::size_t i = 0; i < sinal.size(); ++i) {
        const double x = std::abs(sinal[i]);
        const double c = x > y ? cA : cR;
        y = c * y + (1.0 - c) * x;
        env[i] = y;
    }
    return env;
}

}  // namespace

Audio processarVozEstudio(const Audio &entrada, int sr, RelatorioVozEstudio *relatorio, Audio *acompanhante) {
    RelatorioVozEstudio info;
    if (relatorio) *relatorio = info;
    const std::int64_t n = entrada.amostras;
    if (n <= 32 || entrada.canais <= 0 || energiaAudio(entrada) <= 1e-14) return entrada;

    const double fs = static_cast<double>(sr);
    const auto sosHpf = dsp::butter(2, {HPF_VOZ_HZ}, "highpass", fs);
    const auto sosLama = dsp::butter(2, {LAMA_LO_HZ, LAMA_HI_HZ}, "bandpass", fs);
    const auto sosCorpo = dsp::butter(2, {CORPO_LO_HZ, CORPO_HI_HZ}, "bandpass", fs);
    const auto sosSib = dsp::butter(2, {SIBILANCIA_LO_HZ, std::min(SIBILANCIA_HI_HZ, 0.45 * fs)}, "bandpass", fs);
    const dsp::Sos sosPresencaAr = {
        biquadPeakingVoz(3200.0, 1.1, +1.5, fs),
        biquadHighShelfVoz(10000.0, 0.75, +1.0, fs),
    };

    // 1. Filtra todos os canais com HPF 95 Hz e calcula mono de detecção.
    std::vector<std::vector<double>> canais(static_cast<std::size_t>(entrada.canais));
    std::vector<double> mono(static_cast<std::size_t>(n), 0.0);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        std::vector<double> x(static_cast<std::size_t>(n));
        const float *p = entrada.canal(c);
        for (std::int64_t i = 0; i < n; ++i) x[static_cast<std::size_t>(i)] = static_cast<double>(p[i]);
        canais[static_cast<std::size_t>(c)] = dsp::sosfilt(sosHpf, x.data(), x.size());
        for (std::int64_t i = 0; i < n; ++i) mono[static_cast<std::size_t>(i)] += canais[static_cast<std::size_t>(c)][static_cast<std::size_t>(i)];
    }
    const double invCanais = 1.0 / static_cast<double>(entrada.canais);
    for (double &m : mono) m *= invCanais;

    // 2. Detectores dinâmicos (lama 220–400 Hz e sibilância 5,5–9,0 kHz relativos ao corpo vocal 250–4000 Hz).
    // Ataque do corpo igualmente rápido (2 ms) para que transientes/plosivas iniciais não disparem falso de-esser.
    const auto envCorpo = envelopeSuave(dsp::sosfilt(sosCorpo, mono.data(), mono.size()), 2.0, 65.0, fs);
    const auto envLama = envelopeSuave(dsp::sosfilt(sosLama, mono.data(), mono.size()), 15.0, 90.0, fs);
    const auto envSib = envelopeSuave(dsp::sosfilt(sosSib, mono.data(), mono.size()), 2.0, 45.0, fs);

    std::vector<double> ganhoLama(static_cast<std::size_t>(n), 1.0);
    std::vector<double> ganhoSib(static_cast<std::size_t>(n), 1.0);
    double somaLamaDb = 0.0;
    double somaSibDb = 0.0;
    double maxSibDb = 0.0;
    std::int64_t ativas = 0;

    for (std::size_t i = 0; i < static_cast<std::size_t>(n); ++i) {
        const double ref = envCorpo[i] + 1e-6;
        if (envCorpo[i] > 1e-4 || envSib[i] > 1e-4) {
            ++ativas;
            // Excesso de médio-graves (lama) quando a razão lama/corpo ultrapassa -6 dB e há energia absoluta real
            double redLamaDb = 0.0;
            if (envLama[i] > 0.005) {
                const double razaoLamaDb = 20.0 * std::log10((envLama[i] + 1e-7) / ref);
                const double excessoLama = std::max(0.0, razaoLamaDb - (-6.0));
                redLamaDb = std::clamp(excessoLama * 0.45, 0.0, LAMA_MAX_REDUCAO_DB);
            }
            ganhoLama[i] = std::pow(10.0, -redLamaDb / 20.0);
            somaLamaDb += redLamaDb;

            // Excesso de sibilância quando a razão 5,5–9 kHz / corpo ultrapassa -12 dB e há energia sibilante real (> -42 dBFS)
            double redSibDb = 0.0;
            if (envSib[i] > 0.008) {
                const double razaoSibDb = 20.0 * std::log10((envSib[i] + 1e-7) / ref);
                const double excessoSib = std::max(0.0, razaoSibDb - (-12.0));
                redSibDb = std::clamp(excessoSib * 0.65, 0.0, DEESSER_MAX_REDUCAO_DB);
            }
            ganhoSib[i] = std::pow(10.0, -redSibDb / 20.0);
            somaSibDb += redSibDb;
            maxSibDb = std::max(maxSibDb, redSibDb);
        }
    }
    if (ativas > 0) {
        info.reducaoMediaLamaDb = somaLamaDb / static_cast<double>(ativas);
        info.reducaoMediaDeEsserDb = somaSibDb / static_cast<double>(ativas);
        info.reducaoMaximaDeEsserDb = maxSibDb;
    }

    // 3. Aplica atenuação split-band (lama + de-esser) + presença/ar em cada canal.
    Audio saida(entrada.canais, n, entrada.taxa);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        const auto &ch = canais[static_cast<std::size_t>(c)];
        const auto bandaLama = dsp::sosfilt(sosLama, ch.data(), ch.size());
        const auto bandaSib = dsp::sosfilt(sosSib, ch.data(), ch.size());
        std::vector<double> tratado(static_cast<std::size_t>(n));
        for (std::size_t i = 0; i < static_cast<std::size_t>(n); ++i) {
            tratado[i] = ch[i] - (1.0 - ganhoLama[i]) * bandaLama[i] - (1.0 - ganhoSib[i]) * bandaSib[i];
        }
        tratado = dsp::sosfilt(sosPresencaAr, tratado.data(), tratado.size());
        float *out = saida.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            const double v = tratado[static_cast<std::size_t>(i)];
            out[i] = std::isfinite(v) ? static_cast<float>(v) : 0.0f;
        }
    }

    // 4. Compensação exata de energia RMS para preservar o balanço com o instrumental e com F-VOZ-POR-SECAO.
    const double eAtual = energiaAudio(saida);
    const double eRef = energiaAudio(entrada);
    float gCompensacao = 1.0f;
    if (eAtual > 1e-18 && eRef > 1e-18) {
        const float g = static_cast<float>(std::clamp(std::sqrt(eRef / eAtual), 0.35, 3.0));
        gCompensacao = g;
        for (std::int32_t c = 0; c < saida.canais; ++c) {
            float *p = saida.canal(c);
            for (std::int64_t i = 0; i < n; ++i) p[i] *= g;
        }
    }

    // O acompanhante (tarefa 48.1): a mesma cadeia, com os ganhos por amostra e o `g` da voz inteira, sem o limiter (o que ele tira fica no
    // resíduo, que é a voz menos o acompanhante)
    if (acompanhante && acompanhante->canais == entrada.canais && acompanhante->amostras == n) {
        for (std::int32_t c = 0; c < acompanhante->canais; ++c) {
            float *p = acompanhante->canal(c);
            std::vector<double> x(static_cast<std::size_t>(n));
            for (std::int64_t i = 0; i < n; ++i) x[static_cast<std::size_t>(i)] = static_cast<double>(p[i]);
            const auto ch = dsp::sosfilt(sosHpf, x.data(), x.size());
            const auto bandaLama = dsp::sosfilt(sosLama, ch.data(), ch.size());
            const auto bandaSib = dsp::sosfilt(sosSib, ch.data(), ch.size());
            std::vector<double> tratado(static_cast<std::size_t>(n));
            for (std::size_t i = 0; i < static_cast<std::size_t>(n); ++i) {
                tratado[i] = ch[i] - (1.0 - ganhoLama[i]) * bandaLama[i] - (1.0 - ganhoSib[i]) * bandaSib[i];
            }
            tratado = dsp::sosfilt(sosPresencaAr, tratado.data(), tratado.size());
            for (std::int64_t i = 0; i < n; ++i) {
                const double v = tratado[static_cast<std::size_t>(i)];
                p[i] = std::isfinite(v) ? static_cast<float>(v) * gCompensacao : 0.0f;
            }
        }
    }

    // 5. Proteção de pico suave no bus vocal (-1,0 dBFS).
    efeitos::BrickwallLimiter protetor(-1.0f, 55.0f, 3.0f, false);
    saida = efeitos::processar_efeito(saida, protetor);

    if (relatorio) *relatorio = info;
    return saida;
}

void registrar_voz_estudio(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_VOZ_ESTUDIO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {6};
    flag.buses = {"vocal", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
