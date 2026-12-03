// F-ESTICAR-OPCOES (tarefa 36.3, Componente 12): o motor e as opções do Rubber Band por stem, para o A/B escolher. A triagem mediu que o
// transiente e o detector por stem não mudam nada no motor R3 (finer) e mudam no R2 (faster); com a flag, o esticamento da voz, da bateria e da
// harmonia passa para o R2, onde as opções valem. Buses `vocal`, `bateria`, `harmonia`, `chops` e master (os chops seguem no R3 por ora; veja o
// relatório). O render estica duas vezes: a passada sem a flag (R3) dá os ganhos dos buses que a flag não declara (`sintes`, `fx`, `baixo`), e a
// passada com a flag (R2) vai à saída e ao master, então a Propriedade 28 vale.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_ESTICAR_OPCOES = "F-ESTICAR-OPCOES";

void registrar_esticar_opcoes(Catalogo &catalogo);

}  // namespace remix::flags
