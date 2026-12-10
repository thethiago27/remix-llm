// A harmonia de meio compasso por Viterbi (tarefa 47.3, design de 09/12/2026, Frente C1): o croma de cada metade de compasso contra as 24
// tríades e um estado sem harmonia, com transições pela função harmônica no tom da análise v1, e o desempate do tom relativo pelos acordes
// decodificados. Vai para os detalhes da análise (`harmonia_viterbi`); a análise v1 não muda.
#pragma once

#include <array>
#include <vector>

#include "librosa/mel.hpp"
#include "ponte/dominio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::analise {

// Os 25 estados: 0 a 11 as tríades maiores de Dó a Si, 12 a 23 as menores, 24 sem harmonia.
inline constexpr int ESTADOS_DA_HARMONIA = 25;
inline constexpr int SEM_HARMONIA = 24;

// A emissão vira log-verossimilhança multiplicada por esta escala: com ela, trocar de acorde no meio do compasso pede uma vantagem de
// similaridade de pelo menos 0,17 naquela metade (0,85 / 5).
inline constexpr double ESCALA_DA_EMISSAO = 5.0;
inline constexpr double BONUS_DO_BAIXO = 0.18;     // a nota do baixo do compasso é a tônica, a terça ou a quinta do estado
inline constexpr double TROCA_DIATONICA = -0.35;   // para uma tríade do campo harmônico do tom
inline constexpr double TROCA_POR_QUINTAS = -0.65;  // fora do campo, a até 2 quintas da tônica do acorde de onde sai
inline constexpr double TROCA_CROMATICA = -1.4;    // o resto
inline constexpr double TROCA_NO_MEIO = -0.85;     // a mais, quando a troca cai no meio do compasso
inline constexpr double PESO_DO_REFRAO = 2.0;      // o primeiro compasso das seções de mais energia, no desempate do tom
inline constexpr double PESO_DA_CADENCIA = 2.0;    // o último acorde da música, no desempate do tom

struct HarmoniaViterbi {
    Tonalidade tom;
    double confianca = 0.5;      // a parte do tom escolhido no peso das duas tônicas (o tom e o relativo); 0,5 sem nenhuma das duas
    std::vector<Acorde> acordes;  // dois por compasso: a primeira e a segunda metade
};

using CromaDeMeioCompasso = std::vector<std::array<double, 12>>;

// O croma médio de cada metade de compasso: [início, meio) e [meio, fim), com o meio no ponto médio do tempo; 2 × compassos colunas.
CromaDeMeioCompasso croma_por_meio_compasso(const librosa::MatrizFloat &croma, const std::vector<double> &inicios);

// O caminho de Viterbi pelos 25 estados, uma metade de compasso por coluna. `notas_baixo` é o baixo por compasso (-1 sem baixo).
std::vector<int> decodificar_harmonia(const CromaDeMeioCompasso &porMeio, const std::vector<int> &notas_baixo, const Tonalidade &tom);

// O custo (log) de ir de um estado a outro; `noMeio` quando a troca cai entre as duas metades do mesmo compasso.
double transicao_harmonica(int de, int para, bool noMeio, const Tonalidade &tom);

// O tom entre o da análise v1 e o relativo dele, pelos acordes decodificados.
std::pair<Tonalidade, double> desempatar_relativo(const std::vector<int> &estados, const Analise &analise);

// Tudo junto, sobre o croma de `chroma_cqt` do sinal do tom (o mesmo dos detalhes).
HarmoniaViterbi harmonia_viterbi(const librosa::MatrizFloat &croma, const Analise &analise);

// {"tom": {"tonica", "modo", "confianca"}, "acordes_meio_compasso": [{"tonica", "qualidade"}]}; sem harmonia, tônica -1 e qualidade "".
nlohmann::json para_json(const HarmoniaViterbi &harmonia);

}  // namespace remix::analise
