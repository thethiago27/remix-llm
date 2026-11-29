// `Renderizador._masterizar`: passa-alta de 28 Hz, compressor, fade da cauda, normalização em LUFS, limiter e clip.
#pragma once

#include <cstdint>

#include "comum/audio.hpp"

namespace remix {

// Instrumentação das métricas v2 (tarefa 30.2): uma cópia do sinal que entra no primeiro limiter, já com o ganho de normalização, e o
// ganho da segunda passada. Só copia: a saída do master é a mesma com ou sem captura (Propriedade 27).
struct CapturaDoMaster {
    Audio preLimiter;
    double compensacaoDb = 0.0;  // 0 quando a segunda passada não acontece
};

Audio masterizar(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr, CapturaDoMaster *captura = nullptr);

}  // namespace remix
