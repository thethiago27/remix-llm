// BrickwallLimiter e Oversampling 4× (porta do pedalboard 0.9.26 e JUCE ddaa091).
// No render sem flags, o detector true peak existe exclusivamente aqui.
#pragma once

#include <cstddef>
#include <memory>
#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

// Porta de juce::dsp::FilterDesign<float>::designFIRLowpassHalfBandEquirippleMethod.
std::vector<float> projetar_fir_meia_banda_equiripple(float largura_transicao_norm, float atenuacao_db);

// Porta de juce::dsp::Oversampling<float>(canais, 2, filterHalfBandFIREquiripple, isMaxQuality=true).
class Oversampling4x {
public:
    explicit Oversampling4x(std::size_t canais, bool qualidade_maxima = true);

    void preparar(std::size_t amostras_maximas);
    void resetar() noexcept;

    // Sobe a taxa 4×: devolve referência interna aos buffers [canal][0..4*n_amostras).
    const std::vector<std::vector<float>> &processar_subida(const std::vector<std::vector<float>> &entrada,
                                                            std::size_t n_amostras) noexcept;

    // Latência total ida-e-volta (mesma fórmula de juce::dsp::Oversampling::getLatencyInSamples).
    float latencia_em_amostras() const noexcept;

private:
    struct Estagio2x {
        std::vector<float> coefs_up;
        std::vector<float> coefs_down;
        std::vector<std::vector<float>> estado_up;
        std::vector<std::vector<float>> saida;

        Estagio2x(std::size_t canais, float tw_up, float db_up, float tw_down, float db_down);
        void preparar(std::size_t amostras_entrada);
        void resetar() noexcept;
        void processar_subida(const std::vector<std::vector<float>> &entrada, std::size_t n_amostras) noexcept;
        float latencia() const noexcept;
    };

    std::size_t canais_ = 0;
    std::vector<Estagio2x> estagios_;
};

// Porta de Pedalboard::BrickwallLimiter (pedalboard 0.9.26).
class BrickwallLimiter : public Efeito {
public:
    explicit BrickwallLimiter(float teto_db = -1.0f, float release_ms = 100.0f,
                              float lookahead_ms = 5.0f, bool true_peak = false);

    void definir_teto_db(float teto_db);
    void definir_release_ms(float release_ms);
    void definir_lookahead_ms(float lookahead_ms);
    void definir_true_peak(bool true_peak) noexcept { true_peak_ = true_peak; }

    float teto_db() const noexcept { return teto_db_; }
    float release_ms() const noexcept { return release_ms_; }
    float lookahead_ms() const noexcept { return lookahead_ms_; }
    bool true_peak() const noexcept { return true_peak_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;
    int latencia_estimada() const noexcept override { return lookahead_ativo_; }

    // O maior pico que o detector viu desde o último resetar (linear; 4× true peak com true_peak). Só registra: a saída não muda. A F-MASTER-DINAMICO
    // (tarefa 34.6) lê dele a redução de ganho que o limiter aplicou no maior pico, que é teto / pico.
    float maior_pico() const noexcept { return maior_pico_; }

private:
    // Parâmetros requisitados
    float teto_db_ = -1.0f;
    float release_ms_ = 100.0f;
    float lookahead_ms_ = 5.0f;
    bool true_peak_ = false;

    // Estado preparado
    int lookahead_ativo_ = 0;
    bool true_peak_preparado_ = false;
    float lookahead_preparado_ms_ = 0.0f;
    int atraso_oversampling_ = 0;
    Especificacao spec_preparada_{};

    // Estado DSP
    float ganho_atual_ = 1.0f;
    int contador_hold_ = 0;
    int amostras_fornecidas_ = 0;
    float maior_pico_ = 0.0f;

    LinhaDeAtraso linha_atraso_{441000};
    std::unique_ptr<Oversampling4x> oversampler_;
    std::vector<std::vector<float>> rascunho_;
    std::vector<float> picos_;
};

}  // namespace remix::efeitos
