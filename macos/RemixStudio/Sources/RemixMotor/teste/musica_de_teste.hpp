// Porta de web._gerar_musica_demo: a faixa sintética de demonstração (118 BPM, Lá menor, anacruse de 2 tempos, Am-F-C-G, um único som de
// cada instrumento, default_rng(3)), com mix e os 4 stems. O mix e os stems saem já quantizados em PCM_16, porque o Python grava WAV de 16
// bits e depois lê de volta: é o que o resto do pipeline enxerga.
#pragma once

#include <array>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/progresso.hpp"

namespace remix::teste {

struct MusicaDeTeste {
    Audio mix;
    std::array<Audio, 4> stems;  // drums, bass, other, vocals
};

MusicaDeTeste gerar_musica_de_teste(const Cancelamento *cancelamento = nullptr, Progresso *progresso = nullptr);

}  // namespace remix::teste
