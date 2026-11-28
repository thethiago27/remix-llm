// Primitivas numéricas com o mesmo comportamento do NumPy 2.4.6: soma pareada, linspace, percentil linear, mediana
// e arredondamento. Cada função copia a ordem das operações do NumPy, porque a ordem muda os últimos bits.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace remix {

// Soma pareada de np.sum sobre um vetor contíguo (loops_utils.h.src, PW_BLOCKSIZE = 128). Acumula no próprio tipo (float em float32).
template <typename T>
T soma_pareada_bruta(const T *a, std::int64_t n) {
    if (n < 8) {
        T res = static_cast<T>(-0.0);  // começa em -0 para preservar -0
        for (std::int64_t i = 0; i < n; ++i) res += a[i];
        return res;
    }
    if (n <= 128) {
        T r[8];
        for (int k = 0; k < 8; ++k) r[k] = a[k];
        std::int64_t i = 8;
        for (; i < n - (n % 8); i += 8) {
            for (int k = 0; k < 8; ++k) r[k] += a[i + k];
        }
        T res = ((r[0] + r[1]) + (r[2] + r[3])) + ((r[4] + r[5]) + (r[6] + r[7]));
        for (; i < n; ++i) res += a[i];  // o resto, fora dos múltiplos de 8
        return res;
    }
    std::int64_t n2 = n / 2;
    n2 -= n2 % 8;
    return soma_pareada_bruta(a, n2) + soma_pareada_bruta(a + n2, n - n2);
}

// np.sum(x): o acumulador da redução começa no 0 (identidade do add) e recebe a soma pareada.
template <typename T>
T soma(const T *a, std::int64_t n) {
    return static_cast<T>(static_cast<T>(0) + soma_pareada_bruta(a, n));
}

// np.mean(x) de um vetor 1-D contíguo: a soma dividida por n, no tipo do vetor.
template <typename T>
T media(const T *a, std::int64_t n) {
    return static_cast<T>(soma(a, n) / static_cast<T>(n));
}

// np.linspace(inicio, fim, n, endpoint) em float64.
inline std::vector<double> linspace(double inicio, double fim, std::int64_t n, bool endpoint = true) {
    std::vector<double> y(static_cast<std::size_t>(std::max<std::int64_t>(n, 0)));
    if (n <= 0) return y;
    const double div = static_cast<double>(endpoint ? n - 1 : n);
    const double delta = fim - inicio;
    for (std::int64_t i = 0; i < n; ++i) y[static_cast<std::size_t>(i)] = static_cast<double>(i);
    if (div > 0) {
        const double passo = delta / div;
        if (passo == 0) {
            for (auto &v : y) v = (v / div) * delta;
        } else {
            for (auto &v : y) v = v * passo;
        }
    } else {
        for (auto &v : y) v = v * delta;  // n == 1 e endpoint: o NumPy multiplica por delta
    }
    for (auto &v : y) v += inicio;
    if (endpoint && n > 1) y.back() = fim;
    return y;
}

// np.median de um vetor 1-D: n ímpar pega o do meio; n par faz (a + b) / 2 no tipo do vetor.
template <typename T>
T mediana(std::vector<T> v) {
    const std::size_t n = v.size();
    if (n == 0) return std::nan("");
    std::sort(v.begin(), v.end());
    if (n % 2 == 1) return v[n / 2];
    const T soma2 = v[n / 2 - 1] + v[n / 2];
    return static_cast<T>(soma2 / static_cast<T>(2));
}

// np.percentile(v, q) com método "linear" (o padrão). q em [0, 100]. O índice virtual é (n-1) * (q/100) em float64.
template <typename T>
T percentil(std::vector<T> v, double q) {
    const std::int64_t n = static_cast<std::int64_t>(v.size());
    if (n == 0) return static_cast<T>(std::nan(""));
    std::sort(v.begin(), v.end());
    const double fracao = q / 100.0;
    const double virtual_ = static_cast<double>(n - 1) * fracao;
    std::int64_t anterior = static_cast<std::int64_t>(std::floor(virtual_));
    const double gama = virtual_ - static_cast<double>(anterior);
    std::int64_t proximo = anterior + 1;
    anterior = std::clamp<std::int64_t>(anterior, 0, n - 1);
    proximo = std::clamp<std::int64_t>(proximo, 0, n - 1);
    const T a = v[static_cast<std::size_t>(anterior)], b = v[static_cast<std::size_t>(proximo)];
    // _lerp do NumPy: a + (b - a) * t, e b - (b - a) * (1 - t) quando t >= 0.5
    // _lerp do NumPy 2.4 com q escalar do Python ("weak_q"): gama vira um float do Python, que adota o tipo do vetor ao
    // multiplicar. Em float32, o produto é em float32 com gama arredondado; `1 - gama` é calculado em float64 e só então
    // arredondado. Em float64, tudo é float64.
    const T t = static_cast<T>(gama);
    const T diff = static_cast<T>(b - a);
    T res = static_cast<T>(a + static_cast<T>(diff * t));
    if (gama >= 0.5) res = static_cast<T>(b - static_cast<T>(diff * static_cast<T>(1.0 - gama)));
    return res;
}

// np.round(x) / round() do Python 3: meio-para-par.
inline double arredondar_par(double x) { return std::nearbyint(x); }
// int(x) do Python: trunca em direção ao zero.
inline std::int64_t truncar(double x) { return static_cast<std::int64_t>(x); }

}  // namespace remix
