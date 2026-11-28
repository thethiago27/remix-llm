// Compressor: porta de Pedalboard::Compressor / juce::dsp::Compressor + BallisticsFilter (JUCE ddaa091).
#pragma once

#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

// Porta de juce::dsp::BallisticsFilter<float> (modo peak, usado pelo Compressor).
class FiltroDeBalistica {
public:
    FiltroDeBalistica() noexcept;

    void definir_ataque_ms(float ataque_ms) noexcept;
    void definir_release_ms(float release_ms) noexcept;

    void preparar(const Especificacao &spec);
    void resetar(float valor_inicial = 0.0f) noexcept;
    float processar_amostra(std::size_t canal, float entrada) noexcept;
    void zerar_denormais() noexcept;

private:
    float calcular_cte(float tempo_ms) const noexcept;

    double taxa_ = 44100.0;
    double fator_exp_ = 0.0;
    float ataque_ms_ = 1.0f;
    float release_ms_ = 100.0f;
    float cte_ataque_ = 0.0f;
    float cte_release_ = 0.0f;
    std::vector<float> y_ant_;
};

// Porta de Pedalboard::Compressor (juce::dsp::Compressor<float>).
class Compressor : public Efeito {
public:
    explicit Compressor(float threshold_db = 0.0f, float ratio = 1.0f,
                        float attack_ms = 1.0f, float release_ms = 100.0f);

    void definir_threshold_db(float threshold_db) noexcept;
    void definir_ratio(float ratio);
    void definir_attack_ms(float attack_ms) noexcept;
    void definir_release_ms(float release_ms) noexcept;

    float threshold_db() const noexcept { return threshold_db_; }
    float ratio() const noexcept { return ratio_; }
    float attack_ms() const noexcept { return attack_ms_; }
    float release_ms() const noexcept { return release_ms_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    void atualizar() noexcept;

    float threshold_db_ = 0.0f;
    float ratio_ = 1.0f;
    float attack_ms_ = 1.0f;
    float release_ms_ = 100.0f;

    float threshold_linear_ = 1.0f;
    float threshold_inverso_ = 1.0f;
    float ratio_inverso_ = 1.0f;

    FiltroDeBalistica envelope_;
    Especificacao ultima_spec_{};
};

}  // namespace remix::efeitos
