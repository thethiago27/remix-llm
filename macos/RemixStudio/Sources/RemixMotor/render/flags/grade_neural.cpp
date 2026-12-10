// F-GRADE-NEURAL (tarefa 47.8): o registro da flag, a precedência sobre a F-GRADE-LOCAL e a F-SMART-TEMPO e a análise com a grade neural. Quem usa a análise
// é o rm_renderizar (ponte/render.cpp), no lugar da análise de sempre.
#include "render/flags/grade_neural.hpp"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <string>

#include "comum/erros.hpp"
#include "render/flags/grade_local.hpp"
#include "render/flags/smart_tempo.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

const json *gradeDosDetalhes(const json &detalhes) {
    const auto grade = detalhes.find("grade_neural");
    return grade == detalhes.end() || !grade->is_object() ? nullptr : &*grade;
}

// 0,45: a confiança no aviso, com a vírgula do português
std::string comVirgula(double valor) {
    char texto[32];
    std::snprintf(texto, sizeof texto, "%.2f", valor);
    std::string s = texto;
    std::replace(s.begin(), s.end(), '.', ',');
    return s;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    const json *grade = gradeDosDetalhes(*contexto.detalhes);
    if (!grade) return "pesos do modelo de grade não instalados";
    const auto inicios = grade->find("inicios_compasso_s");
    if (contexto.analise && inicios != grade->end() && inicios->is_array() && inicios->size() != contexto.analise->iniciosCompasso.size()) {
        return "os detalhes são de outra análise";
    }
    const auto confianca = grade->find("confianca_downbeat");
    if (confianca != grade->end() && confianca->is_number() && confianca->get<double>() < CONFIANCA_MINIMA_DA_GRADE_NEURAL) {
        return "a confiança do tempo 1 da grade neural (" + comVirgula(confianca->get<double>()) + ") fica abaixo de " +
               comVirgula(CONFIANCA_MINIMA_DA_GRADE_NEURAL);
    }
    return {};
}

}  // namespace

void registrar_grade_neural(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_GRADE_NEURAL);
    flag.sintomas = {1};
    // os mesmos da F-GRADE-LOCAL: a grade da fonte corta a voz, a bateria original, a harmonia e os chops, e os ganhos que saem deles mudam
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"};
    flag.alteraAnalise = true;
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

void darPrecedenciaAGradeNeural(FlagsDoRender &flags) {
    if (!flags.ligada(F_GRADE_NEURAL)) return;
    // as três trocam os inícios dos compassos do render; a F-SMART-TEMPO troca também o BPM, que sem os inícios dela não combina com os da neural
    for (const auto outra : {F_GRADE_LOCAL, F_SMART_TEMPO}) {
        if (!flags.ligada(outra)) continue;
        std::erase(flags.efetivas, std::string(outra));
        flags.avisos.push_back("Flag " + std::string(outra) + " ignorada: a " + std::string(F_GRADE_NEURAL) + " tem precedência sobre ela.");
    }
}

GradeNeural gradeNeural(const Analise &analise, const json &detalhes) {
    const json *grade = gradeDosDetalhes(detalhes);
    if (!grade) throw ErroDeEntrada("detalhes: 'grade_neural' precisa ser o objeto da grade do modelo de beat e downbeat.");
    const std::size_t esperados = analise.iniciosCompasso.size();
    const auto inicios = grade->find("inicios_compasso_s");
    const double fim = std::max(analise.duracao, analise.iniciosCompasso.back());
    const std::string formato = "detalhes.grade_neural.inicios_compasso_s precisa ser a lista dos " + std::to_string(esperados) +
                                " inícios dos compassos, em segundos, crescentes e dentro da música";
    if (inicios == grade->end() || !inicios->is_array() || inicios->size() != esperados) throw ErroDeEntrada(formato + ".");
    GradeNeural saida{analise, grade->value("modelo", std::string()), 0, 0.0};
    for (std::size_t k = 0; k < esperados; ++k) {
        const json &t = (*inicios)[k];
        if (!t.is_number() || !std::isfinite(t.get<double>()) || t.get<double>() < 0.0 || t.get<double>() > fim + 1e-9 ||
            (k > 0 && !(t.get<double>() > saida.analise.iniciosCompasso[k - 1]))) {
            throw ErroDeEntrada(formato + " (o " + std::to_string(k) + "º não serve).");
        }
        saida.analise.iniciosCompasso[k] = std::min(t.get<double>(), fim);
    }
    const auto deslocamento = grade->find("deslocamento_tempos");
    if (deslocamento == grade->end() || !deslocamento->is_number_integer() || deslocamento->get<int>() < 0 || deslocamento->get<int>() > 3) {
        throw ErroDeEntrada("detalhes.grade_neural.deslocamento_tempos precisa ser 0, 1, 2 ou 3.");
    }
    saida.deslocamentoTempos = deslocamento->get<int>();
    const auto confianca = grade->find("confianca_downbeat");
    if (confianca == grade->end() || !confianca->is_number() || confianca->get<double>() < 0.0 || confianca->get<double>() > 1.0) {
        throw ErroDeEntrada("detalhes.grade_neural.confianca_downbeat precisa ser um número de 0 a 1.");
    }
    saida.confianca = confianca->get<double>();
    return saida;
}

}  // namespace remix::flags
