// CompressorEstudio: compressor multi-circuito com Stereo Link (Max / RMS Sum), joelho OverEasy em spline cúbica de Hermite (C¹),
// circuitos modelados (Opto LA-2A 2-stage release, VCA Hermite dbx/SSL com auto-release, FET 1176) e distorção polinomial opcional.
// Primitiva DSP pura e autocontida (zero dependência de render/flags/).
#pragma once

#include <cstddef>
#include <vector>

#include "efeitos/base.hpp"

namespace remix::efeitos {

enum class CircuitoCompressor { digital, opto, vcaHermite, fet };
enum class ModoLinkEstereo { independente, max, rmsSum };
enum class DistorcaoCompressor { off, soft, hard };

struct ParametrosCompressorEstudio {
    CircuitoCompressor circuito = CircuitoCompressor::vcaHermite;
    float threshold_db = -16.0f;
    float ratio = 3.0f;            // >= 1.0
    float attack_ms = 10.0f;       // >= 0.1
    float release_ms = 100.0f;     // >= 5.0
    float knee_db = -1.0f;         // < 0 -> padrão do circuito (digital: 0, fet: 4, opto: 8, vcaHermite: 10)
    ModoLinkEstereo link = ModoLinkEstereo::max;
    DistorcaoCompressor distorcao = DistorcaoCompressor::off;
    float mix = 1.0f;              // [0, 1] dry/wet paralelo
    bool auto_release = false;     // programa-dependente (ativo em vcaHermite no master)
};

class CompressorEstudio final : public Efeito {
public:
    CompressorEstudio();
    explicit CompressorEstudio(const ParametrosCompressorEstudio &params);

    void definir_parametros(const ParametrosCompressorEstudio &params);
    const ParametrosCompressorEstudio &parametros() const noexcept { return params_; }

    // Avalia a curva estática de redução de ganho em dB (>= 0) para um nível de entrada em dBFS (útil para inspeção/testes).
    float reducao_estatica_db(float nivel_db) const noexcept;

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;

private:
    struct EstadoCanal {
        double env = 0.0;          // detector de amplitude / GR principal
        double gr_rapido = 0.0;    // estágio rápido (Opto / VCA / FET) em dB
        double gr_lento = 0.0;     // estágio lento de memória (Opto T4B / Auto-Release) em dB
        double dc_x_ant = 0.0;     // DC blocker 5 Hz (estágio de distorção assimétrica)
        double dc_y_ant = 0.0;
    };

    void atualizar_constantes() noexcept;
    double calcular_ganho_amostra(std::size_t idx, double nivel_lin) noexcept;
    float aplicar_distorcao(std::size_t canal, float x) noexcept;

    ParametrosCompressorEstudio params_{};
    double taxa_ = 44100.0;
    Especificacao ultima_spec_{};

    float knee_efetivo_db_ = 10.0f;
    double coef_ataque_ = 0.0;
    double coef_release_ = 0.0;
    double coef_opto_carga_lenta_ = 0.0;
    double coef_opto_rel_rapido_ = 0.0;
    double coef_auto_rel_media_ = 0.0;
    double coef_dc_ = 0.999;

    std::vector<EstadoCanal> estados_;
};

}  // namespace remix::efeitos
