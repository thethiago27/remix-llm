// F-INSTRUMENTOS (ABI 17): os músicos de `secoes[].instrumentos`. O Swift compõe e pede o som a `rm_tocar_instrumento`; o render só soma cada
// parte no bus dela. Sem partes, o render é o mesmo com ou sem a flag.
#pragma once

#include <optional>
#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_INSTRUMENTOS = "F-INSTRUMENTOS";

enum class BusDoInstrumento { baixo, sintes, bateria };

/// "baixo", "teclas", "pad" ou "bateria"; vazio em qualquer outro tipo.
std::optional<BusDoInstrumento> busDoInstrumento(std::string_view tipo);

}  // namespace remix::flags
