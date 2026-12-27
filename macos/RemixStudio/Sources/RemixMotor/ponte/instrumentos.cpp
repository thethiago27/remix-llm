// ABI 17: os instrumentistas (instrumentos/tocador), chamados com as notas que o Swift compôs.
#include <cmath>
#include <memory>
#include <string>

#include "comum/erros.hpp"
#include "instrumentos/tocador.hpp"
#include "ponte/protecao.hpp"
#include "ponte/tipos.hpp"
#include "terceiros/nlohmann/json.hpp"

using json = nlohmann::json;
using remix::ErroDeEntrada;

namespace {

remix::instrumentos::CurvaDeControle lerCurva(const json &opcoes, const char *nome) {
    std::vector<std::pair<double, double>> pontos;
    if (opcoes.contains(nome)) {
        for (const auto &p : opcoes.at(nome)) {
            pontos.emplace_back(p.at(0).get<double>(), std::clamp(p.at(1).get<double>(), 0.0, 1.0));
            if (!std::isfinite(pontos.back().first) || (pontos.size() > 1 && pontos.back().first < pontos[pontos.size() - 2].first)) {
                throw ErroDeEntrada(std::string("rm_tocar_instrumento: a curva '") + nome + "' está fora de ordem.");
            }
        }
    }
    return remix::instrumentos::CurvaDeControle(std::move(pontos));
}

remix::instrumentos::Macros lerMacros(const json &objeto) {
    std::map<std::string, double, std::less<>> valores;
    for (const auto &[nome, valor] : objeto.items()) {
        if (valor.is_number()) valores.emplace(nome, valor.get<double>());
    }
    return remix::instrumentos::Macros(std::move(valores));
}

}  // namespace

extern "C" RMStatus rm_tocar_instrumento(RMJob *job, const RMNotaDoInstrumento *notas, int32_t num_notas, const char *opcoes_json, RMAudio **saida,
                                         RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&] {
        if (!saida || !opcoes_json || num_notas < 0 || (num_notas > 0 && !notas)) throw ErroDeEntrada("rm_tocar_instrumento: argumento ausente.");
        remix::instrumentos::Pedido pedido;
        try {
            const json j = json::parse(opcoes_json);
            pedido.tipo = j.at("tipo").get<std::string>();
            pedido.timbre = j.at("timbre").get<std::string>();
            pedido.fim = j.at("fim_s").get<double>();
            pedido.cauda = j.value("cauda_s", 1.0);
            pedido.semente = j.value("semente", std::uint64_t{0});
            if (j.contains("macros")) pedido.macros = lerMacros(j.at("macros"));
            if (j.contains("pecas")) {
                for (const auto &peca : j.at("pecas")) pedido.pecas.push_back(lerMacros(peca));
            }
            pedido.expressao = lerCurva(j, "expressao");
            pedido.brilho = lerCurva(j, "brilho");
            pedido.pedal = lerCurva(j, "pedal");
        } catch (const json::exception &e) {
            throw ErroDeEntrada(std::string("rm_tocar_instrumento: opcoes_json inválido: ") + e.what());
        }
        // uma hora de música é bem mais que qualquer seção; acima disso, o pedido está errado
        if (!std::isfinite(pedido.fim) || pedido.fim < 0.0 || pedido.fim > 3600.0 || !std::isfinite(pedido.cauda) || pedido.cauda < 0.0 || pedido.cauda > 30.0) {
            throw ErroDeEntrada("rm_tocar_instrumento: duração inválida.");
        }
        pedido.cancelamento = job ? &job->cancelamento : nullptr;
        pedido.notas.reserve(static_cast<std::size_t>(num_notas));
        for (int32_t i = 0; i < num_notas; ++i) {
            const auto &n = notas[i];
            const bool ruim = !std::isfinite(n.inicio_s) || n.inicio_s < 0.0 || !std::isfinite(n.duracao_s) || n.duracao_s <= 0.0 || !std::isfinite(n.forca) ||
                              n.altura < 0 || n.altura > 127 || n.articulacao < 0 || n.articulacao > 4 || n.peca < -1 ||
                              n.peca >= static_cast<int32_t>(pedido.pecas.size()) || (i > 0 && n.inicio_s < notas[i - 1].inicio_s);
            if (ruim) throw ErroDeEntrada("rm_tocar_instrumento: a nota " + std::to_string(i) + " é inválida.");
            pedido.notas.push_back({n.inicio_s, n.duracao_s, n.altura, std::clamp(n.forca, 0.0, 1.0),
                                    static_cast<remix::instrumentos::Articulacao>(n.articulacao), n.peca});
        }
        auto audio = std::make_unique<RMAudio>(remix::instrumentos::tocar(pedido));
        audio->selado = true;
        *saida = audio.release();
    });
}
