// F-SONS-DO-CATALOGO (Catálogo de Sons, ABI 9): validação de `secoes[].loops` e registro da flag no catálogo.
#include "render/flags/sons_do_catalogo.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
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
        if (!lista.is_array() || lista.size() > MAXIMO_DE_LOOPS_POR_SECAO) {
            throw ErroDeEntrada(prefixo + ".loops: deve ser uma lista com até " + std::to_string(MAXIMO_DE_LOOPS_POR_SECAO) +
                                " itens {id, volume?, papel?, entra?, sai?}.");
        }
        const int compassos = secao.contains("compassos") && secao.at("compassos").is_number_integer() ? secao.at("compassos").get<int>() : 0;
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
            const auto compassoDaSecao = [&](const char *chave, int padrao, int minimo) {
                if (!item.contains(chave) || item.at(chave).is_null()) return padrao;
                if (!item.at(chave).is_number_integer() || item.at(chave).get<std::int64_t>() < minimo || item.at(chave).get<std::int64_t>() > compassos) {
                    throw ErroDeEntrada(caminho + "." + chave + ": deve ser um inteiro de " + std::to_string(minimo) + " a " + std::to_string(compassos) +
                                        ", um compasso da seção.");
                }
                return item.at(chave).get<int>();
            };
            const int entra = compassoDaSecao("entra", 1, 1);
            const int sai = compassoDaSecao("sai", compassos, entra);
            // o mesmo loop pode voltar na seção, desde que não toque por cima dele mesmo
            const bool cruza = std::ranges::any_of(daSecao.itens, [&](const LoopCitadoNaSecao &o) { return o.id == id && o.entra <= sai && entra <= o.sai; });
            if (cruza) throw ErroDeEntrada(caminho + ".id: loop repetido nos mesmos compassos da seção ('" + id + "').");
            daSecao.itens.push_back(LoopCitadoNaSecao{id, volume, papel, entra, sai});
        }
        saida.push_back(std::move(daSecao));
    }
    return saida;
}

std::vector<std::vector<BatidaCitadaNaSecao>> lerBatidasDoPlano(const json &plano, const std::unordered_set<std::string> &ids) {
    std::vector<std::vector<BatidaCitadaNaSecao>> saida;
    if (!plano.is_object() || !plano.contains("secoes") || !plano.at("secoes").is_array()) return saida;
    const auto &secoes = plano.at("secoes");
    saida.resize(secoes.size());
    for (std::size_t i = 0; i < secoes.size(); ++i) {
        const auto &secao = secoes[i];
        if (!secao.is_object() || !secao.contains("batidas") || secao.at("batidas").is_null()) continue;
        const std::string prefixo = "secoes[" + std::to_string(i) + "].batidas";
        const auto &lista = secao.at("batidas");
        if (!lista.is_array() || lista.size() > 8) {
            throw ErroDeEntrada(prefixo + ": deve ser uma lista com até 8 itens {id, compasso, tempo?, volume?}.");
        }
        const int compassos = secao.contains("compassos") && secao.at("compassos").is_number_integer() ? secao.at("compassos").get<int>() : 0;
        for (std::size_t j = 0; j < lista.size(); ++j) {
            const std::string caminho = prefixo + "[" + std::to_string(j) + "]";
            const auto &item = lista[j];
            if (!item.is_object() || !item.contains("id") || !item.at("id").is_string()) {
                throw ErroDeEntrada(caminho + ".id: deve ser um texto não vazio.");
            }
            BatidaCitadaNaSecao batida;
            batida.id = item.at("id").get<std::string>();
            if (!ids.contains(batida.id)) throw ErroDeEntrada(caminho + ".id: a batida '" + batida.id + "' não está na tabela de sons.");
            if (!item.contains("compasso") || !item.at("compasso").is_number_integer() || item.at("compasso").get<std::int64_t>() < 1 ||
                item.at("compasso").get<std::int64_t>() > compassos) {
                throw ErroDeEntrada(caminho + ".compasso: deve ser um inteiro de 1 ao número de compassos da seção.");
            }
            batida.compasso = item.at("compasso").get<int>();
            const auto numero = [&](const char *chave, double padrao, double minimo, double maximo, const char *mensagem) {
                if (!item.contains(chave) || item.at(chave).is_null()) return padrao;
                if (!ehNumeroFinito(item.at(chave))) throw ErroDeEntrada(caminho + mensagem);
                const double v = item.at(chave).get<double>();
                if (v < minimo || v > maximo) throw ErroDeEntrada(caminho + mensagem);
                return v;
            };
            batida.tempo = numero("tempo", 1.0, 1.0, 4.99, ".tempo: deve ser um número entre 1 e 4.99.");
            batida.volume = numero("volume", 1.0, 0.2, 1.5, ".volume: deve ser um número entre 0.2 e 1.5.");
            saida[i].push_back(std::move(batida));
        }
    }
    return saida;
}

void registrar_sons_do_catalogo(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SONS_DO_CATALOGO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5};
    flag.buses = {"bateria", "baixo", "sintes", "master"};
    flag.camposDoPlano = {"loops", "batidas"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
