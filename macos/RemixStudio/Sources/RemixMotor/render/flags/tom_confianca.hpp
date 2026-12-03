// F-TOM-CONFIANCA (tarefa 36.13, Componente 12): os graus usam as classes presentes na voz e na harmonia quando a margem do tom é baixa. A
// análise escolhe o tom pela maior correlação de Krumhansl-Kessler, e um empate deixa os graus sem evidência (design, sintoma 2; "Guess" empata Dó
// maior e Dó menor, 0,607 contra 0,601, com Dó# forte, e o plano pôs Dó menor). Os detalhes trazem os 3 melhores candidatos, a margem entre os
// dois primeiros e as 3 classes mais fortes da harmonia e da voz. Com a flag e a margem abaixo de `L-TOM-MARGEM`, a escala dos graus do tom em
// uso (o do plano, ou o da análise) muda grau a grau: um grau cuja classe não está entre as presentes (as fortes da harmonia e da voz) passa para
// a classe do mesmo grau no candidato rival (o melhor candidato que não é o tom em uso, com os intervalos dele a partir da tônica em uso, em
// ordem), quando ela fica a um semitom, está entre as presentes e ainda não é de outro grau. A tônica nunca muda, e a escala continua em ordem.
// Em "Guess", Dó menor vira Dó menor harmônica (o Si bemol vira o Si de Dó maior, forte na harmonia).
// A escala vale para os graus do baixo, das camadas de sinte (acordes, arpejos e melodias) e dos chops, no render e no MIDI (as mesmas funções
// de notas); com a margem acima do limiar, ela é a de sempre e a flag não muda nada. Buses `chops`, `sintes`, `baixo`, MIDI e master; os
// ganhos dos outros buses saem da programação sem a flag (renderizador.cpp), então a Propriedade 28 vale. Sem os detalhes, ou sem o tom deles, a
// flag é desligada com o aviso (Error Scenario 21).
#pragma once

#include <string_view>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "render/programacao.hpp"

namespace remix::flags {

inline constexpr std::string_view F_TOM_CONFIANCA = "F-TOM-CONFIANCA";

void registrar_tom_confianca(Catalogo &catalogo);

// A escala dos graus do tom em uso com a flag. ErroDeEntrada quando `detalhes.tom` está mal formado.
Escala escalaComConfianca(const Tonalidade &tom, const nlohmann::json &detalhes);

}  // namespace remix::flags
