// F-MASTER-ESTUDIO: cadeia de masterização de estúdio inspirada no CAutoMaster (Logic Pro Mastering Assistant).
#include "render/flags/master_estudio.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <limits>
#include <numbers>
#include <string>
#include <vector>

#include "comum/calibraveis.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "efeitos/efeitos.hpp"
#include "metricas/lufs.hpp"

namespace remix::flags {
namespace {

constexpr double PI = std::numbers::pi;
constexpr float TETO_ESTAGIO1_DB = -0.6f;
constexpr float TETO_TRUE_PEAK_DB = -1.0f;
constexpr double CORRELACAO_ALVO_ABERTURA = 0.55;
constexpr double CORRELACAO_PISO_SEGURO = 0.35;
constexpr double MATCH_EQ_LIMITE_DB = 2.5;
constexpr double CROSSOVER_GRAVE_HZ = 180.0;
constexpr double CROSSOVER_AGUDO_HZ = 2800.0;
constexpr double MONO_MAKER_HZ = 120.0;
constexpr double SPREAD_CORTE_HZ = 250.0;

struct BandaMatch {
    double freqCentroHz;
    double freqBaixaHz;
    double freqAltaHz;
    double q;
    double alvoHouseDb;  // relativo ao nível médio das 6 bandas
    double alvoFunkDb;   // relativo ao nível médio das 6 bandas
};

// 6 bandas logarítmicas de equilíbrio tonal (sub, grave, médio-grave, médios, presença, ar).
constexpr std::array<BandaMatch, 6> BANDAS_MATCH = {{
    {60.0,   30.0,   90.0,   0.9,  +2.0, +3.2},
    {150.0,  90.0,   220.0,  1.0,  +1.2, +1.8},
    {380.0,  220.0,  600.0,  1.0,  -0.5, -1.0},
    {1100.0, 600.0,  2000.0, 0.9,  -0.2, -0.4},
    {3500.0, 2000.0, 6000.0, 0.9,  -0.8, -1.2},
    {9500.0, 6000.0, 16000.0, 0.8, -1.7, -2.4},
}};

double energiaTotal(const Audio &audio, std::int64_t fim) {
    const std::int64_t n = std::min(fim, audio.amostras);
    if (n <= 0 || audio.canais <= 0) return 0.0;
    double soma = 0.0;
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const float *p = audio.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            const double v = static_cast<double>(p[i]);
            soma += v * v;
        }
    }
    return soma;
}

void compensarRms(Audio &processado, const Audio &referencia, std::int64_t fim) {
    const double eAtual = energiaTotal(processado, fim);
    const double eRef = energiaTotal(referencia, fim);
    if (!(eAtual > 1e-18) || !(eRef > 1e-18)) return;
    const double ganho = std::clamp(std::sqrt(eRef / eAtual), 0.25, 4.0);
    const float g = static_cast<float>(ganho);
    for (std::int32_t c = 0; c < processado.canais; ++c) {
        float *p = processado.canal(c);
        for (std::int64_t i = 0; i < processado.amostras; ++i) p[i] *= g;
    }
}

