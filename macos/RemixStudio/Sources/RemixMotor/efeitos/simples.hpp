// Efeitos simples do pedalboard 0.9.26: HighpassFilter, LowpassFilter (IIR de 1ª ordem), Gain, Distortion e Delay.
#pragma once

#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

// Porta de Pedalboard::HighpassFilter (juce::dsp::IIR::Coefficients::makeFirstOrderHighPass).
class FiltroPassaAlta : public Efeito {
public:
    explicit FiltroPassaAlta(float corte_hz = 50.0f) noexcept : corte_hz_(corte_hz) {}

    void definir_corte_hz(float corte_hz) noexcept { corte_hz_ = corte_hz; }
    float corte_hz() const noexcept { return corte_hz_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    float corte_hz_ = 50.0f;
    float b0_ = 1.0f, b1_ = 0.0f, a1_ = 0.0f;
    std::vector<float> estado_;
    Especificacao ultima_spec_{};
};

// Porta de Pedalboard::LowpassFilter (juce::dsp::IIR::Coefficients::makeFirstOrderLowPass).
class FiltroPassaBaixa : public Efeito {
public:
    explicit FiltroPassaBaixa(float corte_hz = 50.0f) noexcept : corte_hz_(corte_hz) {}

    void definir_corte_hz(float corte_hz) noexcept { corte_hz_ = corte_hz; }
    float corte_hz() const noexcept { return corte_hz_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    float corte_hz_ = 50.0f;
    float b0_ = 1.0f, b1_ = 0.0f, a1_ = 0.0f;
    std::vector<float> estado_;
    Especificacao ultima_spec_{};
};

// Porta de Pedalboard::Gain (juce::dsp::Gain<float>, sem rampa por padrão).
class Ganho : public Efeito {
public:
    explicit Ganho(float ganho_db = 1.0f) noexcept : ganho_db_(ganho_db), ganho_linear_(db_para_ganho(ganho_db)) {}

    void definir_ganho_db(float ganho_db) noexcept {
        ganho_db_ = ganho_db;
        ganho_linear_ = db_para_ganho(ganho_db);
    }
    float ganho_db() const noexcept { return ganho_db_; }

    void preparar(const Especificacao &spec) override { ultima_spec_ = spec; }
    int processar(BlocoDeAudio bloco) override;
    void resetar() override {}

private:
    float ganho_db_ = 1.0f;
    float ganho_linear_ = 1.0f;
    Especificacao ultima_spec_{};
};

// Porta de Pedalboard::Distortion (juce::dsp::Gain(drive_db) + juce::dsp::WaveShaper(std::tanh)).
class Distorcao : public Efeito {
public:
    explicit Distorcao(float drive_db = 25.0f) noexcept : drive_db_(drive_db), ganho_linear_(db_para_ganho(drive_db)) {}

    void definir_drive_db(float drive_db) noexcept {
        drive_db_ = drive_db;
        ganho_linear_ = db_para_ganho(drive_db);
    }
    float drive_db() const noexcept { return drive_db_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override {}

private:
    float drive_db_ = 25.0f;
    float ganho_linear_ = 1.0f;
    Especificacao ultima_spec_{};
};

// Porta de Pedalboard::Delay (juce::dsp::DelayLine sem interpolação, feedback e mix lineares).
class Delay : public Efeito {
public:
    static constexpr int ATRASO_MAXIMO_S = 30;

    explicit Delay(float atraso_s = 0.5f, float feedback = 0.0f, float mix = 0.5f);

    void definir_atraso_s(float atraso_s);
    void definir_feedback(float feedback);
    void definir_mix(float mix);

    float atraso_s() const noexcept { return atraso_s_; }
    float feedback() const noexcept { return feedback_; }
    float mix() const noexcept { return mix_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    float atraso_s_ = 0.5f;
    float feedback_ = 0.0f;
    float mix_ = 0.5f;
    LinhaDeAtraso linha_;
    Especificacao ultima_spec_{};
};

}  // namespace remix::efeitos
