// F-ESTICAR-NA-GRADE: o esticamento sem deriva. O Rubber Band R3 arredonda o salto de saída de cada quadro e só corrige o erro uma vez por
// process(); com a entrada em blocos do tamanho máximo, como no pedalboard, o erro acumula. A deriva só depende da velocidade e da
// transposição (de 0 a 2,4 ms por segundo, mediana de 1 ms) e aparece também sem transpor. No compasso a compasso ela zera a cada compasso (até
// uns 5 ms); com a F-ESTICAR-CONTINUO, uma região de 18 compassos termina de 35 a 45 ms fora do kick e do baixo programados. Com a flag, as
// regiões contínuas e os loops do Catálogo de Sons vão ao Rubber Band em blocos pequenos (OpcoesTimeStretch::semDeriva) e ficam a menos de
// 1 ms da grade. O compasso a compasso e os chops não mudam. O efeito está em render/renderizador.cpp (regiaoContinuaStem e a preparação dos
// loops). Sem a F-ESTICAR-CONTINUO e sem loops, a flag não muda nada.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_ESTICAR_NA_GRADE = "F-ESTICAR-NA-GRADE";

void registrar_esticar_na_grade(Catalogo &catalogo);

}  // namespace remix::flags
