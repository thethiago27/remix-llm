// Mixagem do render (render.py): operações de bus, sidechain, ganho relativo em LUFS, tratamentos de cada bus e efeitos de seção.
// Os buses são Audio estéreo float32, como os arrays (2, n) do NumPy; as contas seguem a ordem e os tipos do Python.
#pragma once

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/grade.hpp"

namespace remix {

inline constexpr int SR_MIX = 44100;
inline constexpr std::int64_t CAUDA = static_cast<std::int64_t>(2.5 * SR_MIX);  // espaço para o reverb terminar depois do último compasso

// `_somar`: soma `som * ganho` no bus a partir de `posicao`. `som` mono vale para os dois canais. Posição negativa (anacruse antes
// do começo) descarta o que ficaria fora. `limite` >= 0 corta `som` nas primeiras `limite` amostras antes de tudo (som[:, :limite]).
void somar(Audio &bus, std::int64_t posicao, const Audio &som, double ganho = 1.0, std::int64_t limite = -1);

// bus += outro (mesmo tamanho ou menor), na ordem dos canais.
void somarBus(Audio &bus, const Audio &outro);
void multiplicarPorEscalar(Audio &bus, float escalar);
void multiplicarPorEnvelope(Audio &bus, const std::vector<float> &envelope);
bool temSom(const Audio &bus) noexcept;  // arr.any()

// `_silenciar`: rampa de 5 ms até `a` e silêncio de `a` a `b`.
void silenciar(Audio &bus, std::int64_t a, std::int64_t b, int sr);

// `_sidechain`: o bombeado de cada kick (1 - profundidade · exp(-t / recuperação)), com ataque de 3 ms.
std::vector<float> sidechain(const std::vector<std::int64_t> &kicks, std::int64_t n, int sr, double profundidade = 0.75,
                             double recuperacaoS = 0.09);

// `_ganho_relativo`: ganho que põe `audio` a `relativoLufs` da `referencia`, limitado a [0,1, 8]; 1 se algum dos dois for silêncio.
double ganhoRelativo(const Audio &audio, const Audio &referencia, double relativoLufs);

Audio filtroPassaAltaDeQuartaOrdem(const Audio &audio, double corteHz, int sr);  // sosfiltfilt(butter(4, corte, "highpass"))

// `_tratar_chops`, `_pegada_de_funk` e `_tratar_vocal`.
Audio tratarChops(const Audio &chops, const Grade &grade, int sr);
std::pair<Audio, Audio> pegadaDeFunk(const Audio &bateria, const Audio &baixo808, int sr);
Audio tratarVocal(const Audio &vocal, const Plano &plano, const Grade &grade, int sr);

// `_aplicar_efeitos`: varreduras de filtro, impacto, sirene, riser e a pausa antes do drop. `busesPausa` são os buses de instrumentos
// (já misturados) que também silenciam na pausa.
void aplicarEfeitosDeSecao(const Plano &plano, const Grade &grade, Audio &musica, Audio &fx, const std::vector<Audio *> &busesPausa,
                           int sr);

}  // namespace remix
