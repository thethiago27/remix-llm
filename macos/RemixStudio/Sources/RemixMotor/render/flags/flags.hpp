// Perfis e flags do motor (D22, Componente 12, Modelo 7, tarefa 33.1). O perfil v1 é o motor portado, sem desvio nenhum; o v2 é o v1 mais as
// flags pedidas. Cada flag mora num arquivo próprio, render/flags/<flag>.cpp, com os desvios dela em funções separadas, que o render só chama
// quando `FlagsDoRender::ligada` diz sim (nunca no v1), e com um `registrar_<flag>(Catalogo &)`, que catalogo.cpp chama.
#pragma once

#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "terceiros/nlohmann/json.hpp"

namespace remix {

struct Plano;
struct EntradaDoRender;

namespace flags {

enum class EstadoDaFlag { experimental, aprovada, padraoDoV2 };

// O que uma flag pode consultar para saber se vale neste render (Error Scenario 21).
struct ContextoDasFlags {
    const Plano *plano = nullptr;
    const EntradaDoRender *entrada = nullptr;
};

struct DefinicaoDeFlag {
    std::string id;                  // "F-GRAVE-DUCK"
    std::vector<int> sintomas;       // de 1 a 6, na ordem da triagem
    std::vector<std::string> buses;  // os que a flag pode mudar, com "master" (todo bus soma no master)
    bool alteraAnalise = false;
    EstadoDaFlag estado = EstadoDaFlag::experimental;
    // O motivo para desligar a flag neste render, sem ponto final ("a análise não tem os detalhes"), ou vazio quando ela vale.
    // Sem a função, a flag não tem pré-requisito.
    std::function<std::string(const ContextoDasFlags &)> motivoParaIgnorar;
};

using Catalogo = std::vector<DefinicaoDeFlag>;

// O catálogo do motor, na ordem de registro (catalogo.cpp).
const Catalogo &catalogo();

// {"flags": [{"id", "sintomas", "buses", "altera_analise", "estado"}]}: o JSON do rm_catalogo_de_flags.
nlohmann::json paraJSON(const Catalogo &catalogo);

// O perfil e as flags de um render, já resolvidos contra o catálogo.
struct FlagsDoRender {
    std::string perfil = "v1";
    std::vector<std::string> efetivas;  // na ordem do catálogo; sempre vazia no v1
    std::vector<std::string> avisos;    // "Flag <id> ignorada: <motivo>."

    bool ligada(std::string_view id) const;
};

// Lê "perfil" e "flags" do opcoes_render.json (Modelo 7). Perfil fora de "v1" e "v2", "flags" que não é uma lista de textos e flag fora do
// catálogo são ErroDeEntrada nos dois perfis: uma flag nunca é ignorada em silêncio. No v1, a lista não liga nada; no v2, a flag cujo
// pré-requisito falta fica fora das efetivas, com o aviso.
FlagsDoRender resolver(const nlohmann::json &opcoes, const Catalogo &catalogo, const ContextoDasFlags &contexto);

}  // namespace flags
}  // namespace remix
