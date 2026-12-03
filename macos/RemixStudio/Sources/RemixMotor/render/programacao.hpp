// Notas da programação do render: porta de `resolver_nota_baixo`, `resolver_notas_camada`, `_conduzir_vozes` e `_ciclo` de render.py.
// O render de áudio e a exportação MIDI usam as mesmas funções, para os dois soarem a mesma harmonia.
#pragma once

#include <array>
#include <vector>

#include "ponte/dominio.hpp"

namespace remix {

// Os intervalos dos 7 graus a partir da tônica.
using Escala = std::array<int, 7>;

inline constexpr Escala ESCALA_MAIOR = {0, 2, 4, 5, 7, 9, 11};
inline constexpr Escala ESCALA_MENOR = {0, 2, 3, 5, 7, 8, 10};

inline const Escala &escalaDoModo(Modo modo) noexcept { return modo == Modo::maior ? ESCALA_MAIOR : ESCALA_MENOR; }

// Quantos compassos da fonte se repetem: harmonia e baixo seguem o mesmo ciclo do vocal.
int cicloDaSecao(const SecaoDoPlano &secao, int compassosDaFonte) noexcept;

// Nota MIDI (entre Mi1 e Ré#2) do baixo num compasso da seção; `fonte` é nulo quando a seção não tem fonte. `escala` troca a escala do modo
// do tom pela da F-TOM-CONFIANCA (tarefa 36.13); nula, a de sempre.
int resolverNotaBaixo(const Analise &analise, const Tonalidade &tom, const SecaoDoPlano &secao, const Secao *fonte, int compasso,
                      int transpor, const Escala *escala = nullptr);

// Notas MIDI de uma camada de sinte numa batida (acorde com condução de vozes ou tétrade, arpejo ou melodia).
// `anterior` é o acorde da batida anterior da mesma camada (vazio na primeira); `escala`, como em resolverNotaBaixo.
std::vector<double> resolverNotasCamada(const Analise &analise, const Tonalidade &tom, const Sinte &camada, const SecaoDoPlano &secao,
                                        const Secao *fonte, int compasso, int batida, int transpor,
                                        const std::vector<double> &anterior = {}, const Escala *escala = nullptr);

}  // namespace remix
