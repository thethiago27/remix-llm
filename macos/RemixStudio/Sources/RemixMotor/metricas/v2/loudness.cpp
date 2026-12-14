#include "metricas/v2/loudness.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "metricas/lufs.hpp"

namespace remix::v2 {
namespace {

constexpr double PI = 3.141592653589793238462643383279502884;
constexpr double GANHOS_DE_CANAL[5] = {1.0, 1.0, 1.0, 1.41, 1.41};  // BS.1770, como o pyloudnorm
constexpr double GATE_ABSOLUTO_LUFS = -70.0;
constexpr double GATE_RELATIVO_DO_LRA_LU = -20.0;
constexpr int SOBREAMOSTRAGEM = 4;

std::int64_t amostrasDe(double segundos, double taxa) { return static_cast<std::int64_t>(segundos * taxa); }  // trunca em direção ao zero

// I0 de Bessel pela série de potências (converge rápido para o beta 5 da janela de Kaiser).
double besselI0(double x) {
    double soma = 1.0, termo = 1.0;
    for (int k = 1; k < 200; ++k) {
        const double r = x / (2.0 * k);
        termo *= r * r;
        soma += termo;
        if (termo < 1e-17 * soma) break;
    }
    return soma;
}

// firwin(81, 1/4, window=("kaiser", 5.0)) · 4, o filtro que o `resample_poly(x, 4, 1)` do SciPy projeta.
const std::vector<double> &filtroDaSobreamostragem() {
    static const std::vector<double> h = [] {
        constexpr int metade = 10 * SOBREAMOSTRAGEM;
        constexpr int n = 2 * metade + 1;
        const double corte = 1.0 / SOBREAMOSTRAGEM;
        const double alfa = 0.5 * (n - 1);
        const double beta = 5.0;
        std::vector<double> c(static_cast<std::size_t>(n));
        for (int i = 0; i < n; ++i) {
            const double m = static_cast<double>(i) - alfa;
            const double x = corte * m;
            const double sinc = x == 0.0 ? 1.0 : std::sin(PI * x) / (PI * x);
            const double r = m / alfa;
            const double janela = besselI0(beta * std::sqrt(std::max(0.0, 1.0 - r * r))) / besselI0(beta);
            c[static_cast<std::size_t>(i)] = corte * sinc * janela;
        }
        double soma = 0.0;
        for (double v : c) soma += v;
        for (double &v : c) v = v / soma * SOBREAMOSTRAGEM;
        return c;
    }();
    return h;
}

}  // namespace

std::vector<double> potenciaPonderadaK(const Audio &audio, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    const auto n = static_cast<std::size_t>(ate - de);
    std::vector<double> potencia(n, 0.0);
    const Biquad estagios[2] = {iir_high_shelf(4.0, 1.0 / std::sqrt(2.0), 1500.0, audio.taxa), iir_high_pass(0.0, 0.5, 38.0, audio.taxa)};
    for (std::int32_t c = 0; c < std::min<std::int32_t>(audio.canais, 5); ++c) {
        std::vector<double> y(audio.canal(c) + de, audio.canal(c) + ate);
        for (const auto &e : estagios) y = dsp::lfilter({e.b.begin(), e.b.end()}, {e.a.begin(), e.a.end()}, y.data(), y.size());
        const double g = GANHOS_DE_CANAL[c];
        for (std::size_t i = 0; i < n; ++i) potencia[i] += g * y[i] * y[i];
    }
    return potencia;
}

SerieDeLoudness loudnessEmJanelas(const std::vector<double> &potencia, double taxa, double janelaS, double passoS) {
    SerieDeLoudness serie;
    serie.taxa = taxa;
    serie.janela = amostrasDe(janelaS, taxa);
    serie.passo = std::max<std::int64_t>(1, amostrasDe(passoS, taxa));
    const auto total = static_cast<std::int64_t>(potencia.size());
    if (serie.janela <= 0 || total < serie.janela) return serie;
    std::vector<double> acumulado(potencia.size() + 1, 0.0);  // np.cumsum, como a triagem
    for (std::size_t i = 0; i < potencia.size(); ++i) acumulado[i + 1] = acumulado[i] + potencia[i];
    for (std::int64_t inicio = 0; inicio + serie.janela <= total; inicio += serie.passo) {
        const double media = (acumulado[static_cast<std::size_t>(inicio + serie.janela)] - acumulado[static_cast<std::size_t>(inicio)]) /
                             static_cast<double>(serie.janela);
        serie.lufs.push_back(media > 0.0 ? -0.691 + 10.0 * std::log10(media) : -std::numeric_limits<double>::infinity());
    }
    return serie;
}

std::optional<double> lra(const SerieDeLoudness &shortTerm, double duracaoS) {
    if (duracaoS < DURACAO_MINIMA_DO_LRA_S) return std::nullopt;
    std::vector<double> acima;
    for (double v : shortTerm.lufs)
        if (std::isfinite(v) && v > GATE_ABSOLUTO_LUFS) acima.push_back(v);
    if (acima.empty()) return std::nullopt;
    double potencia = 0.0;
    for (double v : acima) potencia += std::pow(10.0, v / 10.0);
    const double relativo = 10.0 * std::log10(potencia / static_cast<double>(acima.size())) + GATE_RELATIVO_DO_LRA_LU;
    std::vector<double> dentro;
    for (double v : acima)
        if (v > relativo) dentro.push_back(v);
    if (dentro.empty()) return std::nullopt;
    return percentil<double>(dentro, 95.0) - percentil<double>(dentro, 10.0);
}

double picoDeAmostra(const Audio &audio, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    float pico = 0.0f;
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const float *x = audio.canal(c);
        for (std::int64_t i = de; i < ate; ++i) pico = std::max(pico, std::abs(x[i]));
    }
    return static_cast<double>(pico);
}

