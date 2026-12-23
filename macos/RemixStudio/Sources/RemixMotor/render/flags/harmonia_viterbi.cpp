// F-HARMONIA-VITERBI (tarefa 47.4): o registro da flag e a leitura dos acordes de meio compasso. Quem os toca é a programação dos sintes e do
// baixo (render/programacao.cpp, `resolverNotasCamada` e `resolverNotaBaixo`) e a exportação MIDI.
#include "render/flags/harmonia_viterbi.hpp"

#include <string>

#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

const json *listaDosAcordes(const json &detalhes) {
    const auto harmonia = detalhes.find("harmonia_viterbi");
    if (harmonia == detalhes.end() || !harmonia->is_object()) return nullptr;
    const auto lista = harmonia->find("acordes_meio_compasso");
    if (lista == harmonia->end() || !lista->is_array() || lista->empty()) return nullptr;
    return &*lista;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const json *lista = listaDosAcordes(*contexto.detalhes);
    if (!lista) return "os detalhes não têm a harmonia de Viterbi";
    if (contexto.analise && static_cast<int>(lista->size()) != 2 * contexto.analise->nCompassos()) return "os detalhes são de outra análise";
    return {};
}

}  // namespace

void registrar_harmonia_viterbi(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_HARMONIA_VITERBI);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {2};
    // os acordes mudam os sintes e o baixo; os chops seguem a escala do tom, sem acorde, e não mudam
    flag.buses = {"baixo", "sintes", "midi", "master"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

std::vector<Acorde> acordesDeMeioCompasso(const Analise &analise, const json &detalhes) {
    const json *lista = listaDosAcordes(detalhes);
    if (!lista) throw ErroDeEntrada("detalhes: 'harmonia_viterbi.acordes_meio_compasso' precisa ser a lista dos acordes de meio compasso.");
    if (static_cast<int>(lista->size()) != 2 * analise.nCompassos()) {
        throw ErroDeEntrada("detalhes.harmonia_viterbi.acordes_meio_compasso tem " + std::to_string(lista->size()) + " acordes; a análise pede " +
                            std::to_string(2 * analise.nCompassos()) + " (dois por compasso).");
    }
    std::vector<Acorde> acordes;
    acordes.reserve(lista->size());
    for (std::size_t i = 0; i < lista->size(); ++i) {
        const json &e = (*lista)[i];
        const std::string onde = "detalhes.harmonia_viterbi.acordes_meio_compasso[" + std::to_string(i) + "]";
        const auto tonica = e.is_object() ? e.find("tonica") : e.end();
        const auto qualidade = e.is_object() ? e.find("qualidade") : e.end();
        const bool ok = e.is_object() && tonica != e.end() && tonica->is_number_integer() && qualidade != e.end() && qualidade->is_string();
        const int t = ok ? tonica->get<int>() : -2;
        const std::string q = ok ? qualidade->get<std::string>() : "?";
        const bool semHarmonia = t == -1 && q.empty();
        const bool comHarmonia = t >= 0 && t <= 11 && (q == "maior" || q == "menor");
        if (!semHarmonia && !comHarmonia) {
            throw ErroDeEntrada(onde + " precisa de 'tonica' de 0 a 11 com 'qualidade' maior ou menor, ou de tônica -1 com qualidade \"\" (sem harmonia).");
        }
        acordes.push_back({t, semHarmonia ? QualidadeDoAcorde::indefinida : (q == "maior" ? QualidadeDoAcorde::maior : QualidadeDoAcorde::menor)});
    }
    return acordes;
}

}  // namespace remix::flags
