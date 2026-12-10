// KeyAccumulator + MeanAggregator com vocabulário enarmônico de 35 classes (inspirado em MAMachineLearning: KeyAnalyzer,
// KeyInferenceStage, KeyAccumulator, MeanAggregator e KeyModel.mlmodelc: No Key + 17 maiores + 17 menores).
#pragma once

#include <array>
#include <string>
#include <string_view>
#include <vector>

#include "librosa/cqt.hpp"
#include "ponte/dominio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::analise {

// Vocabulário exato de 35 classes enarmônicas (0 = "No Key", 1..17 = maiores, 18..34 = menores).
inline constexpr std::array<std::string_view, 35> CLASSES_TONAIS_35 = {
    "No Key",
    "C", "C#", "Db", "D", "D#", "Eb", "E", "F", "F#", "Gb", "G", "G#", "Ab", "A", "A#", "Bb", "B",
    "Cm", "C#m", "Dbm", "Dm", "D#m", "Ebm", "Em", "Fm", "F#m", "Gbm", "Gm", "G#m", "Abm", "Am", "A#m", "Bbm", "Bm",
};

struct CandidatoTonalRanqueado {
    int classe35 = 0;
    std::string nome = "No Key";
    int tonica = -1;            // 0..11, ou -1 para No Key
    std::string modo = "";      // "maior", "menor" ou ""
    double probabilidade = 0.0;
};

struct ResultadoKeyAccumulator {
    int janelasAcumuladas = 0;
    double estabilidade = 0.0;  // fração das janelas que concordam com o vencedor (ou seu relativo)
    int classe35Vencedora = 0;
    std::string tomEnarmonico = "No Key";
    int tonica = -1;
    std::string modo = "";
    std::vector<CandidatoTonalRanqueado> candidatosRanqueados;  // top 5
};

// Mapeia (tonica 0..11, modo) para o índice preferencial na tabela de 35 classes enarmônicas
// (ex.: bemóis em tons maiores com bemóis naturais Db/Eb/Ab/Bb, sustenidos em menores usuais C#m/F#m/G#m).
int indice_classe_35_preferencial(int tonica, Modo modo);

// Acumula estimativas tonais em janelas deslizantes sobre `croma` (12 × T, 22.050 Hz / hop 512) com `MeanAggregator`.
ResultadoKeyAccumulator acumular_tonalidade(const librosa::MatrizFloat &croma, int janelaQuadros = 689, int hopQuadros = 344);

nlohmann::json para_json(const ResultadoKeyAccumulator &resultado);

}  // namespace remix::analise