double truePeak(const Audio &audio, std::int64_t de, std::int64_t ate, const Cancelamento *cancelamento) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    const auto &h = filtroDaSobreamostragem();
    const std::int64_t metade = 10 * SOBREAMOSTRAGEM;
    const std::int64_t n = ate - de;
    constexpr std::int64_t borda = 10;
    double pico = picoDeAmostra(audio, de, ate);
    // fase p: os coeficientes h[p + 40 + 4m], m de -10 a ⌊(40 - p) / 4⌋, já na ordem do x que eles multiplicam
    std::vector<double> fases[SOBREAMOSTRAGEM];
    for (int p = 0; p < SOBREAMOSTRAGEM; ++p) {
        for (std::int64_t m = -borda; p + metade + SOBREAMOSTRAGEM * m <= 2 * metade; ++m) {
            fases[p].push_back(h[static_cast<std::size_t>(p + metade + SOBREAMOSTRAGEM * m)]);
        }
    }
    std::vector<double> x(static_cast<std::size_t>(n + 2 * borda), 0.0);  // fora do trecho, x vale 0 (borda "constant" do upfirdn)
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const float *origem = audio.canal(c) + de;
        for (std::int64_t i = 0; i < n; ++i) x[static_cast<std::size_t>(i + borda)] = static_cast<double>(origem[i]);
        // y[4q + p] = Σ_m h[p + 40 + 4m] · x[q - m]: com m = -10 + j, o x lido é x[q + 10 - j], que no vetor com borda é x[q + 20 - j]
        for (std::int64_t q = 0; q < n; ++q) {
            if (cancelamento && (q & 0xFFFF) == 0) cancelamento->verificar();
            const double *base = x.data() + q + 2 * borda;
            for (int p = 0; p < SOBREAMOSTRAGEM; ++p) {
                const auto &f = fases[p];
                double y = 0.0;
                for (std::size_t j = 0; j < f.size(); ++j) y += f[j] * base[-static_cast<std::int64_t>(j)];
                pico = std::max(pico, std::abs(y));
            }
        }
    }
    return pico;
}

std::optional<double> emDb(double linear) {
    if (!(linear > 0.0)) return std::nullopt;
    return 20.0 * std::log10(linear);
}

std::optional<double> lufsIntegradoDoTrecho(const Audio &audio, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    if (audio.canais < 1 || audio.canais > 5) return std::nullopt;
    if (static_cast<double>(ate - de) < 0.4 * audio.taxa) return std::nullopt;
    std::vector<std::vector<double>> canais(static_cast<std::size_t>(audio.canais));
    for (std::int32_t c = 0; c < audio.canais; ++c) canais[static_cast<std::size_t>(c)].assign(audio.canal(c) + de, audio.canal(c) + ate);
    const auto valor = lufs_integrado(canais, audio.taxa);
    if (!valor || !std::isfinite(*valor)) return std::nullopt;
    return valor;
}

LoudnessV2 medirLoudnessV2(const Audio &audio, std::int64_t de, std::int64_t ate, const Cancelamento *cancelamento) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    const auto verificar = [cancelamento] {
        if (cancelamento) cancelamento->verificar();
    };
    LoudnessV2 r;
    r.lufsIntegrado = lufsIntegradoDoTrecho(audio, de, ate);
    verificar();
    r.picoAmostraDbfs = emDb(picoDeAmostra(audio, de, ate));
    r.truePeakDbtp = emDb(truePeak(audio, de, ate, cancelamento));
    if (r.truePeakDbtp && r.lufsIntegrado) r.plrDb = *r.truePeakDbtp - *r.lufsIntegrado;
    verificar();

    const auto potencia = potenciaPonderadaK(audio, de, ate);
    verificar();
    r.momentary = loudnessEmJanelas(potencia, audio.taxa, JANELA_MOMENTARY_S);
    r.shortTerm = loudnessEmJanelas(potencia, audio.taxa, JANELA_SHORT_TERM_S);
    r.lraLu = lra(r.shortTerm, static_cast<double>(ate - de) / audio.taxa);

    std::vector<double> finitos;
    for (double v : r.shortTerm.lufs)
        if (std::isfinite(v)) finitos.push_back(v);
    if (!finitos.empty()) {
        r.shortTermP10 = percentil<double>(finitos, 10.0);
        r.shortTermP50 = percentil<double>(finitos, 50.0);
        r.shortTermP95 = percentil<double>(finitos, 95.0);
        r.shortTermMax = *std::max_element(finitos.begin(), finitos.end());
    }
    for (double v : r.momentary.lufs)
        if (std::isfinite(v)) r.momentaryMax = r.momentaryMax ? std::max(*r.momentaryMax, v) : v;
    return r;
}

}  // namespace remix::v2
