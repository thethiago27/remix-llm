// Baixo, acordes e tom (remixer/analise.py: _notas_do_baixo, _acordes e _estimar_tonalidade).
#pragma once

#include <array>
#include <vector>

#include "analise/rastro.hpp"
#include "librosa/mel.hpp"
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

// As partes do `_estimar_tonalidade` que os detalhes da análise (tarefa 30.5) também usam: o croma médio do chroma_cqt padrão (arredondado a
// float32, como o NumPy) e as 24 correlações de Pearson com os perfis, maior de Dó a Si e depois menor de Dó a Si.
std::array<double, 12> croma_medio(const std::vector<float> &sinal);
// O mesmo, sobre o croma já calculado (o `chroma_cqt` padrão do sinal): os detalhes o reusam na harmonia de Viterbi (tarefa 47.3).
std::array<double, 12> croma_medio(const librosa::MatrizFloat &croma);
std::array<double, 24> correlacoes_do_tom(const std::array<double, 12> &croma);

}  // namespace remix::analise
