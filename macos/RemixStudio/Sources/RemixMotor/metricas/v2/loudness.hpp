// Loudness v2 (tarefa 30.1, Modelo 8): Momentary de 0,4 s e Short-term de 3 s sem gate, com o filtro K da porta do pyloudnorm
// (EBU Tech 3341); true peak sobreamostrado 4× só nas métricas v2 (no render sem flags, o true peak existe só no detector do limiter);
// LRA pela EBU Tech 3342, nulo com menos de 1 minuto; e PLR (true peak menos o LUFS integrado). Os métodos são os da triagem de
// 28/11 (`m1_remixes.py`), para a Propriedade 35 comparar número com número.
#pragma once

#include <cstdint>
#include <optional>
#include <vector>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"

namespace remix::v2 {

inline constexpr double JANELA_MOMENTARY_S = 0.4;        // EBU Tech 3341
inline constexpr double JANELA_SHORT_TERM_S = 3.0;       // EBU Tech 3341
inline constexpr double PASSO_DAS_JANELAS_S = 0.1;       // 10 Hz, a taxa mínima de atualização da EBU Tech 3341
inline constexpr double DURACAO_MINIMA_DO_LRA_S = 60.0;  // EBU Tech 3342: o LRA não vale com menos de 1 minuto

// Σ_c G_c · y_c[n]² sobre [de, ate): `y` é o sinal filtrado pelo filtro K da porta do pyloudnorm (high shelf e high pass, `lfilter` em
// float64, canal a canal, estado inicial zero em `de`) e G são os ganhos de canal do BS.1770 (1, 1, 1, 1,41, 1,41).
std::vector<double> potenciaPonderadaK(const Audio &audio, std::int64_t de, std::int64_t ate);

// Loudness sem gate em janelas retangulares que começam a cada `passo` amostras desde a primeira e cabem inteiras no sinal:
// -0,691 + 10·log10 da potência média (-inf no silêncio). Janela e passo em amostras inteiras, `int(segundos · taxa)`, como a triagem.
struct SerieDeLoudness {
    double taxa = 0.0;
    std::int64_t janela = 0;
    std::int64_t passo = 0;
    std::vector<double> lufs;

    double inicioS(std::size_t i) const { return static_cast<double>(static_cast<std::int64_t>(i) * passo) / taxa; }
    double janelaS() const { return static_cast<double>(janela) / taxa; }
};
SerieDeLoudness loudnessEmJanelas(const std::vector<double> &potencia, double taxa, double janelaS, double passoS = PASSO_DAS_JANELAS_S);

// LRA (EBU Tech 3342): P95 - P10 dos Short-term finitos acima do gate absoluto de -70 LUFS e do relativo de -20 LU abaixo da média de
// potência deles. nullopt com menos de 1 minuto de sinal ou sem nenhuma janela acima dos gates.
std::optional<double> lra(const SerieDeLoudness &shortTerm, double duracaoS);

// Pico de amostra e true peak sobre [de, ate), lineares. O true peak sobreamostra 4× como `scipy.signal.resample_poly(x, 4, 1)`
// (FIR de 81 coeficientes, janela de Kaiser com beta 5, ganho 4 e borda zerada) e é o maior entre esse pico e o das amostras: a fase
// das amostras originais tem ganho 1/Σh, um pouco diferente de 1, e o pico verdadeiro nunca fica abaixo de uma amostra.
double picoDeAmostra(const Audio &audio, std::int64_t de, std::int64_t ate);
double truePeak(const Audio &audio, std::int64_t de, std::int64_t ate, const Cancelamento *cancelamento = nullptr);

// 20·log10; nullopt para 0 (o -inf do NumPy).
std::optional<double> emDb(double linear);

// O loudness v2 de [de, ate): integrado (a porta do pyloudnorm, nulo abaixo de 0,4 s ou no silêncio), pico de amostra, true peak, PLR,
// LRA e as séries Momentary e Short-term (com os percentis da triagem: p10, p50 e p95 dos Short-term finitos).
struct LoudnessV2 {
    std::optional<double> lufsIntegrado, picoAmostraDbfs, truePeakDbtp, plrDb, lraLu;
    std::optional<double> shortTermP10, shortTermP50, shortTermP95, shortTermMax, momentaryMax;
    SerieDeLoudness momentary, shortTerm;
};
LoudnessV2 medirLoudnessV2(const Audio &audio, std::int64_t de, std::int64_t ate, const Cancelamento *cancelamento = nullptr);

// LUFS integrado de [de, ate) pela porta do pyloudnorm, ou nullopt abaixo do bloco de 0,4 s ou no silêncio.
std::optional<double> lufsIntegradoDoTrecho(const Audio &audio, std::int64_t de, std::int64_t ate);

}  // namespace remix::v2
