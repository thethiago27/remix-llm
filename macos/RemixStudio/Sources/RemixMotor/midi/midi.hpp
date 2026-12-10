// Exportação MIDI (remixer/midi.py): Standard MIDI File formato 1, TPQN 480, bateria no canal 10 (GM), com os mesmos eventos, na mesma
// ordem, do `exportar_midi` do Python. Usa as mesmas funções de notas do render (`resolverNotaBaixo` e `resolverNotasCamada`).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/groove_simbolico.hpp"
#include "render/programacao.hpp"

namespace remix {

inline constexpr int TPQN = 480;

// Os bytes do arquivo .mid do plano. Com as flags harmônicas (tarefas 36.11 e 36.13, ABI 6), `analise` já traz as notas do baixo da
// F-BAIXO-ROBUSTO e `escala` é a da F-TOM-CONFIANCA, as mesmas do render; nula, a escala do modo do tom, como sempre. `groove` é o da
// F-GROOVE-SIMBOLICO (tarefa 47.1): a bateria e o baixo saem das mesmas funções do render; nulo, os de sempre. `meioCompasso` são os acordes de
// meio compasso da F-HARMONIA-VITERBI (tarefa 47.4), dois por compasso da análise; nulo, os acordes do compasso.
std::vector<std::uint8_t> montarMidi(const Plano &plano, const Analise &analise, const Escala *escala = nullptr,
                                     const flags::GrooveDoPlano *groove = nullptr, const std::vector<Acorde> *meioCompasso = nullptr);

// Grava os bytes num temporário ao lado do destino e renomeia, criando as pastas que faltarem. ErroDeArquivo se não conseguir gravar.
void exportarMidi(const Plano &plano, const Analise &analise, const std::string &caminho, const Escala *escala = nullptr,
                  const flags::GrooveDoPlano *groove = nullptr, const std::vector<Acorde> *meioCompasso = nullptr);

}  // namespace remix
