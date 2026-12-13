// Mixagem do render (render.py): operações de bus, sidechain, ganho relativo em LUFS, tratamentos de cada bus e efeitos de seção.
// Os buses são Audio estéreo float32, como os arrays (2, n) do NumPy; as contas seguem a ordem e os tipos do Python.
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/reverb_estudio.hpp"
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

// O bombeado do render sem flags: o do baixo sintetizado e do slap (os padrões de `sidechain`) e o do 808 fora do funk.
inline constexpr double SIDECHAIN_PROFUNDIDADE = 0.75;
inline constexpr double SIDECHAIN_RECUPERACAO_S = 0.09;
inline constexpr double SIDECHAIN_808_PROFUNDIDADE = 0.65;
inline constexpr double SIDECHAIN_808_RECUPERACAO_S = 0.06;

// `_sidechain`: o bombeado de cada kick (1 - profundidade · exp(-t / recuperação)), com ataque de 3 ms.
std::vector<float> sidechain(const std::vector<std::int64_t> &kicks, std::int64_t n, int sr, double profundidade = SIDECHAIN_PROFUNDIDADE,
                             double recuperacaoS = SIDECHAIN_RECUPERACAO_S);

// O mesmo bombeado, aplicado num envelope que já existe: cada kick de `kicks` baixa o envelope para o mínimo entre ele e a curva. Com
// vários grupos de kicks, a ordem não muda o resultado. `sidechain` é um envelope de uns com uma chamada desta.
void aplicarSidechain(std::vector<float> &envelope, const std::vector<std::int64_t> &kicks, int sr, double profundidade, double recuperacaoS);

// `_ganho_relativo`: ganho que põe `audio` a `relativoLufs` da `referencia`, limitado a [0,1, 8]; 1 se algum dos dois for silêncio.
double ganhoRelativo(const Audio &audio, const Audio &referencia, double relativoLufs);

Audio filtroPassaAltaDeQuartaOrdem(const Audio &audio, double corteHz, int sr);  // sosfiltfilt(butter(4, corte, "highpass"))

// `_tratar_chops`, `_pegada_de_funk` e `_tratar_vocal`. Com `semSubNoMolhado`, tratarChops também devolve nele a mesma saída sem o sub do
// eco e do reverb (F-FX-SEM-SUB, tarefa 34.10); a saída de sempre não muda.
Audio tratarChops(const Audio &chops, const Grade &grade, int sr, Audio *semSubNoMolhado = nullptr, bool compEstudio = false,
                  const flags::ReverbDoPlano *reverbEstudio = nullptr);
std::pair<Audio, Audio> pegadaDeFunk(const Audio &bateria, const Audio &baixo808, int sr);
// Só a parte da bateria da pegada do funk, a mesma de pegadaDeFunk: para os aéreos acompanhados dos sub-buses espaciais (tarefa 48.1).
Audio pegadaDaBateriaDeFunk(const Audio &bateria, bool compEstudio = false);
// Só a parte do 808 da pegada do funk, a mesma de pegadaDeFunk: para o 808 com as notas das flags harmônicas (tarefa 36.11).
Audio pegadaDo808DeFunk(const Audio &baixo808, int sr);
// Com `cauda` (tarefa 48.1, os sub-buses espaciais), também devolve nela só a parte molhada da saída: os reverbs sem o seco (o seco vezes o
// `ganho_seco()` de cada reverb, pela máscara do `reverb_no_vocal`) e o eco pontuado da paleta 2. A saída de sempre não muda.
Audio tratarVocal(const Audio &vocal, const Plano &plano, const Grade &grade, int sr, Audio *cauda = nullptr, bool compEstudio = false,
                  const flags::ReverbDoPlano *reverbEstudio = nullptr);

// `_aplicar_efeitos`: varreduras de filtro, impacto, sirene, riser e a pausa antes do drop. `busesPausa` são os buses de instrumentos
// (já misturados) que também silenciam na pausa. `outrasMusicas` recebem as mesmas varreduras e a mesma pausa de `musica`, cada uma com um
// filtro novo: é a música com as flags do grave, ao lado da música sem elas, que dá os ganhos da voz e dos efeitos (tarefa 34.1).
// `crossoverDaSireneEDoRiser` > 0 tira da sirene e do riser o que fica abaixo dele (F-FX-SEM-SUB, tarefa 34.10).
// `breques` (F-BREQUE-COM-CAUDA, tarefa 34.12), um por seção, troca a pausa antes do drop pelo breque do campo ou da pausa, com a cauda.
// `copiasEspaciais` (tarefa 48.1) são os sub-buses espaciais de instrumento: recebem o mesmo que a música (as varreduras, cada uma com um
// filtro novo, a parada de fita, a pausa e o silêncio em todo breque), mas nunca dão a cauda do breque, que sai da última das músicas.
void aplicarEfeitosDeSecao(const Plano &plano, const Grade &grade, Audio &musica, Audio &fx, const std::vector<Audio *> &busesPausa,
                           int sr, const std::vector<Audio *> &outrasMusicas = {}, double crossoverDaSireneEDoRiser = 0.0,
                           const std::vector<std::optional<flags::BrequeDoRender>> *breques = nullptr,
                           const std::vector<Audio *> &copiasEspaciais = {},
                           const flags::ReverbDoPlano *reverbEstudio = nullptr);

}  // namespace remix
