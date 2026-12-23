// F-BAIXO-ROBUSTO (tarefa 36.11): o registro da flag e as notas do baixo com o segundo estimador. Quem toca as notas é a programação do baixo
// (render/programacao_render.cpp) e a exportação MIDI, pela análise com as notas corrigidas.
#include "render/flags/baixo_robusto.hpp"

#include <algorithm>
#include <array>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

// A classe dos harmônicos de uma fundamental, a partir dela: 1, 2 e 4 na mesma classe, 3 e 6 na quinta, 5 na terça maior.
constexpr std::array<int, 3> HARMONICOS = {0, 7, 4};

int classe(int x) { return ((x % 12) + 12) % 12; }

const json *listaDoBaixo(const ContextoDasFlags &contexto) {
    if (!contexto.detalhes) return nullptr;
    const auto lista = contexto.detalhes->find("baixo");
    if (lista == contexto.detalhes->end() || !lista->is_array() || lista->empty()) return nullptr;
    return &*lista;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const json *lista = listaDoBaixo(contexto);
    if (!lista) return "os detalhes não têm o baixo do segundo estimador";
    if (contexto.analise && static_cast<int>(lista->size()) != contexto.analise->nCompassos()) return "os detalhes são de outra análise";
    return {};
}

}  // namespace

void registrar_baixo_robusto(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_BAIXO_ROBUSTO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {2};
    flag.buses = {"baixo", "midi", "master"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

std::vector<int> notasDoBaixoRobustas(const Analise &analise, const Tonalidade &tom, const json &detalhes) {
    const auto lista = detalhes.find("baixo");
    if (lista == detalhes.end() || !lista->is_array()) throw ErroDeEntrada("detalhes: 'baixo' precisa ser a lista do segundo estimador (Modelo 8).");
    std::vector<int> notas = analise.notasBaixo;
    const int tonica = classe(tom.tonica), quinta = classe(tom.tonica + 7);
    for (std::size_t i = 0; i < lista->size(); ++i) {
        const json &e = (*lista)[i];
        const std::string onde = "detalhes.baixo[" + std::to_string(i) + "]";
        const auto inteiro = [&](const char *campo) {
            const auto v = e.is_object() ? e.find(campo) : e.end();
            if (!e.is_object() || v == e.end() || !v->is_number_integer()) throw ErroDeEntrada(onde + " precisa de '" + campo + "' inteiro.");
            return v->get<int>();
        };
        const int k = inteiro("compasso");
        const int alternativo = inteiro("alternativo");
        if (k < 0 || k >= static_cast<int>(notas.size())) throw ErroDeEntrada(onde + ": o compasso " + std::to_string(k) + " está fora da análise.");
        const int daAnalise = analise.notasBaixo[static_cast<std::size_t>(k)];
        if (inteiro("analise") != daAnalise) throw ErroDeEntrada(onde + ": a nota da análise não é a desta análise; os detalhes são de outra.");
        const auto confianca = e.find("confianca");
        if (daAnalise < 0 || confianca == e.end() || !confianca->is_number()) continue;  // sem nota ou sem medida: fica como está
        if (confianca->get<double>() >= calibraveis::BAIXO_CONFIANCA_MIN) continue;
        int &nota = notas[static_cast<std::size_t>(k)];
        if (alternativo >= 0 && std::ranges::any_of(HARMONICOS, [&](int h) { return classe(alternativo + h) == daAnalise; })) {
            nota = classe(alternativo);  // a nota da análise é um harmônico dele: o baixo toca a fundamental
        } else if (alternativo == tonica || alternativo == quinta) {
            nota = alternativo;
        } else if (daAnalise != tonica && daAnalise != quinta) {
            nota = tonica;
        }
    }
    return notas;
}

}  // namespace remix::flags
