// ReverbFDN: tanque FDN de 8 caminhos modulados (PolyLFO + matriz Hadamard 8x8 + Early Reflections multi-tap + Damping EQ multibanda
// interno ao feedback + Pre-Delay + Mono Maker no Side do wet), inspirado no CChromaVerb / CReverbTank.
// Primitiva DSP pura e autocontida (zero dependência de render/flags/).
#pragma once

#include <array>
#include <cstddef>
#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

enum class SalaFDN { vocalHall, chamber, room, denseRoom, airy };

struct ParametrosFDN {
    SalaFDN sala = SalaFDN::vocalHall;
    float room_size = 0.5f;        // [0, 1] -> controla RT60 efetivo
    float damping = 0.5f;          // [0, 1] -> amortecimento de agudos dentro do loop de feedback
    float wet_level = 0.25f;       // [0, 1]
    float dry_level = 0.95f;       // [0, 1]
    float dry_scale = 1.0f;        // [0, 4] -> escala do caminho seco (1.0 padrão limpo; 2.0 p/ paridade com Freeverb)
    float wet_scale = 1.0f;        // [0, 4] -> escala do caminho molhado (1.0 padrão limpo; 2.0 p/ paridade com Freeverb)
    float width = 1.0f;            // [0, 1] -> abertura Mid/Side do sinal wet
    float pre_delay_ms = 12.0f;    // [0, 120] ms aplicados apenas ao ramo wet
    float mono_maker_hz = 140.0f;  // 0 = desligado; [40, 300] Hz HPF 2ª ordem no Side do wet
    float mod_depth = 0.35f;       // [0, 1] -> profundidade do PolyLFO (até ±1,2 ms)
    float mod_rate_hz = 0.65f;     // [0.1, 4.0] Hz -> frequência base do PolyLFO
};

class ReverbFDN final : public Efeito {
public:
    static constexpr int NUM_CAMINHOS = 8;
    static constexpr int NUM_TAPS_EARLY = 12;

    ReverbFDN();
    explicit ReverbFDN(const ParametrosFDN &params);

    void definir_parametros(const ParametrosFDN &params);
    const ParametrosFDN &parametros() const noexcept { return params_; }

    // Ganho exato aplicado amostra a amostra ao sinal seco (zero latência, constante desde a amostra 0).
    // Preserva a extração exata da cauda wet usada por F-FX-SEM-SUB e pelo Dolby Atmos (tarefa 48.1).
    float ganho_seco() const noexcept { return params_.dry_level * params_.dry_scale; }

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    struct BiquadDF2T {
        double b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0;
        double z1 = 0.0, z2 = 0.0;

        void configurar_hpf_butter2(double corte_hz, double taxa) noexcept;
        void limpar() noexcept { z1 = z2 = 0.0; }
        double processar(double x) noexcept {
            const double y = b0 * x + z1;
            z1 = b1 * x - a1 * y + z2;
            z2 = b2 * x - a2 * y;
            return y;
        }
    };

    struct LinhaCircular {
        std::vector<float> buf;
        int escrita = 0;

        void redimensionar(int tamanho);
        void limpar() noexcept;
        void empurrar(float x) noexcept {
            const int n = static_cast<int>(buf.size());
            buf[static_cast<std::size_t>(escrita)] = x;
            escrita = (escrita + 1 == n) ? 0 : (escrita + 1);
        }
        float ler_inteiro(int atraso) const noexcept {
            const int n = static_cast<int>(buf.size());
            int idx = escrita - 1 - atraso;
            while (idx < 0) idx += n;
            while (idx >= n) idx -= n;
            return buf[static_cast<std::size_t>(idx)];
        }
        float ler_fracionario(double atraso) const noexcept {
            const int n = static_cast<int>(buf.size());
            const int i0 = static_cast<int>(std::floor(atraso));
            const double frac = atraso - static_cast<double>(i0);
            int p0 = escrita - 1 - i0;
            while (p0 < 0) p0 += n;
            while (p0 >= n) p0 -= n;
            int p1 = p0 - 1;
            if (p1 < 0) p1 += n;
            const float v0 = buf[static_cast<std::size_t>(p0)];
            const float v1 = buf[static_cast<std::size_t>(p1)];
            return v0 + static_cast<float>(frac) * (v1 - v0);
        }
    };

    void configurar_para_taxa(double taxa);
    void atualizar_coeficientes() noexcept;

    ParametrosFDN params_{};
    double taxa_ = 44100.0;
    Especificacao ultima_spec_{};

    // Pre-delay (wet-only)
    std::array<LinhaCircular, 2> pre_delay_{};
    int pre_delay_amostras_ = 0;

    // Early Reflections multi-tap (12 taps estéreo)
    std::array<LinhaCircular, 2> early_buf_{};
    std::array<std::array<int, NUM_TAPS_EARLY>, 2> early_taps_{};
    std::array<std::array<float, NUM_TAPS_EARLY>, 2> early_ganhos_{};
    float early_mix_ = 0.22f;

    // Tanque FDN de 8 caminhos modulados
    std::array<LinhaCircular, NUM_CAMINHOS> tanque_{};
    std::array<double, NUM_CAMINHOS> atrasos_base_{};
    std::array<double, NUM_CAMINHOS> ganho_fb_{};
    std::array<double, NUM_CAMINHOS> lfo_fase_{};
    std::array<double, NUM_CAMINHOS> lfo_inc_{};
    double mod_amp_amostras_ = 0.0;

    // Damping EQ interno ao feedback (2 bandas passivas por caminho: high-shelf + low-shelf)
    std::array<double, NUM_CAMINHOS> estado_hi_{};
    std::array<double, NUM_CAMINHOS> estado_lo_{};
    double coef_hi_ = 0.5;
    double coef_lo_ = 0.03;
    double att_hi_ = 0.4;
    double att_lo_ = 0.1;

    // Pós-processamento wet: Mono Maker no Side + HPF 30 Hz contra DC/sub
    BiquadDF2T mono_maker_side_{};
    std::array<BiquadDF2T, 2> hpf_saida_{};
    float wet_gain_ = 0.0f;
};

}  // namespace remix::efeitos
