// F-HARMONIA-VITERBI (tarefa 47.4, design de 09/12/2026, Frente C1, com as decisões do usuário): os acordes de meio compasso dos detalhes da
// análise (`harmonia_viterbi`, tarefa 47.3) nas camadas de sinte com `seguir_original`, com a troca no tempo 3 quando a segunda metade do
// compasso muda de acorde, e no baixo só onde a análise não tem nota (as `notas_baixo`, ou as da F-BAIXO-ROBUSTO, continuam mandando). O tom do
// render não muda: os graus, as melodias e os chops que o planejador escreveu continuam no tom da análise v1 (ou no `tom` do plano). Os sintes e
// o baixo com a flag são a segunda programação das flags harmônicas (renderizador.cpp): os ganhos dos outros buses saem dos de sem a flag, e a
// Propriedade 28 vale. Sem os detalhes, ou sem a harmonia deles, a flag é desligada com o aviso.
#pragma once

#include <string_view>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_HARMONIA_VITERBI = "F-HARMONIA-VITERBI";

void registrar_harmonia_viterbi(Catalogo &catalogo);

// Os acordes de `detalhes.harmonia_viterbi.acordes_meio_compasso`, dois por compasso da análise (a primeira e a segunda metade); sem harmonia,
// tônica -1. ErroDeEntrada quando a lista está mal formada ou não tem dois por compasso.
std::vector<Acorde> acordesDeMeioCompasso(const Analise &analise, const nlohmann::json &detalhes);

}  // namespace remix::flags
