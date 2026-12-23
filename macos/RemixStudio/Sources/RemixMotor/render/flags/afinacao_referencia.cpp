// F-AFINACAO-REFERENCIA (tarefa 36.15): o registro da flag e o desvio da síntese. Quem o aplica é a programação do baixo, dos sintes e dos chops
// (render/programacao_render.cpp), na segunda programação, a com as flags.
#include "render/flags/afinacao_referencia.hpp"

#include <cmath>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"

namespace remix::flags {
namespace {

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const auto cents = contexto.detalhes->find("afinacao_cents");
    if (cents == contexto.detalhes->end() || !cents->is_number()) return "os detalhes não têm a afinação de referência";
    return {};
}

}  // namespace

void registrar_afinacao_referencia(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_AFINACAO_REFERENCIA);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {2};
    flag.buses = {"baixo", "sintes", "chops", "master"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

double desvioDaAfinacao(const nlohmann::json &detalhes) {
    const auto cents = detalhes.find("afinacao_cents");
    if (cents == detalhes.end() || !cents->is_number()) throw ErroDeEntrada("detalhes.afinacao_cents precisa ser um número.");
    const double valor = cents->get<double>();
    if (!std::isfinite(valor) || std::abs(valor) > 50.0) throw ErroDeEntrada("detalhes.afinacao_cents fica entre -50 e 50 cents.");
    return std::abs(valor) >= calibraveis::AFINACAO_REFERENCIA_CENTS ? valor / 100.0 : 0.0;
}

}  // namespace remix::flags
