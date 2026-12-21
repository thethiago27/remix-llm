// curvas.hpp: reamostragem linear de curvas de automação (EQ, filtro, andamento) para o tamanho do áudio.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

namespace remix::automix {

// Estica ou encolhe `src` para `n` pontos por interpolação linear. Curva vazia dá `fallback`; um ponto só vira constante;
// do mesmo tamanho, os valores passam como estão.
template <typename T>
std::vector<double> reamostrar_curva(const std::vector<T> &src, std::size_t n, double fallback) {
    std::vector<double> out(n, fallback);
    if (n == 0 || src.empty()) return out;
    if (src.size() == 1) {
        std::fill(out.begin(), out.end(), static_cast<double>(src[0]));
        return out;
    }
    if (src.size() == n) {
        for (std::size_t i = 0; i < n; ++i) out[i] = static_cast<double>(src[i]);
        return out;
    }
    const double scale = static_cast<double>(src.size() - 1) / static_cast<double>(std::max<std::size_t>(1, n - 1));
    for (std::size_t i = 0; i < n; ++i) {
        const double pos = static_cast<double>(i) * scale;
        const auto i0 = static_cast<std::size_t>(std::floor(pos));
        const auto i1 = std::min(i0 + 1, src.size() - 1);
        const double frac = pos - static_cast<double>(i0);
        out[i] = static_cast<double>(src[i0]) * (1.0 - frac) + static_cast<double>(src[i1]) * frac;
    }
    return out;
}

}  // namespace remix::automix
