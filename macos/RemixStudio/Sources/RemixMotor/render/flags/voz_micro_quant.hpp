// F-VOZ-MICRO-QUANT (Frente 2, design v2): micro-quantização rítmica dos ataques vocais sobre a grade reta via WSOLA em C++20.
// Preserva 100% da afinação e formantes (< 0,15 semitom) e respeita síncopes intencionais fora da janela de captura.
// Opera exclusivamente sobre o bus `vocal` seco após o ganho/presença e antes de `F-SWING-VOCAL` e `F-VOZ-ESTUDIO`.
#pragma once

#include <cstdint>
#include <string_view>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "render/grade.hpp"

namespace remix::flags {

inline constexpr std::string_view F_VOZ_MICRO_QUANT = "F-VOZ-MICRO-QUANT";

struct RelatorioVozMicroQuant {
    int ataquesDetectados = 0;
    int ataquesAjustados = 0;
    double deslocamentoMedioMs = 0.0;
    double deslocamentoMaximoMs = 0.0;
};

// Ajusta ataques vocais confiáveis rumo à semicolcheia mais próxima dentro da janela [6 ms, capturaMs], com deslocamento
// limitado a ±maxDeslocamentoMs e fração `forca` (via WSOLA estéreo sincronizado, preservando duração e afinação).
void microQuantizarVoz(Audio &voz, const Plano &plano, const Grade &grade, double maxDeslocamentoMs,
                       double capturaMs, double forca, RelatorioVozMicroQuant *relatorio = nullptr);

void registrar_voz_micro_quant(Catalogo &catalogo);

}  // namespace remix::flags
