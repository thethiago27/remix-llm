#include "render/master.hpp"

#include <algorithm>
#include <cmath>
#include <vector>

#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "efeitos/efeitos.hpp"
#include "metricas/lufs.hpp"

namespace remix {
namespace {

// `10 ** (db / 20)` do Python em float64; o produto com o float32 do áudio usa o valor arredondado para float.
float ganhoLinear(double db) { return static_cast<float>(std::pow(10.0, db / 20.0)); }

Audio limitar(const Audio &entrada) {
    efeitos::BrickwallLimiter teto(-1.0f, 80.0f, 5.0f, true);
    return efeitos::processar_efeito(entrada, teto);
}

void multiplicar(Audio &audio, float g) {
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        float *p = audio.canal(c);
        for (std::int64_t i = 0; i < audio.amostras; ++i) p[i] *= g;
    }
}

}  // namespace

Audio masterizar(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr, CapturaDoMaster *captura) {
    const auto n = mix.amostras;
    // remove DC e energia subsônica (< 28 Hz) que roubam headroom do compressor e do limiter
    const auto sos = dsp::butter(2, {28.0}, "highpass", sr);
    for (std::int32_t c = 0; c < mix.canais; ++c) {
        float *p = mix.canal(c);
        const std::vector<double> x(p, p + n);
        const auto y = dsp::sosfilt(sos, x.data(), x.size());
        for (std::int64_t i = 0; i < n; ++i) p[i] = static_cast<float>(y[static_cast<std::size_t>(i)]);
    }

    efeitos::Compressor compressor = agressivo ? efeitos::Compressor(-12.0f, 3.0f, 30.0f, 80.0f)
                                               : efeitos::Compressor(-14.0f, 2.0f, 15.0f, 150.0f);
    mix = efeitos::processar_efeito(mix, compressor);

    const std::int64_t cauda = n - fimMusical;
    if (cauda > 0) {
        const auto rampa = linspace(1.0, 0.0, cauda, true);
        for (std::int32_t c = 0; c < mix.canais; ++c) {
            float *p = mix.canal(c) + fimMusical;
            for (std::int64_t i = 0; i < cauda; ++i) p[i] *= static_cast<float>(rampa[static_cast<std::size_t>(i)]);
        }
    }

    const auto medir = [&](const Audio &a) {
        Audio parte(a.canais, fimMusical, a.taxa);
        for (std::int32_t c = 0; c < a.canais; ++c) std::copy_n(a.canal(c), fimMusical, parte.canal(c));
        return lufs_integrado(parte);
    };
    const auto lufs = medir(mix);
    if (lufs) multiplicar(mix, ganhoLinear(std::clamp(lufsAlvo - *lufs, -40.0, 24.0)));
    if (captura) captura->preLimiter = mix;
    Audio saida = limitar(mix);
    if (lufs) {
        // compensa a queda de LUFS causada pelos picos absorvidos pelo limiter (até +4 dB)
        const auto lufsPos = medir(saida);
        if (lufsPos && lufsAlvo - *lufsPos > 0.5) {
            const float ganho = ganhoLinear(std::clamp(lufsAlvo - *lufsPos, 0.0, 4.0));
            if (captura) captura->compensacaoDb = 20.0 * std::log10(static_cast<double>(ganho));
            multiplicar(saida, ganho);
            saida = limitar(saida);
        }
    }
    for (std::int32_t c = 0; c < saida.canais; ++c) {
        float *p = saida.canal(c);
        for (std::int64_t i = 0; i < saida.amostras; ++i) p[i] = std::clamp(p[i], -0.99f, 0.99f);
    }
    return saida;
}

}  // namespace remix
