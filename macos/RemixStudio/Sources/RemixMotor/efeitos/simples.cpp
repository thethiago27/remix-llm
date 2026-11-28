// Implementação dos efeitos simples (HighpassFilter, LowpassFilter, Gain, Distortion, Delay).
#include "efeitos/simples.hpp"

#include <algorithm>
#include <cmath>

#include "comum/erros.hpp"

namespace remix::efeitos {

namespace {

int processar_iir_primeira_ordem(BlocoDeAudio bloco, float b0, float b1, float a1, std::vector<float> &estado) noexcept {
    const std::size_t n_canais = bloco.n_canais;
    const std::size_t n = bloco.n_amostras;
    if (estado.size() < n_canais) estado.resize(n_canais, 0.0f);
    for (std::size_t c = 0; c < n_canais; ++c) {
        float *buf = bloco.canal(c);
        float lv1 = estado[c];
        for (std::size_t i = 0; i < n; ++i) {
            const float entrada = buf[i];
            const float saida = entrada * b0 + lv1;
            buf[i] = saida;
            lv1 = (entrada * b1) - (saida * a1);
        }
        zerar_denormal(lv1);
        estado[c] = lv1;
    }
    return static_cast<int>(n);
}

}  // namespace

// ---------- FiltroPassaAlta ----------

void FiltroPassaAlta::preparar(const Especificacao &spec) {
    if (spec.taxa <= 0.0 || corte_hz_ <= 0.0f || corte_hz_ > static_cast<float>(spec.taxa * 0.5)) {
        throw ErroDeEntrada("FiltroPassaAlta: corte ou taxa inválidos.");
    }
    const float n = std::tan(static_cast<float>(PI) * corte_hz_ / static_cast<float>(spec.taxa));
    const float a0_inv = 1.0f / (n + 1.0f);
    b0_ = 1.0f * a0_inv;
    b1_ = -1.0f * a0_inv;
    a1_ = (n - 1.0f) * a0_inv;

    if (ultima_spec_.precisa_repreparar(spec)) {
        estado_.assign(spec.canais, 0.0f);
        ultima_spec_ = spec;
    }
}

int FiltroPassaAlta::processar(BlocoDeAudio bloco) {
    return processar_iir_primeira_ordem(bloco, b0_, b1_, a1_, estado_);
}

void FiltroPassaAlta::resetar() {
    std::fill(estado_.begin(), estado_.end(), 0.0f);
}

// ---------- FiltroPassaBaixa ----------

void FiltroPassaBaixa::preparar(const Especificacao &spec) {
    if (spec.taxa <= 0.0 || corte_hz_ <= 0.0f || corte_hz_ > static_cast<float>(spec.taxa * 0.5)) {
        throw ErroDeEntrada("FiltroPassaBaixa: corte ou taxa inválidos.");
    }
    const float n = std::tan(static_cast<float>(PI) * corte_hz_ / static_cast<float>(spec.taxa));
    const float a0_inv = 1.0f / (n + 1.0f);
    b0_ = n * a0_inv;
    b1_ = n * a0_inv;
    a1_ = (n - 1.0f) * a0_inv;

    if (ultima_spec_.precisa_repreparar(spec)) {
        estado_.assign(spec.canais, 0.0f);
        ultima_spec_ = spec;
    }
}

int FiltroPassaBaixa::processar(BlocoDeAudio bloco) {
    return processar_iir_primeira_ordem(bloco, b0_, b1_, a1_, estado_);
}

void FiltroPassaBaixa::resetar() {
    std::fill(estado_.begin(), estado_.end(), 0.0f);
}

// ---------- Ganho ----------

int Ganho::processar(BlocoDeAudio bloco) {
    const float g = ganho_linear_;
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *buf = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) buf[i] *= g;
    }
    return static_cast<int>(bloco.n_amostras);
}

// ---------- Distorcao ----------

void Distorcao::preparar(const Especificacao &spec) {
    if (ultima_spec_.precisa_repreparar(spec)) ultima_spec_ = spec;
    ganho_linear_ = db_para_ganho(drive_db_);
}

int Distorcao::processar(BlocoDeAudio bloco) {
    const float g = ganho_linear_;
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *buf = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            buf[i] = std::tanh(buf[i] * g);
        }
    }
    return static_cast<int>(bloco.n_amostras);
}

// ---------- Delay ----------

Delay::Delay(float atraso_s, float feedback, float mix) {
    definir_atraso_s(atraso_s);
    definir_feedback(feedback);
    definir_mix(mix);
}

void Delay::definir_atraso_s(float atraso_s) {
    if (atraso_s < 0.0f || atraso_s > static_cast<float>(ATRASO_MAXIMO_S)) {
        throw ErroDeEntrada("Delay: delay_seconds deve estar em [0, 30].");
    }
    atraso_s_ = atraso_s;
}

void Delay::definir_feedback(float feedback) {
    if (feedback < 0.0f || feedback > 1.0f) {
        throw ErroDeEntrada("Delay: feedback deve estar em [0, 1].");
    }
    feedback_ = feedback;
}

void Delay::definir_mix(float mix) {
    if (mix < 0.0f || mix > 1.0f) {
        throw ErroDeEntrada("Delay: mix deve estar em [0, 1].");
    }
    mix_ = mix;
}

void Delay::preparar(const Especificacao &spec) {
    if (ultima_spec_.precisa_repreparar(spec)) {
        linha_.definir_atraso_maximo(static_cast<int>(ATRASO_MAXIMO_S * spec.taxa));
        linha_.preparar(spec);
        ultima_spec_ = spec;
    }
    linha_.definir_atraso(static_cast<int>(atraso_s_ * spec.taxa));
}

int Delay::processar(BlocoDeAudio bloco) {
    if (atraso_s_ == 0.0f) return static_cast<int>(bloco.n_amostras);

    linha_.definir_atraso(static_cast<int>(atraso_s_ * ultima_spec_.taxa));
    const float seco = 1.0f - mix_;
    const float molhado = mix_;
    const float fb = feedback_;

    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *buf = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            const float atrasado = linha_.retirar(c);
            linha_.empurrar(c, buf[i] + fb * atrasado);
            buf[i] = buf[i] * seco + molhado * atrasado;
        }
    }
    return static_cast<int>(bloco.n_amostras);
}

void Delay::resetar() {
    linha_.resetar();
}

}  // namespace remix::efeitos
