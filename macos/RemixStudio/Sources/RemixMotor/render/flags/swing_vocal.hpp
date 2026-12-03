// F-SWING-VOCAL (tarefa 36.7, Componente 12): a voz esticada fica reta, e o swing da grade atrasa só as partes novas (design, sintoma 1). Com
// a flag, a voz recebe o mesmo atraso das semicolcheias ímpares da grade (uma fração calibrável do swing), para os ataques da voz caírem na
// grade nova. Buses `vocal` e master: a voz muda, e nada mais. O desvio fica só no bus vocal depois do ganho (renderizador.cpp), então a flag
// não toca a música que dá os ganhos dos outros buses (Propriedade 28).
#pragma once

#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"
#include "render/grade.hpp"

namespace remix::flags {

inline constexpr std::string_view F_SWING_VOCAL = "F-SWING-VOCAL";

// Desloca o conteúdo da voz para a grade com swing: dentro de cada compasso, a semicolcheia ímpar k vai da posição reta (k/16 de compasso) para
// a posição com swing ((k + swing·fracao)/16), e as pares e as bordas do compasso ficam no lugar. É uma reamostragem linear por trecho, com as
// bordas de cada compasso fixas, então o total de amostras não muda; a cauda depois do último compasso (`totalCompassos`) fica igual. Com
// `fracao` ou o swing da grade em zero, a voz não muda.
void aplicarSwingNaVoz(Audio &voz, const Grade &grade, int totalCompassos, double fracao);

void registrar_swing_vocal(Catalogo &catalogo);

}  // namespace remix::flags
