// Métricas v1 do render (as de antes da Q1): números brutos do `critica.analisar_render`, sem arredondamento nem problemas.
// O Swift monta o `RelatorioCritica` a partir deles (`julgarCritica`).
#pragma once

#include <map>
#include <optional>
#include <string>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix {

struct MetricaDeSecao {
    std::string nome;
    int compassos = 0;
    double inicioS = 0.0;
    double fimS = 0.0;
    std::optional<double> lufsMix, lufsVocal, lufsBase;
    double vocalExpostoFrac = 0.0;
};

struct MetricasDoRender {
    std::optional<double> lufsIntegrado;
    double picoDbfs = 0.0;
    std::vector<MetricaDeSecao> secoes;
};

// `critica._medir_lufs`: vazio abaixo de 0,45 s ou quando o resultado não é finito.
std::optional<double> medirLufs(const Audio &audio, std::int64_t de, std::int64_t ate);

// `critica._fracao_vocal_exposto` sobre [de, ate) dos dois buses.
double fracaoVocalExposto(const Audio &vocal, const Audio &base, std::int64_t de, std::int64_t ate, int sr);

// `critica.analisar_render` sem os problemas. `buses` na ordem de inserção do dict do Python; "vocal" fica de fora da base.
MetricasDoRender medirRender(const Audio &master, std::int64_t fimMusical, const Plano &plano, double bpm, double swing,
                             const Audio *vocal, const Audio &base, int sr);

nlohmann::json paraJSON(const MetricasDoRender &metricas);

}  // namespace remix