// Biquad peaking EQ (RBJ Audio EQ Cookbook), devolvido no formato SOS [b0, b1, b2, a0, a1, a2].
dsp::Secao biquadPeaking(double freqHz, double q, double ganhoDb, double sr) {
    if (std::abs(ganhoDb) < 1e-4 || freqHz <= 1.0 || freqHz >= 0.49 * sr) {
        return {1.0, 0.0, 0.0, 1.0, 0.0, 0.0};
    }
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

// Biquad high-shelf (RBJ Audio EQ Cookbook).
dsp::Secao biquadHighShelf(double freqHz, double slope, double ganhoDb, double sr) {
    if (std::abs(ganhoDb) < 1e-4 || freqHz <= 1.0 || freqHz >= 0.49 * sr) {
        return {1.0, 0.0, 0.0, 1.0, 0.0, 0.0};
    }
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

// Biquad low-shelf (RBJ Audio EQ Cookbook).
dsp::Secao biquadLowShelf(double freqHz, double slope, double ganhoDb, double sr) {
    if (std::abs(ganhoDb) < 1e-4 || freqHz <= 1.0 || freqHz >= 0.49 * sr) {
        return {1.0, 0.0, 0.0, 1.0, 0.0, 0.0};
    }
    const double a = std::pow(10.0, ganhoDb / 40.0);
    const double w0 = 2.0 * PI * freqHz / sr;
    const double cosW0 = std::cos(w0);
    const double sinW0 = std::sin(w0);
    const double alpha = sinW0 * 0.5 * std::sqrt(std::max((a + 1.0 / a) * (1.0 / std::max(slope, 0.2) - 1.0) + 2.0, 1e-6));
    const double twoSqrtAAlpha = 2.0 * std::sqrt(a) * alpha;
    const double b0 = a * ((a + 1.0) - (a - 1.0) * cosW0 + twoSqrtAAlpha);
    const double b1 = 2.0 * a * ((a - 1.0) - (a + 1.0) * cosW0);
    const double b2 = a * ((a + 1.0) - (a - 1.0) * cosW0 - twoSqrtAAlpha);
    const double a0 = (a + 1.0) + (a - 1.0) * cosW0 + twoSqrtAAlpha;
    const double a1 = -2.0 * ((a - 1.0) + (a + 1.0) * cosW0);
    const double a2 = (a + 1.0) + (a - 1.0) * cosW0 - twoSqrtAAlpha;
    return {b0 / a0, b1 / a0, b2 / a0, 1.0, a1 / a0, a2 / a0};
}

// Aplica uma cadeia SOS a todos os canais do Audio usando `sosfilt` (causal, funciona para qualquer comprimento).
Audio aplicarSos(const Audio &entrada, const dsp::Sos &sos) {
    if (sos.empty() || entrada.amostras <= 0) return entrada;
    Audio saida(entrada.canais, entrada.amostras, entrada.taxa);
    std::vector<double> buf(static_cast<std::size_t>(entrada.amostras));
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        const float *in = entrada.canal(c);
        for (std::int64_t i = 0; i < entrada.amostras; ++i) buf[static_cast<std::size_t>(i)] = static_cast<double>(in[i]);
        const auto y = dsp::sosfilt(sos, buf.data(), buf.size());
        float *out = saida.canal(c);
        for (std::int64_t i = 0; i < entrada.amostras; ++i) out[i] = static_cast<float>(y[static_cast<std::size_t>(i)]);
    }
    return saida;
}

// Linkwitz-Riley de 4ª ordem: cascata de dois Butterworth de 2ª ordem.
dsp::Sos lr4(double corteHz, const std::string &tipo, double sr) {
    const auto bw2 = dsp::butter(2, {corteHz}, tipo, sr);
    dsp::Sos sos = bw2;
    sos.insert(sos.end(), bw2.begin(), bw2.end());
    return sos;
}

// Mede energia relativa em dB nas 6 bandas logarítmicas sobre o sinal mono de `[0, fim)`.
std::array<double, 6> medirPerfilEspectralDb(const Audio &audio, std::int64_t fim, int sr) {
    std::array<double, 6> db{};
    const std::int64_t n = std::min(fim, audio.amostras);
    if (n <= 16 || audio.canais <= 0) return db;

    std::vector<double> mono(static_cast<std::size_t>(n), 0.0);
    for (std::int64_t i = 0; i < n; ++i) {
        double s = 0.0;
        for (std::int32_t c = 0; c < audio.canais; ++c) s += static_cast<double>(audio.canal(c)[i]);
        mono[static_cast<std::size_t>(i)] = s / static_cast<double>(audio.canais);
    }

    double somaDb = 0.0;
    for (std::size_t b = 0; b < BANDAS_MATCH.size(); ++b) {
        const double fLo = std::clamp(BANDAS_MATCH[b].freqBaixaHz, 20.0, 0.45 * sr);
        const double fHi = std::clamp(BANDAS_MATCH[b].freqAltaHz, fLo + 10.0, 0.48 * sr);
        const auto sos = dsp::butter(2, {fLo, fHi}, "bandpass", sr);
        const auto filtrado = dsp::sosfilt(sos, mono.data(), mono.size());
        double energia = 0.0;
        for (double v : filtrado) energia += v * v;
        const double rms = std::sqrt(energia / static_cast<double>(n) + 1e-18);
        db[b] = 20.0 * std::log10(rms);
        somaDb += db[b];
    }
    const double media = somaDb / static_cast<double>(BANDAS_MATCH.size());
    for (double &v : db) v -= media;
    return db;
}

std::optional<double> medirLufsTrecho(const Audio &audio, std::int64_t fimMusical) {
    const std::int64_t n = std::min(fimMusical, audio.amostras);
    if (n <= 0 || audio.canais <= 0) return std::nullopt;
    Audio parte(audio.canais, n, audio.taxa);
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        std::copy_n(audio.canal(c), n, parte.canal(c));
    }
    return lufs_integrado(parte);
}

}  // namespace

