// F-VOZ-ESTUDIO: cadeia vocal de estúdio inspirada no CAutoVox / ProcessMainVocalChain (Logic Pro).
// Pipeline determinístico em C++20 aplicado exclusivamente ao bus `vocal`:
//   1. Passa-alta limpo (95 Hz) para eliminar rumble/vazamento de sub do stem vocal
//   2. EQ dinâmico de médio-graves (220–400 Hz) para reduzir lama vocal sob excesso de energia
//   3. De-Esser split-band dinâmico (5,5–9,0 kHz) com ataque rápido (2 ms) apenas durante sibilantes
//   4. Presença (+1,5 dB @ 3,2 kHz) e ar (+1,0 dB high-shelf @ 10 kHz) + compensação de nível RMS
// Declara apenas os buses `vocal` e `master` (Propriedade 28).
#pragma once

#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_VOZ_ESTUDIO = "F-VOZ-ESTUDIO";

struct RelatorioVozEstudio {
    double reducaoMediaDeEsserDb = 0.0;
    double reducaoMaximaDeEsserDb = 0.0;
    double reducaoMediaLamaDb = 0.0;
};

Audio processarVozEstudio(const Audio &entrada, int sr, RelatorioVozEstudio *relatorio = nullptr);
void registrar_voz_estudio(Catalogo &catalogo);

}  // namespace remix::flags
