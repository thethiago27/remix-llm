// Baixo, acordes e tom (remixer/analise.py: _notas_do_baixo, _acordes e _estimar_tonalidade).
#pragma once

#include <vector>

#include "analise/rastro.hpp"
#include "ponte/dominio.hpp"

namespace remix::analise {

inline constexpr double MARGEM_DA_TERCA = 0.03;  // abaixo disso, maior e menor empatam e o acorde vira "5" (sem terça)

// Nota mais presente nas 3 oitavas graves (Mi1 a Ré#4) em cada compasso; -1 sem grave.
std::vector<int> notas_do_baixo(const std::vector<float> &base_harmonica, const std::vector<double> &inicios, Rastro *rastro = nullptr);

// Acorde de cada compasso: o croma comparado com as 24 tríades; a nota do baixo desempata.
std::vector<Acorde> acordes(const std::vector<float> &fonte_harmonica, const std::vector<double> &inicios, const std::vector<int> &notas_baixo,
                            Rastro *rastro = nullptr);

// Krumhansl-Kessler sobre o croma médio.
Tonalidade estimar_tonalidade(const std::vector<float> &sinal_harmonico, Rastro *rastro = nullptr);

}  // namespace remix::analise
