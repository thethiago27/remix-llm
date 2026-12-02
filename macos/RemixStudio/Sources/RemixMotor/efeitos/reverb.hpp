// Reverb: porta de Pedalboard::Reverb / juce::Reverb (Freeverb com 8 combs e 4 allpasses, JUCE ddaa091).
#pragma once

#include <array>
#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

class Reverb : public Efeito {
public:
    struct Parametros {
        float room_size = 0.5f;
        float damping = 0.5f;
        float wet_level = 0.33f;
        float dry_level = 0.4f;
        float width = 1.0f;
        float freeze_mode = 0.0f;
    };

    Reverb();
    explicit Reverb(const Parametros &params);
    Reverb(float room_size, float damping, float wet_level, float dry_level,
           float width = 1.0f, float freeze_mode = 0.0f);

    void definir_parametros(const Parametros &params);
    const Parametros &parametros() const noexcept { return params_; }
    // O ganho do seco na saída (dry_level vezes o dryScaleFactor 2 do juce::Reverb). Só lê: a F-FX-SEM-SUB (tarefa 34.10) separa o molhado.
    float ganho_seco() const noexcept { return dry_gain_.alvo(); }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    class FiltroComb {
    public:
        void redimensionar(int tamanho);
        void limpar() noexcept;
        float processar(float entrada, float damp, float feedback) noexcept;

    private:
        std::vector<float> buffer_;
        int indice_ = 0;
        float ultimo_ = 0.0f;
    };

    class FiltroAllPass {
    public:
        void redimensionar(int tamanho);
        void limpar() noexcept;
        float processar(float entrada) noexcept;

    private:
        std::vector<float> buffer_;
        int indice_ = 0;
    };

    static bool congelado(float freeze_mode) noexcept { return freeze_mode >= 0.5f; }
    void definir_taxa(double taxa);
    void atualizar_amortecimento() noexcept;

    static constexpr int NUM_COMBS = 8;
    static constexpr int NUM_ALLPASS = 4;
    static constexpr int NUM_CANAIS = 2;

    Parametros params_;
    float ganho_ = 0.015f;
    std::array<std::array<FiltroComb, NUM_COMBS>, NUM_CANAIS> combs_;
    std::array<std::array<FiltroAllPass, NUM_ALLPASS>, NUM_CANAIS> allpasses_;

    ValorSuavizadoLinear damping_;
    ValorSuavizadoLinear feedback_;
    ValorSuavizadoLinear dry_gain_;
    ValorSuavizadoLinear wet_gain1_;
    ValorSuavizadoLinear wet_gain2_;

    Especificacao ultima_spec_{};
};

}  // namespace remix::efeitos
