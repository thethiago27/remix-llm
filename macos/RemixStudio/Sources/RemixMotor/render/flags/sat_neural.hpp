// F-SAT-NEURAL (tarefa 47.9, design de 09/12/2026, Frente E3): um modelo causal treinado (tools/treino-bnns), rodando no BNNS Graph, satura a
// bateria, o baixo e/ou o master, com o perfil e o drive de `plano.saturacao`. Os pesos vêm de "pesos_saturacao" nas opções do render: a pasta
// com calor.mlmodelc, fita.mlmodelc e clube.mlmodelc. Buses `bateria`, `baixo` e master: a bateria e o baixo saturados vão à saída e ao
// master, e os ganhos dos outros buses saem da música sem a flag (renderizador.cpp).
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
// nesse nível (tools/treino-bnns). Depois do modelo, o bus volta ao RMS que tinha, para a flag mudar a cor e não o volume (o A/B não pode
// preferir o render só por ser mais alto).
inline constexpr double NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS = -18.0;

enum class PerfilDeSaturacao { calor, fita, clube };
std::string_view nome(PerfilDeSaturacao perfil);

// `plano.saturacao`, na raiz do plano: `perfil` calor, fita ou clube; `drive` de 0 a 1; `buses`, uma lista sem repetição de bateria, baixo e
// master. Ausente ou nulo (o campo ou uma chave), o padrão do design: fita, 0,35, bateria e master.
struct SaturacaoDoPlano {
    PerfilDeSaturacao perfil = PerfilDeSaturacao::fita;
    double drive = 0.35;
    bool bateria = true;
    bool baixo = false;
    bool master = true;
};

// Lê `plano.saturacao`. Um valor fora do formato é ErroDeEntrada, com o caminho do campo.
SaturacaoDoPlano lerSaturacao(const nlohmann::json &plano);

struct SaturacaoNeural {
    SaturacaoDoPlano plano;
    std::shared_ptr<efeitos::SaturacaoBNNS> modelo;
};

// Depois do resolver, com a flag ligada: lê o campo e abre <pesos_saturacao>/<perfil>.mlmodelc. Sem os pesos, sem o perfil na pasta ou com um
// modelo que não abre, a flag sai das efetivas com o aviso ("Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados.") e o
// resultado é vazio; "pesos_saturacao" que não é texto é ErroDeEntrada.
std::optional<SaturacaoNeural> prepararSaturacaoNeural(FlagsDoRender &flags, const nlohmann::json &opcoes, const nlohmann::json &plano);

// No funk, a F-GRAVE-SAT-MULTIBANDA satura a bateria e o 808; com a F-SAT-NEURAL, o modelo fica no lugar dela em cada bus que ele satura
// (renderizador.cpp). Quando o modelo satura a bateria e o baixo, a F-GRAVE-SAT-MULTIBANDA não muda mais nada e sai das efetivas, com o aviso.
void darPrecedenciaASaturacaoNeural(FlagsDoRender &flags, const Plano &plano, const SaturacaoDoPlano &saturacao);

// Satura o bus no lugar: a entrada do modelo no NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS, cada canal pelo modelo e o bus de volta ao RMS de antes.
// Um bus mudo (ou abaixo do piso de silêncio de RMS 1e-9, como uma cauda denormal) fica como está.
void saturarBus(Audio &bus, const SaturacaoNeural &saturacao);

void registrar_sat_neural(Catalogo &catalogo);

}  // namespace remix::flags