double correlacaoDeFase(const Audio &audio, std::int64_t fim) {
    if (audio.canais < 2) return 1.0;
    const std::int64_t n = std::min(fim, audio.amostras);
    if (n <= 0) return 1.0;
    const float *l = audio.canal(0);
    const float *r = audio.canal(1);
    double num = 0.0, eL = 0.0, eR = 0.0;
    for (std::int64_t i = 0; i < n; ++i) {
        const double xl = static_cast<double>(l[i]);
        const double xr = static_cast<double>(r[i]);
        num += xl * xr;
        eL += xl * xl;
        eR += xr * xr;
    }
    const double denom = std::sqrt(eL * eR);
    if (!(denom > 1e-18)) return 1.0;
    return std::clamp(num / denom, -1.0, 1.0);
}

Audio aplicarMatchEqAdaptativo(const Audio &entrada, std::int64_t fim, bool agressivo, int sr,
                               std::array<double, 6> *ganhosAplicadosDb) {
    std::array<double, 6> ganhosTotais{};
    if (ganhosAplicadosDb) *ganhosAplicadosDb = ganhosTotais;
    const std::int64_t n = std::min(fim, entrada.amostras);
    if (n <= 64 || energiaTotal(entrada, n) <= 1e-14) return entrada;

    // 3 passadas suaves de calibração espectral (inspiradas no CMatchEQFX::UpdateCoeffAndCaches).
    Audio atual = entrada;
    constexpr std::array<double, 3> PASSOS = {0.45, 0.35, 0.25};
    for (double passo : PASSOS) {
        const auto perfil = medirPerfilEspectralDb(atual, n, sr);
        dsp::Sos cadeia;
        cadeia.reserve(BANDAS_MATCH.size());
        for (std::size_t b = 0; b < BANDAS_MATCH.size(); ++b) {
            const double alvo = agressivo ? BANDAS_MATCH[b].alvoFunkDb : BANDAS_MATCH[b].alvoHouseDb;
            const double erro = alvo - perfil[b];
            const double desejadoTotal = std::clamp(ganhosTotais[b] + erro * passo, -MATCH_EQ_LIMITE_DB, MATCH_EQ_LIMITE_DB);
            const double delta = desejadoTotal - ganhosTotais[b];
            ganhosTotais[b] = desejadoTotal;
            if (std::abs(delta) < 0.05) continue;
            if (b == 0) {
                cadeia.push_back(biquadLowShelf(BANDAS_MATCH[b].freqCentroHz, 0.75, delta, sr));
            } else if (b + 1 == BANDAS_MATCH.size()) {
                cadeia.push_back(biquadHighShelf(BANDAS_MATCH[b].freqCentroHz, 0.75, delta, sr));
            } else {
                cadeia.push_back(biquadPeaking(BANDAS_MATCH[b].freqCentroHz, BANDAS_MATCH[b].q, delta, sr));
            }
        }
        if (!cadeia.empty()) atual = aplicarSos(atual, cadeia);
    }

    compensarRms(atual, entrada, n);
    if (ganhosAplicadosDb) *ganhosAplicadosDb = ganhosTotais;
    return atual;
}

