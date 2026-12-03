// F-BAIXO-ROBUSTO (tarefa 36.11, Componente 12): a nota do baixo por compasso com o segundo estimador dos detalhes da análise. A análise tira a
// nota do baixo do croma, que começa em Mi1 (41,2 Hz): um baixo em Dó1 fica abaixo do primeiro bin e o terceiro harmônico (a quinta) vence
// (design, sintoma 2; em S7 de "Guess", a análise diz Sol onde o pYIN do stem de baixo diz Dó em 11 de 16 compassos). Os detalhes trazem, por
// compasso, o pYIN do stem de baixo (`alternativo`) e a confiança na nota da análise (`confianca`, a fração dos quadros do compasso nessa
// classe). Com a flag, num compasso com confiança abaixo de `L-BAIXO-CONFIANCA-MIN`:
//   - se a nota da análise é um harmônico do segundo estimador (a mesma classe, a quinta ou a terça maior acima dele: os harmônicos 1, 2, 3, 4,
//     5 e 6), o baixo toca a do segundo estimador, a fundamental;
//   - senão, ele recua para a tônica ou a quinta do tom em uso: a do segundo estimador ou a da análise, se uma delas for uma das duas, e a tônica
//     no resto.
// Um compasso sem nota na análise ou sem medida de confiança fica como está. A flag muda as notas do baixo (qualquer timbre, porque o 808, o
// baixo sintetizado e o slap leem a mesma nota) no bus `baixo`, no master e no MIDI (a mesma função de notas, `resolverNotaBaixo`). Os ganhos
// dos outros buses saem do baixo sem a flag (renderizador.cpp), então a Propriedade 28 vale. Sem os detalhes, ou sem o baixo deles, a flag é
// desligada com o aviso (Error Scenario 21).
#pragma once

#include <string_view>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_BAIXO_ROBUSTO = "F-BAIXO-ROBUSTO";

void registrar_baixo_robusto(Catalogo &catalogo);

// As notas do baixo por compasso da análise (as `notasBaixo`, -1 sem nota) com a flag, para o tom em uso. ErroDeEntrada quando uma entrada de
// `detalhes.baixo` está mal formada ou fora da análise.
std::vector<int> notasDoBaixoRobustas(const Analise &analise, const Tonalidade &tom, const nlohmann::json &detalhes);

}  // namespace remix::flags
