// F-VOZ-POR-SECAO (tarefa 34.8, Componente 12): o ganho da voz por seção, em Short-term contra a música da seção, e o desmascaramento dinâmico
// das camadas novas (a harmonia, os chops, os sintes e os efeitos) em 1,6–4 kHz quando a voz está ativa. Buses `vocal`, `sintes`, `harmonia`,
// `chops`, `fx` e master: a bateria e o baixo não mudam, e os ganhos das camadas, dos efeitos e da voz saem da música sem a flag
// (renderizador.cpp), para a flag só mudar o que declara (Propriedade 28).
#pragma once

#include <cstdint>
#include <string_view>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "render/grade.hpp"

namespace remix::flags {

inline constexpr std::string_view F_VOZ_POR_SECAO = "F-VOZ-POR-SECAO";

// O ganho da faixa de presença das camadas novas, amostra a amostra: 1 com a voz quieta e 10^(-L-VOZ-DESMASCARAR-DB / 20) com ela ativa, com
// ataque de 10 ms e volta de 150 ms. A voz está ativa no bloco de 10 ms cujo RMS (mono) fica a até L-VOZ-PAUSA-DB do P95 dos blocos com som, a
// regra do detector de pausas. `vozSeca` é o bus vocal antes do tratamento, sem o reverb, que estenderia a voz.
std::vector<float> ganhoDaPresenca(const Audio &vozSeca, int sr);

// bus - (1 - ganho) · presença(bus), onde a presença é a banda de 1,6 a 4 kHz (Butterworth de 2ª ordem, ida e volta, sem fase): o resto do bus
// não muda, e com o ganho 1 o bus sai igual.
void desmascarar(Audio &bus, const std::vector<float> &ganho, int sr);

// Um trecho de voz para o ganho por seção: onde ele começa a soar e o índice da seção dele.
struct InicioDeTrecho {
    std::int64_t inicio = 0;
    int secao = 0;
};

// O ganho da voz em cada seção do plano: o que põe o Short-term mediano da voz a `alvoLu` do da música da seção (as janelas de 3 s inteiras na
// seção e finitas, as do `lufs_short_term` das métricas v2); sem janela inteira, o LUFS integrado da seção; sem medida ou numa seção sem voz,
// `ganhoGlobal` (o do render sem a flag). O ganho fica a até L-VOZ-POR-SECAO-DESVIO-MAX-DB do `ganhoGlobal`, que já vem limitado a [0,1, 8]
// pelo `_ganho_relativo`: quando o ganho único bate no teto de 8, a seção ainda pode subir até o limite.
std::vector<double> ganhosPorSecao(const Plano &plano, const Grade &grade, const Audio &voz, const Audio &musica, double alvoLu,
                                   double ganhoGlobal);

// Multiplica a voz pelo ganho da seção de cada trecho: o ganho de um trecho vale do começo dele até o começo do seguinte (o reverb dele vai
// junto), com uma rampa de 10 ms que termina na troca. Antes do primeiro trecho vale o ganho dele. Assim uma frase que começa antes da seção dela
// (a anacruse) não muda de volume no meio.
void aplicarGanhosPorTrecho(Audio &voz, std::vector<InicioDeTrecho> trechos, const std::vector<double> &ganhos, int sr);

void registrar_voz_por_secao(Catalogo &catalogo);

}  // namespace remix::flags
