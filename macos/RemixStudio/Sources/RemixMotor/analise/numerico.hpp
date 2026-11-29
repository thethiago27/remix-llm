// Auxiliares numéricos da análise, com a semântica do NumPy que o analise.py usa.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <limits>
#include <numeric>
#include <string>
#include <vector>

#include "librosa/mel.hpp"

namespace remix::analise {

// Matriz de double em ordem C.
struct Matriz {
    std::size_t linhas = 0, colunas = 0;
    std::vector<double> dados;
    Matriz() = default;
    Matriz(std::size_t l, std::size_t c, double v = 0.0) : linhas(l), colunas(c), dados(l * c, v) {}
    double &em(std::size_t r, std::size_t c) { return dados[r * colunas + c]; }
    double em(std::size_t r, std::size_t c) const { return dados[r * colunas + c]; }
};

inline double media(const double *x, std::size_t n) {
    double s = 0.0;
    for (std::size_t i = 0; i < n; ++i) s += x[i];
    return s / static_cast<double>(n);
}
inline double media(const std::vector<double> &x) { return media(x.data(), x.size()); }

// np.std (ddof = 0)
inline double desvio(const double *x, std::size_t n) {
    const double m = media(x, n);
    double q = 0.0;
    for (std::size_t i = 0; i < n; ++i) q += (x[i] - m) * (x[i] - m);
    return std::sqrt(q / static_cast<double>(n));
}

// _zscore de um vetor: (x - média) / (desvio + 1e-9)
inline std::vector<double> zscore(const std::vector<double> &x) {
    const double m = media(x), s = desvio(x.data(), x.size());
    std::vector<double> r(x.size());
    for (std::size_t i = 0; i < x.size(); ++i) r[i] = (x[i] - m) / (s + 1e-9);
    return r;
}

// np.median
inline double mediana(std::vector<double> x) {
    if (x.empty()) return std::numeric_limits<double>::quiet_NaN();
    std::sort(x.begin(), x.end());
    const std::size_t n = x.size();
    return n % 2 ? x[n / 2] : 0.5 * (x[n / 2 - 1] + x[n / 2]);
}

// np.percentile(x, q) com interpolação linear
inline double percentil(std::vector<double> x, double q) {
    std::sort(x.begin(), x.end());
    const double posicao = (q / 100.0) * static_cast<double>(x.size() - 1);
    const auto baixo = static_cast<std::size_t>(std::floor(posicao));
    const auto alto = std::min(baixo + 1, x.size() - 1);
    const double frac = posicao - static_cast<double>(baixo);
    return x[baixo] + (x[alto] - x[baixo]) * frac;
}

// round(x, 2) do Python: arredonda o valor binário exato (printf é exato) e devolve o double mais próximo do texto.
inline double arredondar(double x, int casas = 2) {
    char buf[64];
    std::snprintf(buf, sizeof buf, "%.*f", casas, x);
    return std::strtod(buf, nullptr);
}

// np.mod / operador % do Python para double: o resultado tem o sinal do divisor
inline double modulo(double a, double b) {
    double r = std::fmod(a, b);
    if (r != 0.0 && ((r < 0) != (b < 0))) r += b;
    return r;
}

// _agregar_por_compasso: média de cada linha dentro de [frames[k], frames[k+1]); exatamente frames.size() - 1 colunas.
inline Matriz agregar_por_compasso(const librosa::MatrizFloat &m, const std::vector<std::int64_t> &frames) {
    const auto n_frames = static_cast<std::int64_t>(m.colunas);
    const std::size_t n = frames.size() < 2 ? 0 : frames.size() - 1;
    Matriz r(m.linhas, n);
    for (std::size_t k = 0; k < n; ++k) {
        const std::int64_t a_i = std::clamp<std::int64_t>(frames[k], 0, std::max<std::int64_t>(n_frames - 1, 0));
        const std::int64_t b_i = std::clamp<std::int64_t>(frames[k + 1], a_i + 1, std::max<std::int64_t>(n_frames, a_i + 1));
        if (b_i > a_i && n_frames > 0) {
            for (std::size_t f = 0; f < m.linhas; ++f) {
                double s = 0.0;
                for (std::int64_t t = a_i; t < b_i; ++t) s += m.em(f, static_cast<std::size_t>(t));
                r.em(f, k) = static_cast<double>(static_cast<float>(s / static_cast<double>(b_i - a_i)));
            }
        }
    }
    return r;
}

}  // namespace remix::analise
