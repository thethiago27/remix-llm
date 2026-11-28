// Algoritmo 1 (design.md): grade de tempo com arredondamento meio-para-par e padrões de 16/32 passos.
// Equivale a `render._Grade` e `render._padrao_do_compasso` do Python.
#pragma once

#include <cstdint>
#include <string_view>

namespace remix {

inline constexpr int PASSOS_POR_COMPASSO = 16;

struct Grade {
    double bpm = 120.0;
    int sr = 44100;
    double swing = 0.0;  // fração de semicolcheia que as semicolcheias ímpares (0-based: 1, 3, ..., 15) atrasam

    std::int64_t amostra(double compasso) const;
    std::int64_t passo(int compasso, int passo) const;
};

// Padrões de 32 passos alternam entre a primeira metade (compasso par) e a segunda (compasso ímpar).
// Padrões de 16 passos ou vazios retornam o próprio padrão.
std::string_view padraoDoCompasso(std::string_view padrao, int compasso);

}  // namespace remix
