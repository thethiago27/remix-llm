// As flags de um render, resolvidas contra o catálogo (Modelo 7, Error Scenario 21, tarefa 33.1; perfil único desde a R9).
#include <algorithm>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

bool FlagsDoRender::ligada(std::string_view id) const { return std::find(efetivas.begin(), efetivas.end(), id) != efetivas.end(); }

std::string semOsDetalhes(const ContextoDasFlags &contexto) { return contexto.detalhes ? std::string() : std::string("a análise não tem os detalhes"); }

const nlohmann::json *detalhesDasOpcoes(const nlohmann::json &opcoes, std::string_view arquivo) {
    const auto detalhes = opcoes.find("detalhes");
    if (detalhes == opcoes.end() || detalhes->is_null()) return nullptr;
    if (!detalhes->is_object()) {
        throw ErroDeEntrada(std::string(arquivo) + ": 'detalhes' precisa ser o objeto do detalhes.json da análise (Modelo 8), não " +
                            detalhes->dump() + ".");
    }
    return &*detalhes;
}

FlagsDoRender resolver(const nlohmann::json &opcoes, const Catalogo &catalogo, const ContextoDasFlags &contexto) {
    FlagsDoRender resolvidas;
    if (opcoes.contains("perfil")) {
        throw ErroDeEntrada("opcoes_render.json: 'perfil' saiu; o motor tem um perfil só, e as correções vão em 'flags'.");
    }
    std::vector<std::string> pedidas;
    if (opcoes.contains("flags")) {
        const auto &lista = opcoes.at("flags");
        if (!lista.is_array() || !std::ranges::all_of(lista, [](const nlohmann::json &item) { return item.is_string(); })) {
            throw ErroDeEntrada("opcoes_render.json: 'flags' precisa ser uma lista de identificadores, não " + lista.dump() + ".");
        }
        for (const auto &item : lista) {
            const auto id = item.get<std::string>();
            if (std::ranges::none_of(catalogo, [&](const DefinicaoDeFlag &definicao) { return definicao.id == id; })) {
                throw ErroDeEntrada("Flag desconhecida: " + id + ".");
            }
            pedidas.push_back(id);
        }
    }
    for (const auto &definicao : catalogo) {
        if (std::ranges::find(pedidas, definicao.id) == pedidas.end()) continue;
        const std::string motivo = definicao.motivoParaIgnorar ? definicao.motivoParaIgnorar(contexto) : std::string();
        if (motivo.empty()) {
            resolvidas.efetivas.push_back(definicao.id);
        } else {
            resolvidas.avisos.push_back("Flag " + definicao.id + " ignorada: " + motivo + ".");
        }
    }
    return resolvidas;
}

std::vector<std::string> avisosDosCamposDoFormato2(const nlohmann::json &plano, const Catalogo &catalogo, const FlagsDoRender &flags) {
    std::vector<std::string> avisos;
    if (!plano.is_object()) return avisos;
    const auto secoes = plano.find("secoes");
    const bool temSecoes = secoes != plano.end() && secoes->is_array();
    for (const auto &definicao : catalogo) {
        if ((definicao.camposDoPlano.empty() && definicao.camposDaRaiz.empty()) || flags.ligada(definicao.id)) continue;
        std::string caminhos;
        for (const auto &campo : definicao.camposDaRaiz) {  // tarefa 47.9
            const auto valor = plano.find(campo);
            if (valor != plano.end() && !valor->is_null()) caminhos += (caminhos.empty() ? "" : ", ") + campo;
        }
        for (std::size_t i = 0; temSecoes && i < secoes->size(); ++i) {
            const auto &secao = (*secoes)[i];
            if (!secao.is_object()) continue;
            for (const auto &campo : definicao.camposDoPlano) {
                const auto valor = secao.find(campo);
                if (valor == secao.end() || valor->is_null()) continue;
                caminhos += (caminhos.empty() ? "" : ", ") + std::string("secoes[") + std::to_string(i) + "]." + campo;
            }
        }
        if (!caminhos.empty()) avisos.push_back("Campos do formato 2 ignorados sem a flag " + definicao.id + ": " + caminhos + ".");
    }
    return avisos;
}

}  // namespace remix::flags
