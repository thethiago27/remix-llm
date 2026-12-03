// Porta de remixer/instrumentos.py: `tocar` (supersaw, pluck, piano e órgão), `nota_slap`, `caixa_de_rolo` e `impacto`.
// Cálculo em float64 como o NumPy, com a mesma ordem de operações; as saídas são float32, como no Python. As partes estocásticas
// (fase das serras do supersaw, martelo do piano, ruído da caixa e prato do impacto) usam o PCG64 portado com as sementes do Python.
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "comum/audio.hpp"
#include "sintese/sintese.hpp"  // SR

namespace remix::sintese {

// INSTRUMENTOS do Python, na mesma ordem.
inline constexpr std::array<std::string_view, 4> INSTRUMENTOS = {"supersaw", "pluck", "piano", "orgao"};

// tocar(instrumento, notas, n, sr): um acorde (ou uma nota) de `n` amostras, estéreo. As notas são MIDI (podem ser fracionárias,
// como os floats do Python). Sem notas ou com n <= 0, devolve silêncio estéreo de max(n, 0) amostras, sem olhar o instrumento.
// Um instrumento fora de INSTRUMENTOS lança ErroDeEntrada (o KeyError do Python).
Audio tocar(const std::string &instrumento, const std::vector<double> &notas, std::int64_t n, double sr = SR);

// nota_slap(midi, n, sr): baixo de FM com a puxada de afinação no ataque, mono. n <= 0 dá áudio vazio. `desvioSemitons` sobe a nota uma
// fração de semitom (F-AFINACAO-REFERENCIA, tarefa 36.15); 0 dá os mesmos bits de sempre.
Audio nota_slap(int midi, std::int64_t n, double sr = SR, double desvioSemitons = 0.0);

// caixa_de_rolo(sr, pitch_semitons): caixa curta (int(0,12 * sr) amostras) do rufar do build, mono e com pico em 1.
Audio caixa_de_rolo(double sr = SR, double pitch_semitons = 0.0);

// impacto(n, sr): sub que despenca de 90 para 35 Hz mais o prato de ruído aberto no estéreo. n <= 0 dá áudio estéreo vazio.
Audio impacto(std::int64_t n, double sr = SR);

}  // namespace remix::sintese
