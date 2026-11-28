// Implementação de Compressor e BallisticsFilter (porta fiel do JUCE ddaa091).
#include "efeitos/compressor.hpp"

#include <algorithm>
#include <cmath>

#include "comum/erros.hpp"

namespace remix::efeitos {

// ---------- FiltroDeBalistica ----------

FiltroDeBalistica::FiltroDeBalistica() noexcept {
    fator_exp_ = -2.0 * PI * 1000.0 / taxa_;
    definir_ataque_ms(ataque_ms_);
    definir_release_ms(release_ms_);
}

void FiltroDeBalistica::definir_ataque_ms(float ataque_ms) noexcept {
    ataque_ms_ = ataque_ms;
    cte_ataque_ = calcular_cte(ataque_ms_);
}

void FiltroDeBalistica::definir_release_ms(float release_ms) noexcept {
    release_ms_ = release_ms;
    cte_release_ = calcular_cte(release_ms_);
}

void FiltroDeBalistica::preparar(const Especificacao &spec) {
    taxa_ = spec.taxa;
    fator_exp_ = -2.0 * PI * 1000.0 / taxa_;
    definir_ataque_ms(ataque_ms_);
    definir_release_ms(release_ms_);
    y_ant_.assign(spec.canais, 0.0f);
    resetar();
}

void FiltroDeBalistica::resetar(float valor_inicial) noexcept {
    std::fill(y_ant_.begin(), y_ant_.end(), valor_inicial);
}

float FiltroDeBalistica::processar_amostra(std::size_t canal, float entrada) noexcept {
    const float abs_in = std::abs(entrada);
    const float cte = (abs_in > y_ant_[canal]) ? cte_ataque_ : cte_release_;
    const float res = abs_in + cte * (y_ant_[canal] - abs_in);
    y_ant_[canal] = res;
    return res;
}

void FiltroDeBalistica::zerar_denormais() noexcept {
    for (float &v : y_ant_) zerar_denormal(v);
}

float FiltroDeBalistica::calcular_cte(float tempo_ms) const noexcept {
    return tempo_ms < 1.0e-3f ? 0.0f : static_cast<float>(std::exp(fator_exp_ / static_cast<double>(tempo_ms)));
}

// ---------- Compressor ----------

Compressor::Compressor(float threshold_db, float ratio, float attack_ms, float release_ms) {
    definir_threshold_db(threshold_db);
    definir_ratio(ratio);
    definir_attack_ms(attack_ms);
    definir_release_ms(release_ms);
}

void Compressor::definir_threshold_db(float threshold_db) noexcept {
    threshold_db_ = threshold_db;
    atualizar();
}

void Compressor::definir_ratio(float ratio) {
    if (ratio < 1.0f) {
        throw ErroDeEntrada("Compressor: ratio deve ser >= 1.0.");
    }
    ratio_ = ratio;
    atualizar();
}

void Compressor::definir_attack_ms(float attack_ms) noexcept {
    attack_ms_ = attack_ms;
    atualizar();
}

void Compressor::definir_release_ms(float release_ms) noexcept {
    release_ms_ = release_ms;
    atualizar();
}

void Compressor::atualizar() noexcept {
    threshold_linear_ = db_para_ganho(threshold_db_, -200.0f);
    threshold_inverso_ = threshold_linear_ > 0.0f ? (1.0f / threshold_linear_) : 0.0f;
    ratio_inverso_ = 1.0f / ratio_;
    envelope_.definir_ataque_ms(attack_ms_);
    envelope_.definir_release_ms(release_ms_);
}

void Compressor::preparar(const Especificacao &spec) {
    if (ultima_spec_.precisa_repreparar(spec)) {
        envelope_.preparar(spec);
        atualizar();
        resetar();
        ultima_spec_ = spec;
    }
}

void Compressor::resetar() {
    envelope_.resetar();
}

int Compressor::processar(BlocoDeAudio bloco) {
    const float expoente = ratio_inverso_ - 1.0f;
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *buf = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            const float x = buf[i];
            const float env = envelope_.processar_amostra(c, x);
            const float ganho = (env < threshold_linear_) ? 1.0f : std::pow(env * threshold_inverso_, expoente);
            buf[i] = ganho * x;
        }
    }
    return static_cast<int>(bloco.n_amostras);
}

}  // namespace remix::efeitos
