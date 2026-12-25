// Flags do motor (D22, Componente 12, Modelo 7, tarefa 33.1). Desde a R9 (decisão do usuário em 01/12/2026) o motor tem um perfil só: o
// perfil v1 saiu, e o render sem flags, que é o motor portado sem desvio nenhum, é a linha de base do A/B de cada flag (Propriedade 27).
// Cada flag mora num arquivo próprio, render/flags/<flag>.cpp, com os desvios dela em funções separadas, que o render só chama quando
// `FlagsDoRender::ligada` diz sim, e com um `registrar_<flag>(Catalogo &)`, que catalogo.cpp chama.
#pragma once

#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "terceiros/nlohmann/json.hpp"

namespace remix {

struct Plano;
struct Analise;
struct EntradaDoRender;

namespace flags {

enum class EstadoDaFlag { experimental, aprovada, padraoDoV2 };

// O que uma flag pode consultar para saber se vale neste render (Error Scenario 21). `entrada` é nula na exportação MIDI, e `detalhes` é o
// detalhes.json (Modelo 8) que as opções trouxeram, nulo sem ele (tarefas 36.9, 36.11 e 36.13).
struct ContextoDasFlags {
    const Plano *plano = nullptr;
    const EntradaDoRender *entrada = nullptr;
    const nlohmann::json *detalhes = nullptr;
    const Analise *analise = nullptr;
};

// O motivo das flags que leem os detalhes da análise, quando as opções não os trazem: "a análise não tem os detalhes"; vazio com eles.
std::string semOsDetalhes(const ContextoDasFlags &contexto);

// "detalhes" das opções do render e do MIDI (ABI 6): o objeto do detalhes.json da mesma análise, ou nulo sem ele. Outro tipo é ErroDeEntrada,
// com `arquivo` ("opcoes_render.json" ou "opcoes_midi.json") na mensagem. Só as flags que os leem conferem os campos, e só ligadas.
const nlohmann::json *detalhesDasOpcoes(const nlohmann::json &opcoes, std::string_view arquivo);

struct DefinicaoDeFlag {
    std::string id;                  // "F-FX-SEM-SUB"
    std::vector<int> sintomas;       // de 1 a 6, na ordem da triagem
    std::vector<std::string> buses;  // os que a flag pode mudar, com "master" (todo bus soma no master)
    bool alteraAnalise = false;
    EstadoDaFlag estado = EstadoDaFlag::experimental;
    // O motivo para desligar a flag neste render, sem ponto final ("a análise não tem os detalhes"), ou vazio quando ela vale.
    // Sem a função, a flag não tem pré-requisito.
    std::function<std::string(const ContextoDasFlags &)> motivoParaIgnorar;
    // Os campos de seção do formato 2 que só esta flag honra ("breque" na F-BREQUE-COM-CAUDA, 34.12), os mesmos do CampoDoFormato2.catalogo do Swift
    std::vector<std::string> camposDoPlano;
    // Os campos da raiz do plano que só esta flag honra ("saturacao" na F-SAT-NEURAL, 47.9), também no CampoDoFormato2.catalogo, com o nível raiz
    std::vector<std::string> camposDaRaiz;
};

using Catalogo = std::vector<DefinicaoDeFlag>;

// O catálogo do motor, na ordem de registro (catalogo.cpp).
const Catalogo &catalogo();

// {"flags": [{"id", "sintomas", "buses", "altera_analise", "estado", "campos"}]}: o JSON do rm_catalogo_de_flags.
nlohmann::json paraJSON(const Catalogo &catalogo);

// As flags de um render, já resolvidas contra o catálogo.
struct FlagsDoRender {
    std::vector<std::string> efetivas;  // na ordem do catálogo; vazia sem flags
    std::vector<std::string> avisos;    // "Flag <id> ignorada: <motivo>."

    bool ligada(std::string_view id) const;
};

// Lê "flags" do opcoes_render.json (Modelo 7). "flags" que não é uma lista de textos e flag fora do catálogo são ErroDeEntrada: uma flag
// nunca é ignorada em silêncio. "perfil" também é ErroDeEntrada, para quem ainda pede o v1 não receber outro render sem saber. A flag cujo
// pré-requisito falta fica fora das efetivas, com o aviso.
FlagsDoRender resolver(const nlohmann::json &opcoes, const Catalogo &catalogo, const ContextoDasFlags &contexto);

// Os campos do formato 2 que o plano traz e que nenhuma flag ligada honra (Modelo 9, Requisito 37.5, tarefa 33.5): um aviso por flag do catálogo
// que não está em `flags.efetivas`, na ordem do catálogo, "Campos do formato 2 ignorados sem a flag <id>: secoes[<i>].<campo>, ….", com os
// da raiz do plano antes dos das seções, pelo nome ("saturacao"). Um campo nulo conta como ausente.
std::vector<std::string> avisosDosCamposDoFormato2(const nlohmann::json &plano, const Catalogo &catalogo, const FlagsDoRender &flags);

}  // namespace flags
}  // namespace remix
