// F-GROOVE-SIMBOLICO (tarefa 47.1, design de 09/12/2026, Frente B, seção 5.2): um padrão de 16 passos repetido por 16 compassos soa mecânico
// (sintoma 5). Com a flag, a bateria e o baixo de cada compasso saem das funções puras deste arquivo, que o render e a exportação MIDI chamam
// igual:
//
// - fills de frase, só com as peças que o kit já tem: no house, caixa do rolo/clap/hat; no funk, perc/clap; no rock, virada de caixa com crash.
//   Nunca no último compasso de uma seção que já termina com virada, rolo de caixa, pausa, breque ou parada de fita;
// - variação: na segunda metade das seções de 8 compassos ou mais, hats fantasmas em semicolcheias vazias;
// - acentos e micro-timing: o peso métrico de cada passo e um desvio de até 6 ms, só no hat e no perc. O kick e o clap nunca saem da grade;
// - notas de aproximação do baixo: na última batida de um compasso cujo seguinte troca de nota (ou numa batida nova no passo 15), uma nota
//   vizinha da seguinte, da escala, entre Mi1 e Ré#2. O tempo 1 do baixo não muda.
//
// O sorteio usa o PCG64 de comum/pcg64, semeado pelo FNV-1a de 64 bits do nome da seção, do compasso, do papel e do passo (o design): cada
// golpe tem o seu, que não depende dos outros. Seções com o mesmo nome tocam o mesmo groove. Sem a flag, nada daqui roda e o render e o MIDI
// são os de sempre, bit a bit (Propriedade 27). Com a flag e sem o campo `groove`, valem os padrões abaixo, para o A/B valer sobre qualquer
// plano.
#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <tuple>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "render/programacao.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_GROOVE_SIMBOLICO = "F-GROOVE-SIMBOLICO";

enum class Fills { nenhum, sutil, frase };

// `secoes[].groove` (formato 2): cada chave ausente ou nula fica no padrão.
struct GrooveDaSecao {
    double variacao = 0.5;    // 0 a 1: os hats fantasmas da segunda metade e, a partir de 0,5, a batida nova de aproximação do baixo
    Fills fills = Fills::frase;
    double humanizar = 0.35;  // 0 a 1: os acentos e o micro-timing do hat e do perc
    bool transicoesDoBaixo = true;

    bool operator==(const GrooveDaSecao &) const = default;
};

// O groove de cada seção do plano: o do campo, ou o padrão.
struct GrooveDoPlano {
    std::vector<std::optional<GrooveDaSecao>> campos;  // um por seção, na ordem; nullopt sem o campo
    // as seções com `breque` que a F-BREQUE-COM-CAUDA honra neste render ou MIDI (o último compasso delas não tem fill); vazio sem a flag
    std::vector<bool> comBreque;

    GrooveDaSecao daSecao(std::size_t indice) const;
    bool temBreque(std::size_t indice) const { return indice < comBreque.size() && comBreque[indice]; }
};

// O `groove` de cada seção do plano JSON. Um groove mal formado é ErroDeEntrada com o caminho ("Plano: secoes[2].groove.fills aceita nenhum,
// sutil ou frase."): o validador do Swift recusa o mesmo antes.
GrooveDoPlano lerGroove(const nlohmann::json &plano);

// As peças de um golpe: as quatro do kit e a caixa do rolo de caixa (a mais grave das caixas do rolo; nota 38 no MIDI).
enum class PecaDoGroove { kick = 0, clap = 1, hat = 2, perc = 3, caixa = 4 };

// Um golpe de bateria de um compasso: a peça, o passo, o símbolo do padrão (o fill e o fantasma usam 'x' e 'o'), o ganho por cima da
// velocidade do símbolo e o atraso em segundos (negativo adianta).
struct GolpeDeBateria {
    PecaDoGroove peca = PecaDoGroove::kick;
    int passo = 0;
    char simbolo = 'x';
    double ganho = 1.0;
    double atrasoS = 0.0;
};

// O FNV-1a de 64 bits do nome, do compasso, do papel e do passo: a semente do PCG64 de um golpe.
std::uint64_t sementeDoGroove(std::string_view nome, int compasso, std::string_view papel, int passo);

// O compasso termina ocupado por um efeito do último tempo: é o último da seção, e ela tem virada, rolo de caixa, pausa antes do drop,
// parada de fita ou breque (`temBreque`). Ali, nenhum fill.
bool ultimoCompassoOcupado(const SecaoDoPlano &secao, int compasso, bool temBreque);

// Os golpes da bateria do compasso `compasso` da seção, com o groove, a partir dos padrões do compasso (kick, clap, hat e perc, já com a
// virada aplicada pelo chamador), em ordem de peça e de passo. Os golpes do kick e do clap do padrão saem como estão.
std::vector<GolpeDeBateria> bateriaComGroove(const std::array<std::string, 4> &padroes, const SecaoDoPlano &secao, Kit kit, int compasso,
                                             const GrooveDaSecao &groove, bool ocupado);

// Uma batida do baixo com a nota: as do padrão e, com a variação, as de aproximação inseridas no passo 15.
struct BatidaDoBaixo {
    int compasso = 0;
    int passo = 0;
    char simbolo = 'x';
    int midi = 0;
};

// As batidas do baixo da seção com as aproximações. `batidas` são as do padrão, (compasso, passo, símbolo), em ordem, e `midis`, a nota de
// cada compasso. Quando o compasso seguinte da mesma seção tem outra nota, a última batida do compasso nos passos 14 ou 15 (que não seja a
// primeira dele) troca para a aproximação; sem batida ali e com `variacao >= 0,5`, entra uma nova no passo 15, fantasma.
std::vector<BatidaDoBaixo> baixoComGroove(const std::vector<std::tuple<int, int, char>> &batidas, const std::vector<int> &midis,
                                          const GrooveDaSecao &groove, const Tonalidade &tom, const Escala *escala);

// A nota de aproximação de `alvo`, vinda de `atual`: a primeira de alvo-1, alvo-2, alvo+1 e alvo+2 que é da escala, não é `atual` e fica
// entre Mi1 (28) e Ré#2 (39); sem nenhuma, a vizinha cromática dentro da faixa.
int notaDeAproximacao(int atual, int alvo, const Tonalidade &tom, const Escala &escala);

// Os sintes (tarefa 47.2). O piso da condução de vozes: Fá3 (53) quando o baixo toca na seção, 0 (sem piso) quando não.
inline constexpr int FA3 = 53;
int pisoDaConducao(const SecaoDoPlano &secao);
// A dobra na oitava de cima da voz mais aguda: só nas camadas de acordes (não no lead nem no acid, que tocam só a mais aguda), na segunda
// metade das seções de 16 compassos ou mais, com `variacao` de 0,6 ou mais, e só se a dobra fica até Mi6 (88: o teto do centro da oitava 0,
// Mi5, uma oitava acima).
inline constexpr int MI6 = 88;
bool comDobra(const SecaoDoPlano &secao, const Sinte &camada, int compasso, const GrooveDaSecao &groove);
void dobrarNaOitava(std::vector<double> &notas);
// O micro-timing de um toque de arpejo, em segundos: `humanizar` × 6 ms × (2v − 1), com v sorteado pela seção, pela camada, pelo compasso
// e pelo passo; 0 fora dos arpejos.
double atrasoDoSinte(const SecaoDoPlano &secao, std::size_t indiceDaCamada, int compasso, int passo, const GrooveDaSecao &groove);

}  // namespace remix::flags
