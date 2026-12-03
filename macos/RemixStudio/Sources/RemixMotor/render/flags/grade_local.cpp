// F-GRADE-LOCAL (tarefa 36.9): o registro da flag e a grade da análise por bloco. Quem usa a análise refinada é o rm_renderizar
// (ponte/render.cpp), no lugar da análise de sempre.
#include "render/flags/grade_local.hpp"

#include <algorithm>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

constexpr double ATRASO_MAXIMO_MS = 80.0;  // a faixa do atraso dos detalhes (m2b: de -80 a +80 ms)

const json *blocosDaGrade(const json &detalhes) {
    const auto grade = detalhes.find("grade");
    if (grade == detalhes.end() || !grade->is_object()) return nullptr;
    const auto blocos = grade->find("blocos");
    if (blocos == grade->end() || !blocos->is_array() || blocos->empty()) return nullptr;
    return &*blocos;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const json *blocos = blocosDaGrade(*contexto.detalhes);
    if (!blocos) return "os detalhes não têm os blocos da grade";
    if (contexto.analise) {
        const auto &ultimo = blocos->back();
        const auto compassos = ultimo.is_object() ? ultimo.find("compassos") : ultimo.end();
        const bool fecha = ultimo.is_object() && compassos != ultimo.end() && compassos->is_array() && compassos->size() == 2 &&
                           (*compassos)[1].is_number_integer() && (*compassos)[1].get<int>() == contexto.analise->nCompassos() - 1;
        if (!fecha) return "os detalhes são de outra análise";
    }
    return {};
}

}  // namespace

void registrar_grade_local(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_GRADE_LOCAL);
    flag.sintomas = {1};
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"};
    flag.alteraAnalise = true;
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

GradeLocal gradeLocal(const Analise &analise, const json &detalhes) {
    const json *blocos = blocosDaGrade(detalhes);
    if (!blocos) throw ErroDeEntrada("detalhes: 'grade.blocos' precisa ser a lista dos blocos da grade (Modelo 8).");
    const int n = analise.nCompassos();
    GradeLocal saida{analise, {}};
    int esperado = 0;  // os blocos cobrem os compassos em ordem, sem buraco
    for (std::size_t i = 0; i < blocos->size(); ++i) {
        const json &b = (*blocos)[i];
        const std::string onde = "detalhes.grade.blocos[" + std::to_string(i) + "]";
        const auto numero = [&](const char *campo) {
            const auto v = b.is_object() ? b.find(campo) : b.end();
            if (!b.is_object() || v == b.end() || !v->is_number()) throw ErroDeEntrada(onde + " precisa de '" + campo + "' numérico.");
            return v->get<double>();
        };
        const auto compassos = b.is_object() ? b.find("compassos") : b.end();
        if (!b.is_object() || compassos == b.end() || !compassos->is_array() || compassos->size() != 2 || !(*compassos)[0].is_number_integer() ||
            !(*compassos)[1].is_number_integer()) {
            throw ErroDeEntrada(onde + ".compassos precisa ser [primeiro, último].");
        }
        FaseDoBloco fase;
        fase.primeiro = (*compassos)[0].get<int>();
        fase.ultimo = (*compassos)[1].get<int>();
        if (fase.primeiro != esperado || fase.ultimo < fase.primeiro || fase.ultimo >= n) {
            throw ErroDeEntrada(onde + ": os blocos precisam cobrir os " + std::to_string(n) + " compassos da análise, em ordem.");
        }
        esperado = fase.ultimo + 1;
        fase.contraste = numero("contraste");
        fase.atrasoMs = numero("atraso_ms");
        saida.fases.push_back(fase);
    }
    if (esperado != n) throw ErroDeEntrada("detalhes.grade.blocos: os blocos param no compasso " + std::to_string(esperado) + " de " + std::to_string(n) + ".");

    // a reta dos atrasos dos blocos travados, pelo compasso do meio de cada um
    double sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    int travados = 0;
    for (const auto &f : saida.fases) {
        if (f.contraste < calibraveis::GRADE_LOCAL_CONTRASTE_MIN) continue;
        const double x = 0.5 * (f.primeiro + f.ultimo);
        sx += x;
        sy += f.atrasoMs;
        sxx += x * x;
        sxy += x * f.atrasoMs;
        ++travados;
    }
    const double denominador = travados * sxx - sx * sx;
    const double inclinacao = travados >= 2 && denominador > 0.0 ? (travados * sxy - sx * sy) / denominador : 0.0;
    const double intercepto = travados > 0 ? (sy - inclinacao * sx) / travados : 0.0;
    for (auto &f : saida.fases) {
        if (travados == 0) {
            f.atrasoMs = 0.0;
            f.origem = "sem trava";
        } else if (f.contraste >= calibraveis::GRADE_LOCAL_CONTRASTE_MIN) {
            f.origem = "medida";
        } else {
            f.atrasoMs = std::clamp(intercepto + inclinacao * 0.5 * (f.primeiro + f.ultimo), -ATRASO_MAXIMO_MS, ATRASO_MAXIMO_MS);
            f.origem = "reta";
        }
    }

    // cada início anda a fase do bloco dele, e o fim do último compasso anda a do último bloco; nada sai de [0, duração]
    auto &inicios = saida.analise.iniciosCompasso;
    for (const auto &f : saida.fases) {
        for (int k = f.primeiro; k <= f.ultimo; ++k) inicios[static_cast<std::size_t>(k)] += f.atrasoMs / 1000.0;
    }
    inicios[static_cast<std::size_t>(n)] += saida.fases.back().atrasoMs / 1000.0;
    const double fim = std::max(analise.duracao, analise.iniciosCompasso.back());
    for (double &t : inicios) t = std::clamp(t, 0.0, fim);
    for (int k = 0; k < n; ++k) {
        if (!(inicios[static_cast<std::size_t>(k) + 1] > inicios[static_cast<std::size_t>(k)])) {
            throw ErroDeEntrada("F-GRADE-LOCAL: a grade refinada deixou o compasso " + std::to_string(k) + " sem duração.");
        }
    }
    return saida;
}

}  // namespace remix::flags
