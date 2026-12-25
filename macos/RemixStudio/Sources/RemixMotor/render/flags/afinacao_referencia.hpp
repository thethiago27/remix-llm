// F-AFINACAO-REFERENCIA (tarefa 36.15, Componente 12): os chops afinados pela afinação de referência medida nos detalhes da análise. O alvo de
// cada chop é em A440, e uma música gravada fora dele deixa os chops desafinados contra a voz e a harmonia (design, sintoma 2). Nos detalhes da
// linha de base das 4 músicas, "I'm your girl right" tem 9,2 cents, acima de `L-AFINACAO-REFERENCIA-CENTS`. Com a flag e |afinacao_cents| de pelo
// menos o limiar, o alvo de cada chop sobe `afinacao_cents` / 100 semitons; abaixo dele, a flag não muda nada. Buses `chops` e master; os ganhos
// dos outros buses saem da programação sem a flag (renderizador.cpp), então a Propriedade 28 vale. O MIDI não muda. A medida dos detalhes
// (estimate_tuning com 60 bins por oitava) só vê de -10 a +10 cents: um desvio maior aparece dobrado nessa faixa. Sem os detalhes, ou sem a
// afinação deles, a flag é desligada com o aviso.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_AFINACAO_REFERENCIA = "F-AFINACAO-REFERENCIA";

void registrar_afinacao_referencia(Catalogo &catalogo);

// O quanto a síntese sobe, em semitons: `afinacao_cents` / 100 dos detalhes, ou 0 abaixo de L-AFINACAO-REFERENCIA-CENTS. ErroDeEntrada sem o número.
double desvioDaAfinacao(const nlohmann::json &detalhes);

}  // namespace remix::flags
