// LadderFilter (porta de juce::dsp::LadderFilter do JUCE ddaa091) e varreduras `_varrer_filtro_com_cauda` de render.py.
#pragma once

#include <array>
#include <cstdint>
#include <vector>

#include "comum/audio.hpp"
#include "efeitos/base.hpp"

namespace remix::efeitos {

enum class ModoLadder {
    LPF12,
    HPF12,
    BPF12,
    LPF24,
    HPF24,
    BPF24,
};

// Porta de Pedalboard::LadderFilter (juce::dsp::LadderFilter<float>):
// tabela de 128 pontos de tanh em [-5, 5], suavização linear de 50 ms para corte transformado e ressonância.
class LadderFilter : public Efeito {
public:
    explicit LadderFilter(ModoLadder modo = ModoLadder::LPF12, float corte_hz = 200.0f,
                          float ressonancia = 0.0f, float drive = 1.0f);

    void definir_modo(ModoLadder modo) noexcept;
    void definir_corte_hz(float corte_hz) noexcept;
    void definir_ressonancia(float ressonancia);
    void definir_drive(float drive);

    ModoLadder modo() const noexcept { return modo_; }
    float corte_hz() const noexcept { return corte_hz_; }
    float ressonancia() const noexcept { return ressonancia_; }
    float drive() const noexcept { return drive_; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    static constexpr std::size_t NUM_ESTADOS = 5;
    static constexpr std::size_t NUM_PONTOS_LUT = 128;

    void definir_taxa(float nova_taxa) noexcept;
    void atualizar_corte() noexcept;
    void atualizar_ressonancia() noexcept;
    float saturar(float x) const noexcept;
    float processar_amostra(float entrada, std::size_t canal) noexcept;

    float drive_ = 1.0f;
    float drive2_ = 1.0f;
    float ganho_ = 1.0f;
    float ganho2_ = 1.0f;
    float comp_ = 0.5f;

    std::vector<std::array<float, NUM_ESTADOS>> estados_;
    std::array<float, NUM_ESTADOS> a_{};

    ValorSuavizadoLinear suav_corte_;
    ValorSuavizadoLinear suav_ressonancia_;
    float valor_corte_ = 0.0f;
    float valor_ressonancia_ = 0.1f;

    std::array<float, NUM_PONTOS_LUT + 1> lut_tanh_{};
    float lut_escala_ = 0.0f;
    float lut_deslocamento_ = 0.0f;

    float corte_hz_ = 200.0f;
    float ressonancia_ = 0.0f;
    float escala_corte_ = 0.0f;
    ModoLadder modo_ = ModoLadder::LPF24;

    Especificacao ultima_spec_{};
};

// Porta de `remixer.render._varrer_filtro_com_cauda`.
Audio varrer_filtro_com_cauda(const Audio &audio, LadderFilter &filtro,
                              float inicio_hz, float fim_hz,
                              std::int64_t duracao_varredura,
                              std::int64_t bloco = 128,
                              std::int64_t crossfade_fim = 0);

// Porta de `remixer.render._varrer_filtro`.
Audio varrer_filtro(const Audio &audio, LadderFilter &filtro,
                    float inicio_hz, float fim_hz,
                    std::int64_t bloco = 128);

}  // namespace remix::efeitos