Audio aplicarSpreadMidSideSeguro(const Audio &entrada, std::int64_t fim, int sr, double *fatorAplicado,
                                 double *correlacaoAntesOut, double *correlacaoDepoisOut) {
    const std::int64_t n = entrada.amostras;
    const std::int64_t fimAnalise = std::min(fim, n);
    const double corr0 = correlacaoDeFase(entrada, fimAnalise);
    if (correlacaoAntesOut) *correlacaoAntesOut = corr0;
    if (correlacaoDepoisOut) *correlacaoDepoisOut = corr0;
    if (fatorAplicado) *fatorAplicado = 1.0;

    if (entrada.canais < 2 || n <= 32 || energiaTotal(entrada, fimAnalise) <= 1e-14) return entrada;

    // 1. Decomposição Mid/Side: M = (L + R) / 2, S = (L - R) / 2.
    std::vector<double> mid(static_cast<std::size_t>(n));
    std::vector<double> side(static_cast<std::size_t>(n));
    const float *inL = entrada.canal(0);
    const float *inR = entrada.canal(1);
    for (std::int64_t i = 0; i < n; ++i) {
        const double l = static_cast<double>(inL[i]);
        const double r = static_cast<double>(inR[i]);
        mid[static_cast<std::size_t>(i)] = 0.5 * (l + r);
        side[static_cast<std::size_t>(i)] = 0.5 * (l - r);
    }

    // 2. Mono-maker abaixo de 120 Hz (4ª ordem) no canal Side (sub-grave firme e mono-compatível em pista).
    const auto hpMono = dsp::butter(4, {MONO_MAKER_HZ}, "highpass", sr);
    side = dsp::sosfilt(hpMono, side.data(), side.size());

    // 3. Separa Side acima de 250 Hz para alargamento suave apenas em médios/agudos.
    const auto hpSpread = dsp::butter(2, {SPREAD_CORTE_HZ}, "highpass", sr);
    const auto sideAlto = dsp::sosfilt(hpSpread, side.data(), side.size());

    // 4. Calibração iterativa do fator de largura monitorando correlação de fase (inspirado em AutoAdjustSpread/IterateSpreadMacro).
    auto reconstruir = [&](double fator) -> Audio {
        Audio out(2, n, entrada.taxa);
        float *oL = out.canal(0);
        float *oR = out.canal(1);
        const double extra = fator - 1.0;
        for (std::int64_t i = 0; i < n; ++i) {
            const std::size_t k = static_cast<std::size_t>(i);
            const double s = side[k] + extra * sideAlto[k];
            const double m = mid[k];
            oL[i] = static_cast<float>(m + s);
            oR[i] = static_cast<float>(m - s);
        }
        return out;
    };

    double fator = 1.0;
    Audio candidato = reconstruir(1.0);
    double corrAtual = correlacaoDeFase(candidato, fimAnalise);

    if (corrAtual >= CORRELACAO_ALVO_ABERTURA) {
        // Correlação saudável: tenta abrir suavemente (até 1,16×) recuando se cair abaixo do piso seguro.
        for (double tentativa : {1.16, 1.12, 1.08, 1.04, 1.0}) {
            Audio teste = reconstruir(tentativa);
            const double c = correlacaoDeFase(teste, fimAnalise);
            if (c >= CORRELACAO_PISO_SEGURO) {
                fator = tentativa;
                candidato = std::move(teste);
                corrAtual = c;
                break;
            }
        }
    } else if (corrAtual < CORRELACAO_PISO_SEGURO) {
        // Correlação baixa: fecha suavemente o Side alto para proteger mono-compatibilidade.
        for (double tentativa : {0.85, 0.72, 0.60}) {
            Audio teste = reconstruir(tentativa);
            const double c = correlacaoDeFase(teste, fimAnalise);
            fator = tentativa;
            candidato = std::move(teste);
            corrAtual = c;
            if (c >= CORRELACAO_PISO_SEGURO) break;
        }
    }

    compensarRms(candidato, entrada, fimAnalise);
    if (fatorAplicado) *fatorAplicado = fator;
    if (correlacaoDepoisOut) *correlacaoDepoisOut = corrAtual;
    return candidato;
}

