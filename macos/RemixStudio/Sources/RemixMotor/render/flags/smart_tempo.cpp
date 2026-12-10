// F-SMART-TEMPO: registro da flag e aplicação da grade refinada (Smart Tempo) sobre a análise do render.
#include "render/flags/smart_tempo.hpp"

#include <algorithm>
#include <string>
#include <vector>

#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

const json *smartTempoDosDetalhes(const json &detalhes) {
    const auto it = detalhes.find("smart_tempo");
    if (it == detalhes.end() || !it->is_object()) return nullptr;
    const auto ini = it->find("inicios_compasso_s");
    if (ini == it->end() || !ini->is_array() || ini->size() < 2) return nullptr;
    return &*it;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const json *st = smartTempoDosDetalhes(*contexto.detalhes);
    if (!st) return "os detalhes não têm smart_tempo";
    if (contexto.analise && st->at("inicios_compasso_s").size() != contexto.analise->iniciosCompasso.size()) {
        return "os detalhes são de outra análise";
    }
    return {};
}

}  // namespace

void registrar_smart_tempo(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SMART_TEMPO);
    flag.sintomas = {1};
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"};
    flag.alteraAnalise = true;
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

Analise aplicarSmartTempo(const Analise &analise, const json &detalhes) {
    const json *st = smartTempoDosDetalhes(detalhes);
    if (!st) throw ErroDeEntrada("detalhes: 'smart_tempo' precisa ter 'inicios_compasso_s'.");
    const auto &lista = st->at("inicios_compasso_s");
    if (lista.size() != analise.iniciosCompasso.size()) {
        throw ErroDeEntrada("detalhes.smart_tempo.inicios_compasso_s precisa ter exatamente o mesmo número de fronteiras da análise.");
    }
    Analise saida = analise;
    std::vector<double> inicios;
    inicios.reserve(lista.size());
    for (const auto &v : lista) {
        if (!v.is_number()) throw ErroDeEntrada("detalhes.smart_tempo.inicios_compasso_s precisa ser numérico.");
        inicios.push_back(v.get<double>());
    }
    for (std::size_t i = 0; i + 1 < inicios.size(); ++i) {
        if (!(inicios[i + 1] > inicios[i])) {
            throw ErroDeEntrada("detalhes.smart_tempo.inicios_compasso_s precisa ser estritamente crescente.");
        }
    }
    saida.iniciosCompasso = std::move(inicios);
    if (const auto bpmIt = st->find("bpm_ajustado"); bpmIt != st->end() && bpmIt->is_number() && bpmIt->get<double>() > 0.0) {
        saida.bpm = bpmIt->get<double>();
    }
    return saida;
}

}  // namespace remix::flags
