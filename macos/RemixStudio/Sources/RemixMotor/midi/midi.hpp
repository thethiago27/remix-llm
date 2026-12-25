// Exportação MIDI: Standard MIDI File formato 1, TPQN 480, com a estrutura do remix (seções, andamento e compasso) e a melodia dos vocal chops,
// com os eventos numa ordem fixa. Os loops do catálogo são áudio e não entram.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/programacao.hpp"

namespace remix {

inline constexpr int TPQN = 480;

// Os bytes do arquivo .mid do plano. `escala` é a da F-TOM-CONFIANCA (tarefa 36.13, ABI 6), a mesma do render; nula, a escala do modo do tom.
std::vector<std::uint8_t> montarMidi(const Plano &plano, const Analise &analise, const Escala *escala = nullptr);

// Grava os bytes num temporário ao lado do destino e renomeia, criando as pastas que faltarem. ErroDeArquivo se não conseguir gravar.
void exportarMidi(const Plano &plano, const Analise &analise, const std::string &caminho, const Escala *escala = nullptr);

}  // namespace remix
