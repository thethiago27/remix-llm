#include "metricas/metricas_render.hpp"

#include <algorithm>
#include <cmath>

#include "comum/numerico.hpp"
#include "metricas/lufs.hpp"
#include "render/grade.hpp"

namespace remix {
namespace {

using nlohmann::json;

json opcional(const std::optional<double> &v) { return v ? json(*v) : json(nullptr); }

Audio fatia(const Audio &a, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, a.amostras);
    ate = std::clamp<std::int64_t>(ate, de, a.amostras);
    Audio saida(a.canais, ate - de, a.taxa);
    for (std::int32_t c = 0; c < a.canais; ++c) std::copy(a.canal(c) + de, a.canal(c) + ate, saida.canal(c));
    return saida;
}

// sqrt(mean(mono[:n*hop].reshape(n, hop) ** 2, axis=1)) em float32, com a média dos canais do NumPy ((L + R) / 2)
std::vector<float> rmsPorBloco(const Audio &a, std::int64_t de, std::int64_t n, std::int64_t hop) {
    std::vector<float> rms(static_cast<std::size_t>(n));
    std::vector<float> bloco(static_cast<std::size_t>(hop));
    for (std::int64_t b = 0; b < n; ++b) {
        for (std::int64_t i = 0; i < hop; ++i) {
            const std::int64_t k = de + b * hop + i;
            const float m = a.canais == 2 ? (a.canal(0)[k] + a.canal(1)[k]) / 2.0f : a.canal(0)[k];
            bloco[static_cast<std::size_t>(i)] = m * m;
        }
        rms[static_cast<std::size_t>(b)] = std::sqrt(media(bloco.data(), hop));
    }
    return rms;
}

}  // namespace

std::optional<double> medirLufs(const Audio &audio, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, audio.amostras);
    ate = std::clamp<std::int64_t>(ate, de, audio.amostras);
    if (ate - de < static_cast<std::int64_t>(0.45 * 44100)) return std::nullopt;  // bloco mínimo do BS.1770 = 400 ms
    const auto valor = lufs_integrado(fatia(audio, de, ate));
    if (!valor || !std::isfinite(*valor)) return std::nullopt;
    return valor;
}

double fracaoVocalExposto(const Audio &vocal, const Audio &base, std::int64_t de, std::int64_t ate, int sr) {
    const std::int64_t hop = std::max<std::int64_t>(1, static_cast<std::int64_t>(0.1 * sr));
    ate = std::min({ate, vocal.amostras, base.amostras});
    const std::int64_t n = (ate - de) / hop;
    if (n <= 0) return 0.0;
    const auto vRms = rmsPorBloco(vocal, de, n, hop);
    const auto bRms = rmsPorBloco(base, de, n, hop);
    const float picoV = percentil<float>(vRms, 95.0);
    if (picoV < 1e-4f) return 0.0;
    const float limiar = static_cast<float>(static_cast<double>(picoV) * 0.12);
    std::int64_t ativos = 0, expostos = 0;
    for (std::int64_t i = 0; i < n; ++i) {
        const auto k = static_cast<std::size_t>(i);
        if (!(vRms[k] > limiar)) continue;
        ++ativos;
        if (bRms[k] < vRms[k] * 0.1f) ++expostos;  // base > 20 dB abaixo da voz
    }
    return ativos == 0 ? 0.0 : static_cast<double>(expostos) / static_cast<double>(ativos);
}

MetricasDoRender medirRender(const Audio &master, std::int64_t fimMusical, const Plano &plano, double bpm, double swing,
                             const Audio *vocal, const Audio &base, int sr) {
    const Grade grade{bpm, sr, swing};
    MetricasDoRender m;
    const std::int64_t fim = std::min(fimMusical, master.amostras);
    m.lufsIntegrado = medirLufs(master, 0, fim);
    float pico = 0.0f;
    for (std::int32_t c = 0; c < master.canais; ++c) {
        for (std::int64_t i = 0; i < master.amostras; ++i) pico = std::max(pico, std::abs(master.canal(c)[i]));
    }
    m.picoDbfs = 20.0 * std::log10(std::max(static_cast<double>(pico), 1e-9));

    int inicio = 0;
    for (const auto &secao : plano.secoes) {
        const std::int64_t a = grade.amostra(inicio);
        const std::int64_t b = std::min(grade.amostra(inicio + secao.compassos), master.amostras);
        MetricaDeSecao s;
        s.nome = secao.nome;
        s.compassos = secao.compassos;
        s.inicioS = static_cast<double>(a) / sr;
        s.fimS = static_cast<double>(b) / sr;
        s.lufsMix = medirLufs(master, a, b);
        const bool temVocal = vocal != nullptr && secao.vocal != ModoVocal::nenhum;
        if (temVocal) s.lufsVocal = medirLufs(*vocal, a, b);
        s.lufsBase = medirLufs(base, a, b);
        if (temVocal) s.vocalExpostoFrac = fracaoVocalExposto(*vocal, base, a, b, sr);
        m.secoes.push_back(std::move(s));
        inicio += secao.compassos;
    }
    return m;
}

json paraJSON(const MetricasDoRender &m) {
    json secoes = json::array();
    for (const auto &s : m.secoes) {
        secoes.push_back({{"nome", s.nome}, {"compassos", s.compassos}, {"inicio_s", s.inicioS}, {"fim_s", s.fimS},
                          {"lufs_mix", opcional(s.lufsMix)}, {"lufs_vocal", opcional(s.lufsVocal)},
                          {"lufs_base", opcional(s.lufsBase)}, {"vocal_exposto_frac", s.vocalExpostoFrac}});
    }
    return {{"lufs_integrado", opcional(m.lufsIntegrado)}, {"pico_dbfs", m.picoDbfs}, {"secoes", std::move(secoes)}};
}

}  // namespace remix
