// F-CHOPS-PITCH-NEURAL (Frente 2, design v2): seleciona e afina as sílabas de `BancoDeSilabas` usando contorno neural de F0
// (`detalhes.f0_vocal`, extraído em Swift via CoreML SwiftF0 MIT), evitando erros de oitava do pYIN sem alterar os ganhos dos outros buses.
#pragma once

#include <string_view>

#include "chops/chops.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_CHOPS_PITCH_NEURAL = "F-CHOPS-PITCH-NEURAL";

// Lê e valida `detalhes.f0_vocal`. Lança ErroDeEntrada com caminho `"detalhes.f0_vocal..."` quando mal formado.
F0VocalNeural lerF0VocalNeural(const nlohmann::json &detalhes);

void registrar_chops_pitch_neural(Catalogo &catalogo);

}  // namespace remix::flags
