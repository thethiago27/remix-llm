// Primitivas do domínio (eco_plano, eco_analise, classe_da_nota) e da grade/padrões (grade_amostra, grade_passo, padrao_do_compasso).
#include <cmath>
#include <cstdint>
#include <string>

#include "comum/erros.hpp"
#include "diagnostico/registro.hpp"
#include "ponte/dominio.hpp"
#include "render/grade.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

Grade lerGrade(const json &p) {
    const double bpm = p.at("bpm").get<double>();
    const int sr = p.at("sr").get<int>();
    const double swing = p.value("swing", 0.0);
    if (!std::isfinite(bpm) || bpm <= 0.0) throw ErroDeEntrada("grade: bpm precisa ser positivo e finito.");
    if (sr <= 0) throw ErroDeEntrada("grade: sr precisa ser positivo.");
    if (!std::isfinite(swing)) throw ErroDeEntrada("grade: swing precisa ser finito.");
    return Grade{bpm, sr, swing};
}

}  // namespace

void registrar_dominio(Registro &r) {
    // Contrato Swift<->C++ (Property 2): lê o Plano/Analise no C++ e devolve o JSON tal como o C++ o interpretou.
    r["eco_plano"] = [](Contexto &c) { c.saida = paraJSON(lerPlano(c.parametros)); };
    r["eco_analise"] = [](Contexto &c) { c.saida = paraJSON(lerAnalise(c.parametros)); };

    // {"entrada": qualquer} -> {"classe": 0..11 | null}
    r["classe_da_nota"] = [](Contexto &c) {
        const auto it = c.parametros.find("entrada");
        if (it == c.parametros.end() || !it->is_string()) {
            c.saida["classe"] = nullptr;
            return;
        }
        const auto classe = classeDaNota(it->get_ref<const std::string &>());
        c.saida["classe"] = classe ? json(*classe) : json(nullptr);
    };

    // {"bpm", "sr", "swing"?, "compasso"} -> {"amostra"}
    // ou {"bpm", "sr", "swing"?, "compassos": [double...]} -> {"amostras": [int64...]}
    r["grade_amostra"] = [](Contexto &c) {
        const Grade grade = lerGrade(c.parametros);
        if (const auto it = c.parametros.find("compassos"); it != c.parametros.end()) {
            json amostras = json::array();
            for (const auto &v : *it) amostras.push_back(grade.amostra(v.get<double>()));
            c.saida["amostras"] = std::move(amostras);
        } else {
            c.saida["amostra"] = grade.amostra(c.parametros.at("compasso").get<double>());
        }
    };

    // {"bpm", "sr", "swing"?, "compasso", "passo"} -> {"amostra"}
    // ou {"bpm", "sr", "swing"?, "passos": [[compasso, passo]...]} -> {"amostras": [int64...]}
    r["grade_passo"] = [](Contexto &c) {
        const Grade grade = lerGrade(c.parametros);
        if (const auto it = c.parametros.find("passos"); it != c.parametros.end()) {
            json amostras = json::array();
            for (const auto &par : *it) {
                amostras.push_back(grade.passo(par.at(0).get<int>(), par.at(1).get<int>()));
            }
            c.saida["amostras"] = std::move(amostras);
        } else {
            c.saida["amostra"] = grade.passo(c.parametros.at("compasso").get<int>(), c.parametros.at("passo").get<int>());
        }
    };

    // {"padrao", "compasso"} -> {"padrao"}
    // ou {"padrao", "compassos": [int...]} -> {"padroes": [string...]}
    r["padrao_do_compasso"] = [](Contexto &c) {
        const auto &padrao = c.parametros.at("padrao").get_ref<const std::string &>();
        if (const auto it = c.parametros.find("compassos"); it != c.parametros.end()) {
            json padroes = json::array();
            for (const auto &k : *it) {
                padroes.push_back(std::string(padraoDoCompasso(padrao, k.get<int>())));
            }
            c.saida["padroes"] = std::move(padroes);
        } else {
            c.saida["padrao"] = std::string(padraoDoCompasso(padrao, c.parametros.at("compasso").get<int>()));
        }
    };
}

}  // namespace remix::diagnostico
