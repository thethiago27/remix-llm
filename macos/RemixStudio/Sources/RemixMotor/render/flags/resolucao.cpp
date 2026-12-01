// As flags de um render, resolvidas contra o catálogo (Modelo 7, Error Scenario 21, tarefa 33.1; perfil único desde a R9).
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

}  // namespace remix::flags