Audio aplicarCompressorMultibanda(const Audio &entrada, bool agressivo, int sr) {
    if (entrada.amostras <= 32 || energiaTotal(entrada, entrada.amostras) <= 1e-14) return entrada;

    // 3 bandas Linkwitz-Riley de 4ª ordem (soma em fase plana: Low_ap + Mid + High == AllPass(entrada)).
    const auto lp1 = lr4(CROSSOVER_GRAVE_HZ, "lowpass", sr);
    const auto hp1 = lr4(CROSSOVER_GRAVE_HZ, "highpass", sr);
    const auto lp2 = lr4(CROSSOVER_AGUDO_HZ, "lowpass", sr);
    const auto hp2 = lr4(CROSSOVER_AGUDO_HZ, "highpass", sr);

    const Audio lowBruto = aplicarSos(entrada, lp1);
    const Audio midHigh = aplicarSos(entrada, hp1);

    // Alinhamento de fase da banda grave no segundo crossover (LR4_LP(f2) + LR4_HP(f2) é all-pass exato de f2).
    Audio lowLp2 = aplicarSos(lowBruto, lp2);
    const Audio lowHp2 = aplicarSos(lowBruto, hp2);
    for (std::int32_t c = 0; c < lowLp2.canais; ++c) {
        float *dst = lowLp2.canal(c);
        const float *src = lowHp2.canal(c);
        for (std::int64_t i = 0; i < lowLp2.amostras; ++i) dst[i] += src[i];
    }

    Audio bandaGrave = std::move(lowLp2);
    Audio bandaMedia = aplicarSos(midHigh, lp2);
    Audio bandaAguda = aplicarSos(midHigh, hp2);

    efeitos::Compressor compGrave(agressivo ? -13.0f : -15.0f, agressivo ? 2.8f : 2.2f, 25.0f, 110.0f);
    efeitos::Compressor compMedio(agressivo ? -12.0f : -14.0f, agressivo ? 2.2f : 1.8f, 18.0f, 125.0f);
    efeitos::Compressor compAgudo(agressivo ? -15.0f : -16.0f, agressivo ? 2.6f : 2.2f, 8.0f, 85.0f);

    bandaGrave = efeitos::processar_efeito(bandaGrave, compGrave);
    bandaMedia = efeitos::processar_efeito(bandaMedia, compMedio);
    bandaAguda = efeitos::processar_efeito(bandaAguda, compAgudo);

    Audio saida(entrada.canais, entrada.amostras, entrada.taxa);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        float *out = saida.canal(c);
        const float *g = bandaGrave.canal(c);
        const float *m = bandaMedia.canal(c);
        const float *a = bandaAguda.canal(c);
        for (std::int64_t i = 0; i < entrada.amostras; ++i) {
            out[i] = g[i] + m[i] + a[i];
        }
    }
    return saida;
}

Audio aplicarCaraterAnalogoComCompensacao(const Audio &entrada, bool agressivo, int sr) {
    const std::int64_t n = entrada.amostras;
    if (n <= 16 || energiaTotal(entrada, n) <= 1e-14) return entrada;

    // Saturação harmônica sutil (inspirada em CAnalogModelingMasteringChainFX / Valve/Punch) com oversampling 4× e anti-aliasing,
    // seguida de CurrentModelLevelCompensation (compensação exata de nível RMS).
    const double drive = agressivo ? 1.32 : 1.18;
    const double biasAssimetrico = agressivo ? 0.035 : 0.025;  // 2ª harmônica quente sutil
    const double mixMolhado = agressivo ? 0.35 : 0.25;
    const auto aa4x = dsp::butter(4, {0.42 * sr}, "lowpass", static_cast<double>(sr) * 4.0);

    Audio saida(entrada.canais, n, entrada.taxa);
    std::vector<double> up(static_cast<std::size_t>(n) * 4);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        const float *in = entrada.canal(c);
        // Interpolação linear 4× + modelador não-linear suave (tanh assimétrico com remoção de DC do viés)
        const double dcBias = std::tanh(biasAssimetrico);
        for (std::int64_t i = 0; i < n; ++i) {
            const double x0 = static_cast<double>(in[i]);
            const double x1 = (i + 1 < n) ? static_cast<double>(in[i + 1]) : x0;
            for (int k = 0; k < 4; ++k) {
                const double t = 0.25 * k;
                const double x = x0 + (x1 - x0) * t;
                const double sat = (std::tanh(drive * x + biasAssimetrico) - dcBias) / drive;
                up[static_cast<std::size_t>(i * 4 + k)] = sat;
            }
        }
        // Filtro anti-aliasing antes de decimar 4× de volta para `sr`
        const auto filtrado = dsp::sosfilt(aa4x, up.data(), up.size());
        float *out = saida.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            const double limpo = static_cast<double>(in[i]);
            const double quente = filtrado[static_cast<std::size_t>(i * 4)];
            out[i] = static_cast<float>((1.0 - mixMolhado) * limpo + mixMolhado * quente);
        }
    }

    compensarRms(saida, entrada, n);
    return saida;
}

