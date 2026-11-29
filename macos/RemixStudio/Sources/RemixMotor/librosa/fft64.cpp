#include "librosa/fft64.hpp"

#include <cmath>
#include <numbers>
#include <stdexcept>
#include <utility>

namespace remix::librosa {

std::size_t proxima_potencia_de_2(std::size_t n) {
    std::size_t p = 1;
    while (p < n) p <<= 1;
    return p;
}

void fft64(std::vector<Complexo64> &a, bool inversa) {
    const std::size_t n = a.size();
    if (n == 0 || (n & (n - 1)) != 0) throw std::invalid_argument("fft64: n precisa ser potência de 2.");
    for (std::size_t i = 1, j = 0; i < n; ++i) {
        std::size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) std::swap(a[i], a[j]);
    }
    for (std::size_t len = 2; len <= n; len <<= 1) {
        const double ang = 2.0 * std::numbers::pi / static_cast<double>(len) * (inversa ? 1.0 : -1.0);
        const std::size_t meio = len / 2;
        std::vector<Complexo64> w(meio);
        for (std::size_t k = 0; k < meio; ++k) w[k] = {std::cos(ang * static_cast<double>(k)), std::sin(ang * static_cast<double>(k))};
        for (std::size_t i = 0; i < n; i += len) {
            for (std::size_t k = 0; k < meio; ++k) {
                const Complexo64 u = a[i + k];
                const Complexo64 v = a[i + k + meio] * w[k];
                a[i + k] = u + v;
                a[i + k + meio] = u - v;
            }
        }
    }
    if (inversa) {
        const double f = 1.0 / static_cast<double>(n);
        for (auto &x : a) x *= f;
    }
}

}  // namespace remix::librosa
