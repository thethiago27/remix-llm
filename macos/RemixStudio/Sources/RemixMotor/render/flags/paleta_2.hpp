// F-PALETA-2 (tarefa 46.8, design de 08/12/2026, seção 5.3): o kit `rock` (só o perfil de mix) e os efeitos de seção `parada_de_fita`,
// `eco_no_vocal` e `gate_ritmico`, que processam o áudio que já existe. A flag não muda nenhum render por si: um plano sem esses valores sai
// igual, bit a bit, e um plano que os usa sem a flag é ErroDeEntrada (D23). Os instrumentos e os efeitos sintetizados da paleta saíram em
// 24/12/2026. O sintoma é o 5, o arranjo repetitivo.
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

// ErroDeEntrada se o plano usa um valor da paleta 2 e a F-PALETA-2 não está entre as efetivas, no primeiro que aparecer.
// Também com a flag: `parada_de_fita` e `pausa_antes_do_drop` na mesma seção são ErroDeEntrada ("use um só"), porque as duas agem no último tempo.
void conferirPaleta2(const Plano &plano, const FlagsDoRender &flags);

// parada de fita: de `inicio` a `fim` (o último tempo da seção), o áudio desacelera até parar, como a fita que perde a tração; termina em
// silêncio, com 5 ms de rampa.
void paradaDeFita(Audio &alvo, std::int64_t inicio, std::int64_t fim, int sr);

// eco na voz (o vocal throw): o trecho de `seco` de `inicio` a `fim` (o último tempo da seção) num eco pontuado (3/4 de tempo, feedback 0,5, só
// o molhado, sem o grave abaixo de 200 Hz), somado à voz a partir de `inicio` com ganho 0,7, com 2 compassos de cauda.
void ecoNoVocal(Audio &voz, const Audio &seco, std::int64_t inicio, std::int64_t fim, double tempoS, int sr);

// gate rítmico (trance gate): em cada semicolcheia da seção, o som passa na primeira metade e cala na segunda, com rampas de 3 ms.
void gateRitmico(Audio &bus, const Grade &grade, int primeiroCompasso, int compassos, int sr);

}  // namespace remix::flags