Audio masterizarEstudio(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr,
                        CapturaDoMaster *captura, bool respeitarReducaoMaxima, RelatorioMasterEstudio *relatorio) {
    const std::int64_t n = mix.amostras;
    const std::int64_t fimValido = std::clamp(fimMusical, std::int64_t{0}, n);
    RelatorioMasterEstudio info;

    // 1. Passa-alta subsônico (28 Hz, remove DC e energia subsônica que rouba headroom).
    if (n > 16) {
        const auto hpSub = dsp::butter(2, {28.0}, "highpass", sr);
        mix = aplicarSos(mix, hpSub);
    }

    if (const auto lufs0 = medirLufsTrecho(mix, fimValido)) info.lufsEntrada = *lufs0;

    // 2. Match EQ espectral adaptativo em 3 passadas (±2,5 dB/banda).
    mix = aplicarMatchEqAdaptativo(mix, fimValido, agressivo, sr, &info.ganhosMatchEqDb);

    // 3. Stereo Spread Mid/Side com mono-maker < 120 Hz e guarda de correlação de fase.
    mix = aplicarSpreadMidSideSeguro(mix, fimValido, sr, &info.fatorSpread, &info.correlacaoAntes, &info.correlacaoDepois);

    // 4. Compressor multibanda de 3 bandas Linkwitz-Riley 4ª ordem.
    mix = aplicarCompressorMultibanda(mix, agressivo, sr);

    // 5. Saturação harmônica analógica suave oversampled 4× + compensação de nível RMS.
    mix = aplicarCaraterAnalogoComCompensacao(mix, agressivo, sr);

    // 6. Fade da cauda pós-musical (mesma rampa do master padrão).
    const std::int64_t cauda = n - fimValido;
    if (cauda > 0) {
        const auto rampa = linspace(1.0, 0.0, cauda, true);
        for (std::int32_t c = 0; c < mix.canais; ++c) {
            float *p = mix.canal(c) + fimValido;
            for (std::int64_t i = 0; i < cauda; ++i) p[i] *= static_cast<float>(rampa[static_cast<std::size_t>(i)]);
        }
    }

    // 7. Calibração iterativa ao alvo LUFS + Limiter Dual-Stage True Peak (inspirado em EstimateLoudnessMacrosBasedOnTargetLUFS + ProcessLimiter + ProcessLimiter2).
    const auto lufsPre = medirLufsTrecho(mix, fimValido);
    double ganhoDb = lufsPre ? std::clamp(lufsAlvo - *lufsPre, -40.0, 24.0) : 0.0;

    // Estágio 1: controle rápido de transientes (lookahead curto 2 ms, release 35 ms) absorve picos espúrios antes do teto True Peak.
    auto rodarDualStage = [&](double ganhoAplicadoDb, float *picoEstagio2Out, double *releaseUsadoOut, Audio *preLimFinalOut) -> Audio {
        Audio ganhoAplicado = mix;
        if (lufsPre || ganhoAplicadoDb != 0.0) master::multiplicar(ganhoAplicado, master::ganhoLinear(ganhoAplicadoDb));

        efeitos::BrickwallLimiter estagio1(TETO_ESTAGIO1_DB, 35.0f, 2.0f, false);
        Audio aposEstagio1 = efeitos::processar_efeito(ganhoAplicado, estagio1);
        if (preLimFinalOut) *preLimFinalOut = aposEstagio1;

        // Release adaptativo do estágio 2 proporcional à pressão do macro de loudness (65 ms .. 130 ms).
        const double pressao = std::clamp((ganhoAplicadoDb + 4.0) / 14.0, 0.0, 1.0);
        const float releaseMs = static_cast<float>(65.0 + pressao * 65.0);
        if (releaseUsadoOut) *releaseUsadoOut = releaseMs;

        efeitos::BrickwallLimiter estagio2(TETO_TRUE_PEAK_DB, releaseMs, 5.0f, true);
        Audio saida = efeitos::processar_efeito(aposEstagio1, estagio2);
        if (picoEstagio2Out) *picoEstagio2Out = estagio2.maior_pico();
        return saida;
    };

    float picoEstagio2 = 0.0f;
    Audio preLimiter;
    Audio saida = rodarDualStage(ganhoDb, &picoEstagio2, &info.releaseEstagio2Ms, captura ? &preLimiter : nullptr);

    const float tetoLin = master::tetoLinear();
    const double reducao = picoEstagio2 > tetoLin ? 20.0 * std::log10(static_cast<double>(picoEstagio2) / static_cast<double>(tetoLin)) : 0.0;
    info.reducaoPicoDb = reducao;

    if (respeitarReducaoMaxima) {
        // Composição com F-MASTER-DINAMICO: garante redução no estágio final dentro do teto calibrável.
        const double excesso = reducao - calibraveis::MASTER_DINAMICO_REDUCAO_MAX_DB;
        if (excesso > 0.0) {
            ganhoDb -= excesso;
            saida = rodarDualStage(ganhoDb, &picoEstagio2, &info.releaseEstagio2Ms, captura ? &preLimiter : nullptr);
            info.reducaoPicoDb = picoEstagio2 > tetoLin ? 20.0 * std::log10(static_cast<double>(picoEstagio2) / static_cast<double>(tetoLin)) : 0.0;
        }
        if (captura) {
            captura->preLimiter = std::move(preLimiter);
            captura->compensacaoDb = 0.0;
        }
    } else if (lufsPre) {
        // Ajuste fino iterativo de LUFS (até +3,0 dB) quando os picos absorvidos puxaram o loudness integrado para baixo do alvo.
        const auto lufsPos = medirLufsTrecho(saida, fimValido);
        double compensacao = 0.0;
        if (lufsPos && lufsAlvo - *lufsPos > 0.4) {
            compensacao = std::clamp(lufsAlvo - *lufsPos, 0.0, 3.0);
            saida = rodarDualStage(ganhoDb + compensacao, &picoEstagio2, &info.releaseEstagio2Ms, captura ? &preLimiter : nullptr);
            info.reducaoPicoDb = picoEstagio2 > tetoLin ? 20.0 * std::log10(static_cast<double>(picoEstagio2) / static_cast<double>(tetoLin)) : 0.0;
        }
        if (captura) {
            captura->preLimiter = std::move(preLimiter);
            captura->compensacaoDb = compensacao;
        }
    } else if (captura) {
        captura->preLimiter = std::move(preLimiter);
        captura->compensacaoDb = 0.0;
    }

    // Guarda de segurança final não-destrutiva (o estágio 2 True Peak em -1 dBTP ≈ 0,891 já fica bem abaixo de ±1,0).
    for (std::int32_t c = 0; c < saida.canais; ++c) {
        float *p = saida.canal(c);
        for (std::int64_t i = 0; i < saida.amostras; ++i) {
            if (!std::isfinite(p[i])) p[i] = 0.0f;
            else p[i] = std::clamp(p[i], -0.999f, 0.999f);
        }
    }

    if (const auto lufsFim = medirLufsTrecho(saida, fimValido)) info.lufsSaida = *lufsFim;
    if (relatorio) *relatorio = info;
    return saida;
}

void registrar_master_estudio(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_MASTER_ESTUDIO);
    flag.sintomas = {3, 5, 6};
    flag.buses = {"master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
