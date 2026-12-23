// Áudio planar em float32, como o motor o guarda (dados[canal][amostra]).
#pragma once

#include <cmath>
#include <cstdint>
#include <vector>

#include "comum/alinhado.hpp"

namespace remix {

struct Audio {
    int32_t canais = 0;
    int64_t amostras = 0;
    double taxa = 0;
    std::vector<VetorAlinhado<float>> dados;  // dados[canal][amostra], cada canal alinhado em 64 bytes

    Audio() = default;
    Audio(int32_t canais_, int64_t amostras_, double taxa_)
        : canais(canais_), amostras(amostras_), taxa(taxa_), dados(static_cast<std::size_t>(canais_)) {
        for (auto &canal : dados) canal.assign(static_cast<std::size_t>(amostras_), 0.0f);  // zerado
    }
    float *canal(int32_t c) { return dados[static_cast<std::size_t>(c)].data(); }
    const float *canal(int32_t c) const { return dados[static_cast<std::size_t>(c)].data(); }
    /// Nenhuma amostra é NaN nem infinita.
    bool finito() const {
        for (const auto &canal : dados) {
            for (float v : canal) if (!std::isfinite(v)) return false;
        }
        return true;
    }
};

}  // namespace remix
