// F-SAT-NEURAL (v1/v2): modelo causal no BNNS Graph (v1 overlap-save ou v2 stateful streaming) satura bateria, baixo e/ou master,
// com proteção opcional `bypass_below_hz` (crossover Linkwitz-Riley 4ª ordem, padrão 0 = full-band) e DC Blocker 5 Hz.
#pragma once

#include <memory>
#include <optional>
#include <string_view>

#include "comum/audio.hpp"
#include "efeitos/saturacao_bnns.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix {
struct Plano;
}

namespace remix::flags {

inline constexpr std::string_view F_SAT_NEURAL = "F-SAT-NEURAL";

// O RMS (em dBFS) que a entrada do modelo tem, qualquer que seja o nível do bus: o drive vale o mesmo em qualquer bus, e os modelos treinam
// nesse nível (tools/treino-bnns). Depois do modelo, o bus volta ao RMS que tinha, para a flag mudar a cor e não o volume.
inline constexpr double NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS = -18.0;

enum class PerfilDeSaturacao { calor, fita, clube };
std::string_view nome(PerfilDeSaturacao perfil);

// `plano.saturacao`, na raiz do plano: `perfil` calor, fita ou clube; `drive` de 0 a 1; `buses` (bateria, baixo, master sem repetição);
// `bypass_below_hz` opcional (0 = desligado/full-band [padrão], ou [30, 250] Hz para preservar o sub-grave limpo via crossover LR4).
struct SaturacaoDoPlano {
    PerfilDeSaturacao perfil = PerfilDeSaturacao::fita;
    double drive = 0.35;
    bool bateria = true;
    bool baixo = false;
    bool master = true;
    double bypassBelowHz = 0.0;
};

// Lê `plano.saturacao`. Um valor fora do formato é ErroDeEntrada, com o caminho do campo. No funk, o padrão satura também o baixo, com o sub
// limpo abaixo de `L-GRAVE-SAT-CROSSOVER-HZ` (o que a F-GRAVE-SAT-MULTIBANDA fazia até 22/12/2026); `buses` e `bypass_below_hz` do plano mandam.
SaturacaoDoPlano lerSaturacao(const nlohmann::json &plano, bool funk = false);

struct SaturacaoNeural {
    SaturacaoDoPlano plano;
    std::shared_ptr<efeitos::SaturacaoBNNS> modelo;
};

// Depois do resolver, com a flag ligada: lê o campo e abre <pesos_saturacao>/<perfil>.mlmodelc. Sem os pesos, sem o perfil na pasta ou com um
// modelo que não abre, a flag sai das efetivas com o aviso e o resultado é vazio; "pesos_saturacao" que não é texto é ErroDeEntrada. Antes de
// tudo, confere a F-SAT-NEURAL-V3 (render/flags/sat_neural_v3.hpp).
std::optional<SaturacaoNeural> prepararSaturacaoNeural(FlagsDoRender &flags, const nlohmann::json &opcoes, const nlohmann::json &plano,
                                                       bool funk = false);

// Satura o bus no lugar: com `bypassBelowHz > 0`, divide em sub/alto via LR4, satura só a banda alta + DC blocker 5 Hz e recompõe com
// compensação exata de RMS total; com `bypassBelowHz == 0`, satura full-band (+ DC blocker 5 Hz em modelos v2) mantendo retrocompatibilidade
// bit a bit com modelos v1.
void saturarBus(Audio &bus, const SaturacaoNeural &saturacao, int sr = 44100);

void registrar_sat_neural(Catalogo &catalogo);

}  // namespace remix::flags
