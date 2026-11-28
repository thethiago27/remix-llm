// Implementação de LadderFilter (JUCE ddaa091) e varreduras `_varrer_filtro_com_cauda` / `_varrer_filtro`.
#include "efeitos/ladder.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "efeitos/cadeia.hpp"

namespace remix::efeitos {

LadderFilter::LadderFilter(ModoLadder modo, float corte_hz, float ressonancia, float drive)
    : estados_(2) {
    // Inicializa tabela de 128 pontos de std::tanh em [-5, 5], igual a LookupTableTransform<float>.
    constexpr float min_in = -5.0f;
    constexpr float max_in = 5.0f;
    lut_escala_ = static_cast<float>(NUM_PONTOS_LUT - 1) / (max_in - min_in);
    lut_deslocamento_ = -min_in * lut_escala_;
    for (std::size_t i = 0; i < NUM_PONTOS_LUT; ++i) {
        const float t = static_cast<float>(i) / static_cast<float>(NUM_PONTOS_LUT - 1);
        const float x = std::clamp(min_in + t * (max_in - min_in), min_in, max_in);
        lut_tanh_[i] = std::tanh(x);
    }
    lut_tanh_[NUM_PONTOS_LUT] = lut_tanh_[NUM_PONTOS_LUT - 1];

    // Ordem de inicialização do juce::dsp::LadderFilter + Pedalboard::LadderFilter.
    definir_taxa(1000.0f);
    definir_ressonancia(0.0f);
    definir_drive(1.2f);
    modo_ = ModoLadder::LPF24;
    definir_modo(ModoLadder::LPF12);

    definir_modo(modo);
    definir_corte_hz(corte_hz);
    definir_ressonancia(ressonancia);
    definir_drive(drive);
}

void LadderFilter::definir_modo(ModoLadder modo) noexcept {
    if (modo == modo_) return;
    switch (modo) {
        case ModoLadder::LPF12: a_ = {0.0f, 0.0f, 1.0f, 0.0f, 0.0f}; comp_ = 0.5f; break;
        case ModoLadder::HPF12: a_ = {1.0f, -2.0f, 1.0f, 0.0f, 0.0f}; comp_ = 0.0f; break;
        case ModoLadder::BPF12: a_ = {0.0f, 0.0f, -1.0f, 1.0f, 0.0f}; comp_ = 0.5f; break;
        case ModoLadder::LPF24: a_ = {0.0f, 0.0f, 0.0f, 0.0f, 1.0f}; comp_ = 0.5f; break;
        case ModoLadder::HPF24: a_ = {1.0f, -4.0f, 6.0f, -4.0f, 1.0f}; comp_ = 0.0f; break;
        case ModoLadder::BPF24: a_ = {0.0f, 0.0f, 1.0f, -2.0f, 1.0f}; comp_ = 0.5f; break;
    }
    constexpr float ganho_saida = 1.2f;
    for (float &v : a_) v *= ganho_saida;
    modo_ = modo;
    resetar();
}

void LadderFilter::definir_corte_hz(float corte_hz) noexcept {
    corte_hz_ = corte_hz;
    atualizar_corte();
}

void LadderFilter::definir_ressonancia(float ressonancia) {
    if (ressonancia < 0.0f || ressonancia > 1.0f) {
        throw ErroDeEntrada("LadderFilter: ressonância deve estar em [0, 1].");
    }
    ressonancia_ = ressonancia;
    atualizar_ressonancia();
}

void LadderFilter::definir_drive(float drive) {
    if (drive < 1.0f) {
        throw ErroDeEntrada("LadderFilter: drive deve ser >= 1.0.");
    }
    drive_ = drive;
    ganho_ = std::pow(drive_, -2.642f) * 0.6103f + 0.3903f;
    drive2_ = drive_ * 0.04f + 0.96f;
    ganho2_ = std::pow(drive2_, -2.642f) * 0.6103f + 0.3903f;
}

void LadderFilter::definir_taxa(float nova_taxa) noexcept {
    escala_corte_ = static_cast<float>(-2.0 * PI) / nova_taxa;
    constexpr double rampa_s = 0.05;
    suav_corte_.resetar(static_cast<double>(nova_taxa), rampa_s);
    suav_ressonancia_.resetar(static_cast<double>(nova_taxa), rampa_s);
    atualizar_corte();
}

void LadderFilter::atualizar_corte() noexcept {
    suav_corte_.definir_alvo(std::exp(corte_hz_ * escala_corte_));
}

void LadderFilter::atualizar_ressonancia() noexcept {
    suav_ressonancia_.definir_alvo(0.1f + ressonancia_ * 0.9f);
}

float LadderFilter::saturar(float x) const noexcept {
    const float limitado = std::clamp(x, -5.0f, 5.0f);
    const float indice = lut_escala_ * limitado + lut_deslocamento_;
    const auto i = static_cast<std::size_t>(indice);
    const float frac = indice - static_cast<float>(i);
    const float x0 = lut_tanh_[i];
    const float x1 = lut_tanh_[i + 1];
    return x0 + frac * (x1 - x0);
}

void LadderFilter::preparar(const Especificacao &spec) {
    if (ultima_spec_.precisa_repreparar(spec)) {
        definir_taxa(static_cast<float>(spec.taxa));
        estados_.resize(spec.canais);
        resetar();
        ultima_spec_ = spec;
    }
}

void LadderFilter::resetar() {
    for (auto &s : estados_) s.fill(0.0f);
    suav_corte_.definir_imediato(suav_corte_.alvo());
    suav_ressonancia_.definir_imediato(suav_ressonancia_.alvo());
}

float LadderFilter::processar_amostra(float entrada, std::size_t canal) noexcept {
    auto &s = estados_[canal];

    const float a1 = valor_corte_;
    const float g = a1 * (-1.0f) + 1.0f;
    const float b0 = g * 0.76923076923f;
    const float b1 = g * 0.23076923076f;

    const float dx = ganho_ * saturar(drive_ * entrada);
    const float a = dx + valor_ressonancia_ * (-4.0f) * (ganho2_ * saturar(drive2_ * s[4]) - dx * comp_);

    const float b = b1 * s[0] + a1 * s[1] + b0 * a;
    const float c = b1 * s[1] + a1 * s[2] + b0 * b;
    const float d = b1 * s[2] + a1 * s[3] + b0 * c;
    const float e = b1 * s[3] + a1 * s[4] + b0 * d;

    s[0] = a;
    s[1] = b;
    s[2] = c;
    s[3] = d;
    s[4] = e;

    return a * a_[0] + b * a_[1] + c * a_[2] + d * a_[3] + e * a_[4];
}

int LadderFilter::processar(BlocoDeAudio bloco) {
    const std::size_t n_canais = bloco.n_canais;
    const std::size_t n = bloco.n_amostras;
    for (std::size_t i = 0; i < n; ++i) {
        valor_corte_ = suav_corte_.proximo();
        valor_ressonancia_ = suav_ressonancia_.proximo();
        for (std::size_t c = 0; c < n_canais; ++c) {
            float *buf = bloco.canal(c);
            buf[i] = processar_amostra(buf[i], c);
        }
    }
    return static_cast<int>(n);
}

Audio varrer_filtro_com_cauda(const Audio &audio, LadderFilter &filtro,
                              float inicio_hz, float fim_hz,
                              std::int64_t duracao_varredura,
                              std::int64_t bloco,
                              std::int64_t crossfade_fim) {
    if (bloco <= 0) throw ErroDeEntrada("varrer_filtro_com_cauda: bloco deve ser positivo.");
    Audio saida(audio.canais, audio.amostras, audio.taxa);
    if (audio.canais <= 0 || audio.amostras <= 0) return saida;

    const auto n_canais = static_cast<std::size_t>(audio.canais);
    for (std::size_t c = 0; c < n_canais; ++c) {
        std::memcpy(saida.canal(static_cast<std::int32_t>(c)),
                    audio.canal(static_cast<std::int32_t>(c)),
                    static_cast<std::size_t>(audio.amostras) * sizeof(float));
    }

    std::vector<float *> ponteiros(n_canais);
    for (std::size_t c = 0; c < n_canais; ++c) ponteiros[c] = saida.canal(static_cast<std::int32_t>(c));

    const std::int64_t n = audio.amostras;
    const double denom = static_cast<double>(std::max<std::int64_t>(duracao_varredura - 1, 1));
    const double razao = static_cast<double>(fim_hz) / static_cast<double>(inicio_hz);

    for (std::int64_t i = 0; i < n; i += bloco) {
        const std::int64_t tam = std::min<std::int64_t>(bloco, n - i);
        const double progresso = std::min(static_cast<double>(i) / denom, 1.0);
        const float freq = static_cast<float>(static_cast<double>(inicio_hz) * std::pow(razao, progresso));
        filtro.definir_corte_hz(freq);

        if (i == 0) filtro.resetar();
        const std::uint32_t sub_max = static_cast<std::uint32_t>(std::min<std::int64_t>(BLOCO_PADRAO, tam));
        filtro.preparar(Especificacao{audio.taxa, sub_max, static_cast<std::uint32_t>(audio.canais)});

        for (std::int64_t off = 0; off < tam; off += BLOCO_PADRAO) {
            const std::int64_t sub = std::min<std::int64_t>(BLOCO_PADRAO, tam - off);
            filtro.processar(BlocoDeAudio{
                ponteiros.data(), n_canais, static_cast<std::size_t>(i + off), static_cast<std::size_t>(sub)});
        }
    }

    if (crossfade_fim > 0 && n > 0) {
        const std::int64_t cf = std::min<std::int64_t>(crossfade_fim, n);
        const auto mistura = linspace(0.0, 1.0, cf, true);
        const std::int64_t inicio_cf = n - cf;
        for (std::size_t c = 0; c < n_canais; ++c) {
            float *s = saida.canal(static_cast<std::int32_t>(c)) + inicio_cf;
            const float *orig = audio.canal(static_cast<std::int32_t>(c)) + inicio_cf;
            for (std::int64_t j = 0; j < cf; ++j) {
                const float m = static_cast<float>(mistura[static_cast<std::size_t>(j)]);
                s[j] = s[j] * (1.0f - m) + orig[j] * m;
            }
        }
    }

    return saida;
}

Audio varrer_filtro(const Audio &audio, LadderFilter &filtro,
                    float inicio_hz, float fim_hz, std::int64_t bloco) {
    return varrer_filtro_com_cauda(audio, filtro, inicio_hz, fim_hz, audio.amostras, bloco, 0);
}

}  // namespace remix::efeitos
