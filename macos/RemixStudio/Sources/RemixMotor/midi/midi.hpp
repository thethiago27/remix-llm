// Exportação MIDI (remixer/midi.py): Standard MIDI File formato 1, TPQN 480, bateria no canal 10 (GM), com os mesmos eventos, na mesma
// ordem, do `exportar_midi` do Python. Usa as mesmas funções de notas do render (`resolverNotaBaixo` e `resolverNotasCamada`).
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "ponte/dominio.hpp"

namespace remix {

inline constexpr int TPQN = 480;

// Os bytes do arquivo .mid do plano.
std::vector<std::uint8_t> montarMidi(const Plano &plano, const Analise &analise);

// Grava os bytes num temporário ao lado do destino e renomeia, criando as pastas que faltarem. ErroDeArquivo se não conseguir gravar.
void exportarMidi(const Plano &plano, const Analise &analise, const std::string &caminho);

}  // namespace remix
