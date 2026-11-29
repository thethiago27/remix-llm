// Efeitos simples do pedalboard 0.9.26: HighpassFilter e LowpassFilter (IIR de 1ª ordem do JUCE), Gain, Distortion e Delay.
#pragma once

#include <array>
#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

// juce::dsp::IIR::Filter<float> de 1ª ordem, um por canal (ProcessorDuplicator), com os coeficientes de
// IIR::Coefficients::makeFirstOrderHighPass/LowPass. É o HighpassFilter e o LowpassFilter do pedalboard.
class FiltroDePrimeiraOrdem : public Efeito {
public:
    enum class Tipo { passa_alta, passa_baixa };

    FiltroDePrimeiraOrdem(Tipo tipo, float corte_hz) noexcept : tipo_(tipo), corte_hz_(corte_hz) {}

    void definir_corte_hz(float corte_hz) noexcept { corte_hz_ = corte_hz; }
    float corte_hz() const noexcept { return corte_hz_; }
    // b0, b1 e a1 já normalizados por a0, na ordem de Coefficients::getRawCoefficients (valem depois de `preparar`).
    std::array<float, 3> coeficientes() const noexcept { return {b0_, b1_, a1_}; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    Tipo tipo_;
    float corte_hz_;
    float b0_ = 1.0f, b1_ = 0.0f, a1_ = 0.0f;
    std::vector<float> estado_;  // lv1 de cada canal
    Especificacao ultima_spec_{};
};

// Pedalboard::HighpassFilter (padrão de 50 Hz, como o cutoff_frequency_hz do Python).
class FiltroPassaAlta final : public FiltroDePrimeiraOrdem {
public:
    explicit FiltroPassaAlta(float corte_hz = 50.0f) noexcept : FiltroDePrimeiraOrdem(Tipo::passa_alta, corte_hz) {}
};

// Pedalboard::LowpassFilter (padrão de 50 Hz).
class FiltroPassaBaixa final : public FiltroDePrimeiraOrdem {
public:
    explicit FiltroPassaBaixa(float corte_hz = 50.0f) noexcept : FiltroDePrimeiraOrdem(Tipo::passa_baixa, corte_hz) {}
};

// Pedalboard::Gain: juce::dsp::Gain<float> sem rampa (rampDurationSeconds = 0), então o ganho vale desde a primeira amostra.
class Ganho final : public Efeito {
public:
    explicit Ganho(float ganho_db = 1.0f) noexcept : ganho_db_(ganho_db), ganho_linear_(db_para_ganho(ganho_db)) {}

    void definir_ganho_db(float ganho_db) noexcept {
        ganho_db_ = ganho_db;
        ganho_linear_ = db_para_ganho(ganho_db);
    }
    float ganho_db() const noexcept { return ganho_db_; }

    void preparar(const Especificacao &) override {}
    int processar(BlocoDeAudio bloco) override;
    void resetar() override {}

private:
    float ganho_db_;
    float ganho_linear_;
};

// Pedalboard::Distortion: juce::dsp::Gain(drive_db) seguido de juce::dsp::WaveShaper com std::tanh, isto é, tanh(x · ganho).
class Distorcao final : public Efeito {
public:
    explicit Distorcao(float drive_db = 25.0f) noexcept : drive_db_(drive_db), ganho_linear_(db_para_ganho(drive_db)) {}

    void definir_drive_db(float drive_db) noexcept { drive_db_ = drive_db; }
    float drive_db() const noexcept { return drive_db_; }

    // Como no pedalboard, um drive novo só vale a partir do próximo prepare.
    void preparar(const Especificacao &) override { ganho_linear_ = db_para_ganho(drive_db_); }
    int processar(BlocoDeAudio bloco) override;
    void resetar() override {}

private:
    float drive_db_;
    float ganho_linear_;
};

// Pedalboard::Delay: juce::dsp::DelayLine sem interpolação de até 30 s, atraso truncado para amostras, realimentação e mistura
// lineares. Com delay_seconds = 0 a entrada sai intacta.
class Delay final : public Efeito {
public:
    static constexpr int ATRASO_MAXIMO_S = 30;  // MAXIMUM_DELAY_TIME_SECONDS

    // Os padrões do Python: delay_seconds = 0,5, feedback = 0 e mix = 0,5. Fora das faixas, ErroDeEntrada (o range_error do pedalboard).
    explicit Delay(float atraso_s = 0.5f, float feedback = 0.0f, float mix = 0.5f);

    void definir_atraso_s(float atraso_s);
    void definir_feedback(float feedback);
    void definir_mix(float mix);

    float atraso_s() const noexcept { return atraso_s_; }
    float feedback() const noexcept { return feedback_; }
    float mix() const noexcept { return mix_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override { linha_.resetar(); }

private:
    float atraso_s_ = 0.5f;
    float feedback_ = 0.0f;
    float mix_ = 0.5f;
    LinhaDeAtraso linha_;
    Especificacao ultima_spec_{};
};

}  // namespace remix::efeitos
