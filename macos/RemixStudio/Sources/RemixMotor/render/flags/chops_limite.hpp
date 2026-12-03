// F-CHOPS-LIMITE (tarefa 36.5, Componente 12): o teto da transposição de cada chop e a preferência pelas sílabas mais próximas. Os chops
// afinados até ±12 semitons a partir de uma nota medida com erro soam artificiais (design, sintomas 4 e 2); com a flag, a transposição para em
// `L-CHOPS-LIMITE-SEMITONS` e cada chop escolhe entre todas as sílabas da seção a mais próxima do alvo, para afinar o mínimo. Buses `chops` e
// master: só o bus chops muda. Como os chops entram na música que dá os ganhos do fx e da voz, o render guarda a versão sem a flag para esses
// ganhos e a versão com a flag para a saída e o master (renderizador.cpp), e a Propriedade 28 vale.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_CHOPS_LIMITE = "F-CHOPS-LIMITE";

void registrar_chops_limite(Catalogo &catalogo);

}  // namespace remix::flags
