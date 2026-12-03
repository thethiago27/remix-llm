// F-AFINACAO-REFERENCIA (tarefa 36.15, Componente 12): a síntese afinada pela afinação de referência medida nos detalhes da análise. A síntese
// do motor é sempre em A440, e uma música gravada fora dele deixa o baixo, os sintes e os chops desafinados contra a voz e a harmonia (design,
// sintoma 2). A triagem mediu menos de 5 cents em "Guess" e "Hot & Sexy" e descartou a flag para elas; nos detalhes da linha de base das 4
// músicas, "I'm your girl right" tem 9,2 cents (a voz; a harmonia 4,0 e o baixo 6,0), acima de `L-AFINACAO-REFERENCIA-CENTS`, então a 36.15
// a implementa. Com a flag e |afinacao_cents| de pelo menos o limiar, as notas do baixo (808, sintetizado e slap), das camadas de sinte e o alvo
// de cada chop sobem `afinacao_cents` / 100 semitons; abaixo do limiar, a síntese fica em A440 e a flag não muda nada. Buses `baixo`, `sintes`,
// `chops` e master; os ganhos dos outros buses saem da programação sem a flag (renderizador.cpp), como nas flags harmônicas, então a
// Propriedade 28 vale. O MIDI não muda (ele não guarda afinação fora das notas). A medida dos detalhes (estimate_tuning com 60 bins por oitava)
// só vê de -10 a +10 cents: um desvio maior aparece dobrado nessa faixa. Sem os detalhes, ou sem a afinação deles, a flag é desligada com o aviso.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_AFINACAO_REFERENCIA = "F-AFINACAO-REFERENCIA";

void registrar_afinacao_referencia(Catalogo &catalogo);

// O quanto a síntese sobe, em semitons: `afinacao_cents` / 100 dos detalhes, ou 0 abaixo de L-AFINACAO-REFERENCIA-CENTS. ErroDeEntrada sem o número.
double desvioDaAfinacao(const nlohmann::json &detalhes);

}  // namespace remix::flags
