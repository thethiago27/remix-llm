// F-BATERIA-PECAS (Frente 3): validação de `secoes[].bateria_pecas` e registro da flag no catálogo.
#include "render/flags/bateria_pecas.hpp"

#include <algorithm>
#include <string>

#include "comum/erros.hpp"
#include "render/renderizador.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

int indiceDaPeca(std::string_view nome) noexcept {
    for (int i = 0; i < 4; ++i) {
        if (NOMES_PECAS_BATERIA[static_cast<std::size_t>(i)] == nome) return i;
    }
    return -1;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (!contexto.entrada) return "sub-stems da bateria (Drum Splitter) não instalados";
    const bool algum = std::ranges::any_of(contexto.entrada->stems.bateriaPecas,
                                           [](const StemIdentificado &s) { return s.audio != nullptr; });
    if (!algum) return "sub-stems da bateria (Drum Splitter) não instalados";
    return {};
}

}  // namespace

std::vector<std::optional<BateriaPecasDaSecao>> lerBateriaPecas(const json &plano) {
    std::vector<std::optional<BateriaPecasDaSecao>> saida;
    if (!plano.is_object() || !plano.contains("secoes") || !plano.at("secoes").is_array()) return saida;
    const auto &secoes = plano.at("secoes");
    saida.reserve(secoes.size());
    for (std::size_t i = 0; i < secoes.size(); ++i) {
        const auto &secao = secoes[i];
        const std::string prefixo = "secoes[" + std::to_string(i) + "]";
        if (!secao.is_object() || !secao.contains("bateria_pecas") || secao.at("bateria_pecas").is_null()) {
            saida.emplace_back(std::nullopt);
            continue;
        }
        const auto &valor = secao.at("bateria_pecas");
        if (!valor.is_array() || valor.empty()) {
            throw ErroDeEntrada(prefixo + ": bateria_pecas deve ser uma lista não vazia, sem repetição, de kick, snare, toms e cymbals.");
        }
        BateriaPecasDaSecao lida;
        for (const auto &item : valor) {
            if (!item.is_string()) {
                throw ErroDeEntrada(prefixo + ": bateria_pecas deve ser uma lista não vazia, sem repetição, de kick, snare, toms e cymbals.");
            }
            const int idx = indiceDaPeca(item.get<std::string>());
            if (idx < 0 || lida.pecas[static_cast<std::size_t>(idx)]) {
                throw ErroDeEntrada(prefixo + ": bateria_pecas deve ser uma lista não vazia, sem repetição, de kick, snare, toms e cymbals.");
            }
            lida.pecas[static_cast<std::size_t>(idx)] = true;
        }
        saida.emplace_back(lida);
    }
    return saida;
}

void registrar_bateria_pecas(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_BATERIA_PECAS);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3, 5};
    flag.buses = {"bateria", "master"};
    flag.camposDoPlano = {"bateria_pecas"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
