// F-TOM-CONFIANCA (tarefa 36.13): o registro da flag e a escala dos graus pelas classes presentes. Quem a usa é a programação do baixo, dos
// sintes e dos chops (render/programacao_render.cpp) e a exportação MIDI.
#include "render/flags/tom_confianca.hpp"

#include <algorithm>
#include <optional>
#include <set>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

int classe(int x) { return ((x % 12) + 12) % 12; }

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const auto tom = contexto.detalhes->find("tom");
    if (tom == contexto.detalhes->end() || !tom->is_object()) return "os detalhes não têm o tom";
    return {};
}

// As classes de uma lista de inteiros de 0 a 11 (as classes fortes); nula conta como vazia.
std::set<int> classes(const json &tom, const char *campo) {
    std::set<int> saida;
    const auto lista = tom.find(campo);
    if (lista == tom.end() || lista->is_null()) return saida;
    if (!lista->is_array()) throw ErroDeEntrada(std::string("detalhes.tom.") + campo + " precisa ser uma lista de classes.");
    for (const auto &c : *lista) {
        if (!c.is_number_integer() || c.get<int>() < 0 || c.get<int>() > 11) {
            throw ErroDeEntrada(std::string("detalhes.tom.") + campo + " aceita só classes de 0 a 11, não " + c.dump() + ".");
        }
        saida.insert(c.get<int>());
    }
    return saida;
}

Tonalidade candidato(const json &item, std::size_t i) {
    const std::string onde = "detalhes.tom.candidatos[" + std::to_string(i) + "]";
    if (!item.is_object() || !item.contains("tonica") || !item.at("tonica").is_number_integer() || !item.contains("modo") || !item.at("modo").is_string()) {
        throw ErroDeEntrada(onde + " precisa de 'tonica' inteira e 'modo'.");
    }
    const auto modo = item.at("modo").get<std::string>();
    if (modo != "maior" && modo != "menor") throw ErroDeEntrada(onde + ".modo aceita \"maior\" ou \"menor\".");
    return Tonalidade{classe(item.at("tonica").get<int>()), modo == "maior" ? Modo::maior : Modo::menor};
}

}  // namespace

void registrar_tom_confianca(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_TOM_CONFIANCA);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {2};
    flag.buses = {"chops", "sintes", "baixo", "midi", "master"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

Escala escalaComConfianca(const Tonalidade &tom, const json &detalhes) {
    Escala escala = escalaDoModo(tom.modo);
    const auto t = detalhes.find("tom");
    if (t == detalhes.end() || !t->is_object()) throw ErroDeEntrada("detalhes: falta o objeto 'tom' (Modelo 8).");
    const auto margem = t->find("margem");
    if (margem == t->end() || !margem->is_number()) throw ErroDeEntrada("detalhes.tom.margem precisa ser um número.");
    if (margem->get<double>() >= calibraveis::TOM_MARGEM) return escala;  // o tom tem evidência: os graus de sempre
    const auto lista = t->find("candidatos");
    if (lista == t->end() || !lista->is_array()) throw ErroDeEntrada("detalhes.tom.candidatos precisa ser uma lista.");
    std::set<int> presentes = classes(*t, "classes_fortes_harmonia");
    presentes.merge(classes(*t, "classes_fortes_voz"));
    const int tonica = classe(tom.tonica);
    // o rival: o melhor candidato que não é o tom em uso, com os intervalos dele a partir da tônica em uso, em ordem (o grau i dele é o i-ésimo);
    // sem rival, os graus de sempre
    std::optional<Escala> doRival;
    for (std::size_t i = 0; i < lista->size(); ++i) {
        const Tonalidade c = candidato((*lista)[i], i);
        if (c.tonica == tonica && c.modo == tom.modo) continue;
        Escala rival{};
        const Escala &intervalos = escalaDoModo(c.modo);
        for (std::size_t g = 0; g < rival.size(); ++g) rival[g] = classe(c.tonica + intervalos[g] - tonica);
        std::ranges::sort(rival);
        doRival = rival;
        break;
    }
    if (!doRival) return escala;
    std::set<int> daEscala;
    for (int intervalo : escala) daEscala.insert(classe(tonica + intervalo));
    for (std::size_t grau = 1; grau < escala.size(); ++grau) {  // a tônica (o grau 1) fica
        const int atual = classe(tonica + escala[grau]);
        const int passo = (*doRival)[grau] - escala[grau];
        const int doMesmoGrau = classe(tonica + (*doRival)[grau]);
        if (presentes.contains(atual) || (passo != 1 && passo != -1) || !presentes.contains(doMesmoGrau) || daEscala.contains(doMesmoGrau)) continue;
        daEscala.erase(atual);
        daEscala.insert(doMesmoGrau);
        escala[grau] = (*doRival)[grau];
    }
    return escala;
}

}  // namespace remix::flags
