// F-SMART-TEMPO: aplica a grade refinada de `detalhes.smart_tempo` (fase do tempo "1" + dejitter) sobre a análise do render,
// preservando `nCompassos()`. `alteraAnalise = true`.
#pragma once

#include <string_view>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_SMART_TEMPO = "F-SMART-TEMPO";

// Aplica `detalhes["smart_tempo"]["inicios_compasso_s"]` e `bpm_ajustado` sobre uma cópia da análise.
Analise aplicarSmartTempo(const Analise &analise, const nlohmann::json &detalhes);
void registrar_smart_tempo(Catalogo &catalogo);

}  // namespace remix::flags
