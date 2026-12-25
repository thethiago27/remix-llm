// F-SONS-DO-CATALOGO (Catálogo de Sons, ABI 9): validação de `secoes[].loops` e registro da flag no catálogo.
#include "render/flags/sons_do_catalogo.hpp"

#include <cmath>
#include <unordered_set>

#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

bool ehNumeroFinito(const json &v) noexcept {
    if (!v.is_number()) return false;
    const double d = v.get<double>();
    return std::isfinite(d);
}

}  // namespace

std::optional<PapelDoLoop> parsearPapelDoLoop(std::string_view texto) noexcept {
    if (texto == "percussao") return PapelDoLoop::percussao;
    if (texto == "bateria") return PapelDoLoop::bateria;
    if (texto == "baixo") return PapelDoLoop::baixo;
    if (texto == "harmonico") return PapelDoLoop::harmonico;
    if (texto == "textura") return PapelDoLoop::textura;
    return std::nullopt;
}

std::string_view nomeDoPapelDoLoop(PapelDoLoop papel) noexcept {
    switch (papel) {
    case PapelDoLoop::percussao: return "percussao";
    case PapelDoLoop::bateria: return "bateria";
    case PapelDoLoop::baixo: return "baixo";
    case PapelDoLoop::harmonico: return "harmonico";
    case PapelDoLoop::textura: return "textura";
    }
    return "textura";
}

std::vector<LoopsDaSecao> lerLoopsDoPlano(const json &plano, const std::unordered_map<std::string, PapelDoLoop> &tabelaIDs) {
    std::vector<LoopsDaSecao> saida;
    if (!plano.is_object() || !plano.contains("secoes") || !plano.at("secoes").is_array()) return saida;
    const auto &secoes = plano.at("secoes");
    saida.reserve(secoes.size());
    for (std::size_t i = 0; i < secoes.size(); ++i) {
        LoopsDaSecao daSecao;
        const auto &secao = secoes[i];
        const std::string prefixo = "secoes[" + std::to_string(i) + "]";
        if (!secao.is_object() || !secao.contains("loops") || secao.at("loops").is_null()) {
            saida.push_back(std::move(daSecao));
            continue;
        }
        const auto &lista = secao.at("loops");
        if (!lista.is_array() || lista.size() > 3) {
            throw ErroDeEntrada(prefixo + ".loops: deve ser uma lista com até 3 itens {id, volume?, papel?}.");
        }
        std::unordered_set<std::string> vistos;
        for (std::size_t j = 0; j < lista.size(); ++j) {
            const std::string caminho = prefixo + ".loops[" + std::to_string(j) + "]";
            const auto &item = lista[j];
            if (!item.is_object()) {
                throw ErroDeEntrada(caminho + ": deve ser um objeto {id, volume?, papel?}.");
            }
            if (!item.contains("id") || !item.at("id").is_string() || item.at("id").get<std::string>().empty()) {
                throw ErroDeEntrada(caminho + ".id: deve ser um texto não vazio.");
            }
            const std::string id = item.at("id").get<std::string>();
            if (!vistos.insert(id).second) {
                throw ErroDeEntrada(caminho + ".id: loop repetido na seção ('" + id + "').");
            }
            if (tabelaIDs.find(id) == tabelaIDs.end()) {
                throw ErroDeEntrada(caminho + ".id: loop '" + id + "' não está na tabela de loops.");
            }
            double volume = 1.0;
            if (item.contains("volume") && !item.at("volume").is_null()) {
                if (!ehNumeroFinito(item.at("volume"))) {
                    throw ErroDeEntrada(caminho + ".volume: deve ser um número entre 0.2 e 1.5.");
                }
                volume = item.at("volume").get<double>();
                if (volume < 0.2 || volume > 1.5) {
                    throw ErroDeEntrada(caminho + ".volume: deve ser um número entre 0.2 e 1.5.");
                }
            }
            std::optional<PapelDoLoop> papel;
            if (item.contains("papel") && !item.at("papel").is_null()) {
                if (!item.at("papel").is_string()) {
                    throw ErroDeEntrada(caminho + ".papel: deve ser um de percussao, bateria, baixo, harmonico, textura.");
                }
                papel = parsearPapelDoLoop(item.at("papel").get<std::string>());
                if (!papel) {
                    throw ErroDeEntrada(caminho + ".papel: deve ser um de percussao, bateria, baixo, harmonico, textura.");
                }
            }
            daSecao.itens.push_back(LoopCitadoNaSecao{id, volume, papel});
        }
        saida.push_back(std::move(daSecao));
    }
    return saida;
}

void registrar_sons_do_catalogo(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SONS_DO_CATALOGO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5};
    flag.buses = {"bateria", "baixo", "sintes", "master"};
    flag.camposDoPlano = {"loops"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
