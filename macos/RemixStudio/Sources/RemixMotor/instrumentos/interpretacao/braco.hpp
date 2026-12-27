// A mão esquerda no braço do baixo: em que corda e casa cada nota sai. A mesma altura existe em várias cordas, e quem toca escolhe a que menos
// mexe a mão; a escolha muda o timbre e decide quando dá para ligar ou deslizar.
#pragma once

#include <vector>

namespace remix::instrumentos {

struct PosicaoNoBraco {
    int corda = 0;  // 0 é a mais grave
    int casa = 0;   // 0 é a corda solta
};

/// O caminho de menor esforço pela frase inteira. `afinacao` traz as cordas soltas em MIDI, da mais grave à mais aguda; uma altura fora do braço
/// fica na ponta mais próxima.
std::vector<PosicaoNoBraco> escolherPosicoes(const std::vector<int> &alturas, const std::vector<int> &afinacao, int casas = 20);

}  // namespace remix::instrumentos
