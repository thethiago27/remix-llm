// `Renderizador._masterizar`: passa-alta de 28 Hz, compressor, fade da cauda, normalização em LUFS, limiter e clip.
#pragma once

#include <cstdint>

#include "comum/audio.hpp"

namespace remix {

Audio masterizar(Audio mix, std::int64_t fimMusical, double lufsAlvo, bool agressivo, int sr);

}  // namespace remix
