// F-GRAVE-SAT-MULTIBANDA (tarefa 34.4, Componente 12): no funk, a saturação da pegada (a bateria e o 808) só acima de um crossover, em
// paralelo, com o sub limpo. Buses `bateria`, `baixo` e master: os outros buses seguem os ganhos do render sem a flag (renderizador.cpp). Fora
// do funk o render não satura a bateria nem o 808 no bus, e a flag não muda nada.
#pragma once

#include <string_view>
#include <utility>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_GRAVE_SAT_MULTIBANDA = "F-GRAVE-SAT-MULTIBANDA";

// A saturação da flag no lugar do `Distorcao(driveDb)` da pegada. O sinal se divide no crossover (Butterworth de 2ª ordem ida e volta: as duas
// bandas somam o sinal de volta, sem fase); abaixo dele, o sinal com o ganho do drive e sem saturar; acima, metade seco e metade saturado, e o
// que a saturação gera abaixo do crossover sai de novo. Em sinal baixo, o resultado é o do `Distorcao`, que nesse caso é só o ganho do drive.
Audio saturarSoAcimaDoCrossover(const Audio &entrada, float driveDb, double crossoverHz, int sr);

// A `pegadaDeFunk` com a saturação da flag, no crossover de `L-GRAVE-SAT-CROSSOVER-HZ`. Cada bus sai com a mesma energia do bus da pegada sem a
// flag (`bateriaSemFlag` e `baixo808SemFlag`), para a flag mudar a saturação e não o volume do grave.
std::pair<Audio, Audio> pegadaMultibanda(const Audio &bateria, const Audio &baixo808, const Audio &bateriaSemFlag, const Audio &baixo808SemFlag,
                                         int sr, bool compEstudio = false);

void registrar_grave_sat(Catalogo &catalogo);

}  // namespace remix::flags
