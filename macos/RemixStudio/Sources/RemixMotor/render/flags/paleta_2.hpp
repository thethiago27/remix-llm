// F-PALETA-2 (tarefa 46.8, design de 08/12/2026, seção 5.3): a segunda paleta de instrumentos e efeitos do motor. A flag não muda nenhum render
// por si: ela só deixa o plano usar os valores novos, no fim dos enums (ponte/dominio.hpp): o kit `rock`, os sintes `pad`, `stab`, `lead`, `acid`,
// `sino` e `guitarra`, os baixos `reese` e `baixo_eletrico` (sintese/instrumentos.hpp) e os efeitos de seção `downlifter`, `prato_reverso`, `parada_de_fita`, `eco_no_vocal` e
// `gate_ritmico` (aqui, 46.8b). Um plano sem esses valores sai igual, bit a bit, com e sem a flag. Sem a flag, um plano que os usa é
// ErroDeEntrada (D23: um valor novo num enum que já existe só vale com a flag), no render e no MIDI. O sintoma é o 5, o arranjo repetitivo.
// Buses, onde os valores novos agem: `bateria` (kit rock e efeitos), `sintes` e `baixo` (sintes, baixos e gate), `harmonia` (o gate), `fx` (o downlifter e o prato
// reverso), `vocal` (o eco), `bateria` e `chops` (a parada de fita para a base inteira, como a pausa_antes_do_drop), `midi` (os programas novos
// e o lead e o acid monofônicos) e o master.
#pragma once

#include <cstdint>
#include <string_view>

#include "comum/audio.hpp"
#include "render/flags/flags.hpp"

namespace remix {
struct Grade;
}

namespace remix::flags {

inline constexpr std::string_view F_PALETA_2 = "F-PALETA-2";

void registrar_paleta_2(Catalogo &catalogo);

// ErroDeEntrada se o plano usa um valor da paleta 2 e a F-PALETA-2 não está entre as efetivas: "Plano: secoes[<i>]: sintes[<j>].instrumento
// 'pad' só vale com a flag F-PALETA-2." ou "Plano: secoes[<i>]: baixo.timbre 'reese' só vale com a flag F-PALETA-2.", o primeiro que aparecer.
// Também com a flag: `parada_de_fita` e `pausa_antes_do_drop` na mesma seção são ErroDeEntrada ("use um só"), porque as duas agem no último tempo.
void conferirPaleta2(const Plano &plano, const FlagsDoRender &flags);

// Os efeitos de seção da paleta 2 (46.8b). `a` e `b` são o começo e o fim da seção, em amostras; `compasso`, o tamanho de um compasso; `indice`,
// o da seção no plano (as sementes do ruído); `crossover`, o da F-FX-SEM-SUB (0 sem ela), que tira o sub do downlifter e do prato como do riser.

// downlifter: ruído que desce (um passa-baixa de 9 kHz a 250 Hz) e some, nos 2 primeiros compassos da seção (ou nela toda, se for menor), no fx.
void downlifter(Audio &fx, std::int64_t a, std::int64_t b, std::int64_t compasso, int indice, double crossover, int sr);

// prato reverso: um prato de ruído agudo ao contrário, que cresce até o fim da seção, no último compasso, no fx.
void pratoReverso(Audio &fx, std::int64_t a, std::int64_t b, std::int64_t compasso, int indice, double crossover, int sr);

// parada de fita: de `inicio` a `fim` (o último tempo da seção), o áudio desacelera até parar, como a fita que perde a tração; termina em
// silêncio, com 5 ms de rampa.
void paradaDeFita(Audio &alvo, std::int64_t inicio, std::int64_t fim, int sr);

// eco na voz (o vocal throw): o trecho de `seco` de `inicio` a `fim` (o último tempo da seção) num eco pontuado (3/4 de tempo, feedback 0,5, só
// o molhado, sem o grave abaixo de 200 Hz), somado à voz a partir de `inicio` com ganho 0,7, com 2 compassos de cauda.
void ecoNoVocal(Audio &voz, const Audio &seco, std::int64_t inicio, std::int64_t fim, double tempoS, int sr);

// gate rítmico (trance gate): em cada semicolcheia da seção, o som passa na primeira metade e cala na segunda, com rampas de 3 ms.
void gateRitmico(Audio &bus, const Grade &grade, int primeiroCompasso, int compassos, int sr);

}  // namespace remix::flags
