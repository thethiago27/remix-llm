// F-COMP-ESTUDIO: adaptador fino da flag que substitui efeitos::Compressor por efeitos::CompressorEstudio (Opto/VCA-Hermite/FET)
// com roteamento automático por função musical nos buses bateria, chops, vocal e master.
#pragma once

#include <string_view>

#include "efeitos/compressor_estudio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_COMP_ESTUDIO = "F-COMP-ESTUDIO";

// Construtores de parâmetros de estúdio por call-site (preservam os thresholds/ratios/tempos âncora do motor).
efeitos::ParametrosCompressorEstudio parametrosCompVocal(float thresholdDb, float ratio, float attackMs, float releaseMs);
efeitos::ParametrosCompressorEstudio parametrosCompChops(float thresholdDb, float ratio, float attackMs, float releaseMs);
efeitos::ParametrosCompressorEstudio parametrosCompBateriaFunk(float thresholdDb, float ratio, float attackMs, float releaseMs);
efeitos::ParametrosCompressorEstudio parametrosCompMasterBus(float thresholdDb, float ratio, float attackMs, float releaseMs);
efeitos::ParametrosCompressorEstudio parametrosCompMasterBanda(float thresholdDb, float ratio, float attackMs, float releaseMs);

void registrar_comp_estudio(Catalogo &catalogo);

}  // namespace remix::flags
