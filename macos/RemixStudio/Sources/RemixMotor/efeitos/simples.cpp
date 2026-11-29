// Efeitos simples do pedalboard 0.9.26 (HighpassFilter, LowpassFilter, Gain, Distortion e Delay). Bit a bit iguais ao pedalboard
// arm64 nas fixtures de dsp/efeitos.json e em sinais longos com vários blocos (tarefa 13.6).
#include "efeitos/simples.hpp"

#include <cmath>
#include <string>

#include "comum/erros.hpp"

namespace remix::efeitos {

// ---------- FiltroDePrimeiraOrdem ----------

void FiltroDePrimeiraOrdem::preparar(const Especificacao &spec) {
    // ArrayCoefficients::makeFirstOrderHighPass/LowPass, em float: n = tan(pi · f / taxa), b = {1, -1} ou {n, n}, a = {n + 1, n - 1}.
    // O JUCE só tem jassert para o corte, então um corte fora de (0, taxa/2] também não é rejeitado aqui.
    const float n = std::tan(static_cast<float>(PI) * corte_hz_ / static_cast<float>(spec.taxa));
    const bool alta = tipo_ == Tipo::passa_alta;
    const float b0 = alta ? 1.0f : n;
    const float b1 = alta ? -1.0f : n;
    const float a0 = n + 1.0f;
    const float a1 = n - 1.0f;
    // Coefficients::assignImpl multiplica pelo inverso de a0 (não divide), e a0 = 0 zera os coeficientes.
    const float a0_inv = a0 != 0.0f ? 1.0f / a0 : 0.0f;
    b0_ = b0 * a0_inv;
    b1_ = b1 * a0_inv;
    a1_ = a1 * a0_inv;

    // HighpassFilter::prepare troca os coeficientes sempre; o ProcessorDuplicator (e o estado zerado) só quando a spec muda.
    if (ultima_spec_.precisa_repreparar(spec)) {
        estado_.assign(spec.canais, 0.0f);
        ultima_spec_ = spec;
    }
}

int FiltroDePrimeiraOrdem::processar(BlocoDeAudio bloco) {
    if (estado_.size() < bloco.n_canais) estado_.resize(bloco.n_canais, 0.0f);
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *x = bloco.canal(c);
        float lv1 = estado_[c];
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            // Filter::processInternal de ordem 1: `input * b0 + lv1` e `(input * b1) - (output * a1)`, com as fusões do clang.
            const float entrada = x[i];
            const float saida = mul_soma_fundida(entrada, b0_, lv1);
            lv1 = mul_soma_fundida(entrada, b1_, -(saida * a1_));
            x[i] = saida;
        }
        zerar_denormal(lv1);  // util::snapToZero no fim do bloco (vazio no arm64)
        estado_[c] = lv1;
    }
    return static_cast<int>(bloco.n_amostras);
}

void FiltroDePrimeiraOrdem::resetar() {
    std::fill(estado_.begin(), estado_.end(), 0.0f);
}

// ---------- Ganho ----------

int Ganho::processar(BlocoDeAudio bloco) {
    // juce::dsp::Gain::process: produto amostra a amostra (FloatVectorOperations::multiply em mais de um canal; mesmo arredondamento)
    const float g = ganho_linear_;
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *x = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) x[i] = x[i] * g;
    }
    return static_cast<int>(bloco.n_amostras);
}

// ---------- Distorcao ----------

int Distorcao::processar(BlocoDeAudio bloco) {
    // ProcessorChain<Gain, WaveShaper>: o ganho arredonda em float antes do tanh (tanhf da libm do sistema)
    const float g = ganho_linear_;
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *x = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) x[i] = std::tanh(x[i] * g);
    }
    return static_cast<int>(bloco.n_amostras);
}

// ---------- Delay ----------

Delay::Delay(float atraso_s, float feedback, float mix) {
    definir_atraso_s(atraso_s);
    definir_feedback(feedback);
    definir_mix(mix);
}

// As validações do pedalboard, com as mesmas comparações (NaN passa, como lá).
void Delay::definir_atraso_s(float atraso_s) {
    if (atraso_s < 0.0f || atraso_s > static_cast<float>(ATRASO_MAXIMO_S)) {
        throw ErroDeEntrada("Delay: delay_seconds precisa estar entre 0 e " + std::to_string(ATRASO_MAXIMO_S) + " s.");
    }
    atraso_s_ = atraso_s;
}

void Delay::definir_feedback(float feedback) {
    if (feedback < 0.0f || feedback > 1.0f) throw ErroDeEntrada("Delay: feedback precisa estar entre 0 e 1.");
    feedback_ = feedback;
}

void Delay::definir_mix(float mix) {
    if (mix < 0.0f || mix > 1.0f) throw ErroDeEntrada("Delay: mix precisa estar entre 0 e 1.");
    mix_ = mix;
}

void Delay::preparar(const Especificacao &spec) {
    if (ultima_spec_.precisa_repreparar(spec)) {  // aloca 30 s por canal e zera a linha
        linha_.definir_atraso_maximo(static_cast<int>(ATRASO_MAXIMO_S * spec.taxa));
        linha_.preparar(spec);
        ultima_spec_ = spec;
    }
    linha_.definir_atraso(static_cast<int>(atraso_s_ * spec.taxa));  // float · double, truncado
}

int Delay::processar(BlocoDeAudio bloco) {
    const float seco = 1.0f - mix_;
    const float molhado = mix_;
    if (atraso_s_ == 0.0f) return static_cast<int>(bloco.n_amostras);  // a DelayLine não faz nada: a entrada sai igual

    if (bloco.n_canais > linha_.canais()) {
        throw ErroDeEntrada("Delay: o bloco tem mais canais do que os preparados.");
    }
    linha_.definir_atraso(static_cast<int>(atraso_s_ * ultima_spec_.taxa));
    for (std::size_t c = 0; c < bloco.n_canais; ++c) {
        float *x = bloco.canal(c);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            const float atrasada = linha_.retirar(c);
            // `channelBuffer[i] + (getFeedback() * delayOutput)` e `(channelBuffer[i] * dryVolume) + (wetVolume * delayOutput)`
            linha_.empurrar(c, mul_soma_fundida(feedback_, atrasada, x[i]));
            x[i] = mul_soma_fundida(x[i], seco, molhado * atrasada);
        }
    }
    return static_cast<int>(bloco.n_amostras);
}

}  // namespace remix::efeitos
