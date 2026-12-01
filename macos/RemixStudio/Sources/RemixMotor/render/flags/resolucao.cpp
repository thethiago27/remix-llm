// O perfil e as flags de um render, resolvidos contra o catálogo (Modelo 7, Error Scenario 21, tarefa 33.1).
#include <algorithm>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

bool FlagsDoRender::ligada(std::string_view id) const { return std::find(efetivas.begin(), efetivas.end(), id) != efetivas.end(); }

FlagsDoRender resolver(const nlohmann::json &opcoes, const Catalogo &catalogo, const ContextoDasFlags &contexto) {
    FlagsDoRender resolvidas;
    if (opcoes.contains("perfil")) {
        const auto &perfil = opcoes.at("perfil");
        if (!perfil.is_string() || (perfil.get<std::string>() != "v1" && perfil.get<std::string>() != "v2")) {
            throw ErroDeEntrada("opcoes_render.json: 'perfil' aceita \"v1\" ou \"v2\", não " + perfil.dump() + ".");
        }
        resolvidas.perfil = perfil.get<std::string>();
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
    if (resolvidas.perfil == "v1") return resolvidas;  // Propriedade 27: no v1 nenhum desvio roda, com qualquer lista de flags do catálogo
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

}  // namespace remix::flags
