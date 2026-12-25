// A escala dos graus dos chops e o ciclo de compassos da seção, iguais no render de áudio e na exportação MIDI.
#pragma once

#include <array>

#include "ponte/dominio.hpp"

namespace remix {

// Os intervalos dos 7 graus a partir da tônica.
using Escala = std::array<int, 7>;

inline constexpr Escala ESCALA_MAIOR = {0, 2, 4, 5, 7, 9, 11};
inline constexpr Escala ESCALA_MENOR = {0, 2, 3, 5, 7, 8, 10};

inline const Escala &escalaDoModo(Modo modo) noexcept { return modo == Modo::maior ? ESCALA_MAIOR : ESCALA_MENOR; }

// Quantos compassos da fonte se repetem: a harmonia segue o mesmo ciclo do vocal.
int cicloDaSecao(const SecaoDoPlano &secao, int compassosDaFonte) noexcept;

}  // namespace remix
