// Rastro de diagnóstico da análise (Algoritmo 7): cada etapa grava os resultados intermediários para os testes compararem com as
// referências etapa por etapa. Sem rastro (ponteiro nulo), as etapas não guardam nada.
#pragma once

#include <map>
#include <string>
#include <vector>

#include "terceiros/nlohmann/json.hpp"

namespace remix::analise {

struct Rastro {
    std::map<std::string, std::vector<double>> series;  // matrizes vão achatadas em ordem C
    nlohmann::json escalares = nlohmann::json::object();

    void gravar(const std::string &nome, std::vector<double> valores) { series[nome] = std::move(valores); }
    void gravar(const std::string &nome, const std::vector<float> &valores) { series[nome].assign(valores.begin(), valores.end()); }
};

}  // namespace remix::analise
