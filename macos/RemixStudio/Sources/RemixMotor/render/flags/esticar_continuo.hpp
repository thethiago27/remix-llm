// F-ESTICAR-CONTINUO (tarefa 36.1, Componente 12): uma passada do Rubber Band por região contínua, no lugar do compasso a compasso. O render
// atual estica cada compasso sozinho e os emenda com rampas de 6 ms, e as bordas de cada trecho afundam o envelope (medido: queda mediana de
// -8,3 dB nas emendas com voz de "Hot & Sexy", contra -2,1 dB esticando a seção inteira). Com a flag, os compassos de origem consecutivos de
// uma região (a voz normal e em loop, a bateria original e a harmonia sem repetição) são esticados juntos, numa passada só, então as emendas
// internas da região somem. Buses `vocal`, `bateria`, `harmonia`, `chops` e master; os chops e as regiões com corte (stutter, repetição) seguem
// o compasso a compasso. O render estica duas vezes: a passada sem a flag dá os ganhos de `sintes`, `fx` e `baixo` (Propriedade 28), e a passada
// contínua vai à saída e ao master. O efeito está em render/renderizador.cpp (compassosPorOrigem/regiaoContinua).
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_ESTICAR_CONTINUO = "F-ESTICAR-CONTINUO";

void registrar_esticar_continuo(Catalogo &catalogo);

}  // namespace remix::flags
