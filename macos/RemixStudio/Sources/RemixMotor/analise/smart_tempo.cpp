// Smart Tempo: pós-processamento determinístico de grade musical sobre ativações intermediárias em cache.
#include "analise/smart_tempo.hpp"

#include <algorithm>
#include <cmath>
#include <numeric>

#include "comum/numerico.hpp"
#include "librosa/conversoes.hpp"

namespace remix::analise {
namespace {

constexpr double ANTES_TEMPO_S = 0.01;
constexpr double DEPOIS_TEMPO_S = 0.03;
constexpr double SR_CROMA = 22050.0;
constexpr int HOP_CROMA = 512;
constexpr double LIMIAR_CONFIANCA_DESLOCAMENTO = 0.12;

void normalizar4(std::array<double, 4> &v) {
    const double maior = *std::max_element(v.begin(), v.end());
    if (maior > 1e-12) {
        for (double &x : v) x /= maior;
    }
}

double picoNaJanela(const std::vector<double> &env, std::int64_t centro, std::int64_t antes, std::int64_t depois) {
    const auto n = static_cast<std::int64_t>(env.size());
    if (centro < 0 || centro >= n) return 0.0;
    double maior = 0.0;
    for (std::int64_t t = std::max<std::int64_t>(centro - antes, 0); t < std::min<std::int64_t>(centro + depois, n); ++t) {
        maior = std::max(maior, env[static_cast<std::size_t>(t)]);
    }
    return maior;
}

std::array<double, 12> cromaNoIntervalo(const librosa::MatrizFloat &croma, double t0, double t1) {
    std::array<double, 12> media{};
    if (croma.linhas < 12 || croma.colunas == 0 || !(t1 > t0)) return media;
    const auto q0 = std::clamp<std::int64_t>(static_cast<std::int64_t>(std::floor(t0 * SR_CROMA / HOP_CROMA)), 0,
                                             static_cast<std::int64_t>(croma.colunas));
    const auto q1 = std::clamp<std::int64_t>(static_cast<std::int64_t>(std::ceil(t1 * SR_CROMA / HOP_CROMA)), q0,
                                             static_cast<std::int64_t>(croma.colunas));
    if (q1 <= q0) return media;
    for (std::size_t r = 0; r < 12; ++r) {
        double s = 0.0;
        for (std::int64_t col = q0; col < q1; ++col) s += static_cast<double>(croma.em(r, static_cast<std::size_t>(col)));
        media[r] = s / static_cast<double>(q1 - q0);
    }
    double norma = 0.0;
    for (double v : media) norma += v * v;
    norma = std::sqrt(norma);
    if (norma > 1e-12) {
        for (double &v : media) v /= norma;
    }
    return media;
}

double distanciaCroma(const std::array<double, 12> &a, const std::array<double, 12> &b) {
    double s = 0.0;
    for (std::size_t i = 0; i < 12; ++i) {
        const double d = a[i] - b[i];
        s += d * d;
    }
    return std::sqrt(s);
}

}  // namespace

AtivacoesDeGrade extrair_ativacoes_grade(const std::vector<double> &onGrave, const std::vector<double> &onAgudo,
                                         double sr, const Analise &analise, const librosa::MatrizFloat *croma) {
    AtivacoesDeGrade act;
    const auto &inicios = analise.iniciosCompasso;
    const int nCompassos = static_cast<int>(inicios.size()) - 1;
    if (nCompassos <= 0 || sr <= 0.0) return act;

    const auto antes = static_cast<std::int64_t>(ANTES_TEMPO_S * sr);
    const auto depois = static_cast<std::int64_t>(DEPOIS_TEMPO_S * sr);

    std::array<double, 12> cromaAnterior{};
    bool temAnterior = false;

    for (int k = 0; k < nCompassos; ++k) {
        const double ini = inicios[static_cast<std::size_t>(k)];
        const double dur = inicios[static_cast<std::size_t>(k) + 1] - ini;
        if (!(dur > 0.0)) continue;
        for (int q = 0; q < 4; ++q) {
            const double t = ini + q * dur / 4.0;
            const auto i = static_cast<std::int64_t>(std::nearbyint(t * sr));
            act.energiaGravePorTempo[static_cast<std::size_t>(q)] += picoNaJanela(onGrave, i, antes, depois);
            act.energiaAgudaPorTempo[static_cast<std::size_t>(q)] += picoNaJanela(onAgudo, i, antes, depois);
            if (croma && croma->colunas > 0) {
                const auto atual = cromaNoIntervalo(*croma, t, t + dur / 4.0);
                if (temAnterior) {
                    act.novidadeHarmonicaPorTempo[static_cast<std::size_t>(q)] += distanciaCroma(atual, cromaAnterior);
                }
                cromaAnterior = atual;
                temAnterior = true;
            }
        }
    }

    normalizar4(act.energiaGravePorTempo);
    normalizar4(act.energiaAgudaPorTempo);
    normalizar4(act.novidadeHarmonicaPorTempo);
    return act;
}

ResultadoSmartTempo pos_processar_grade(const Analise &analise, const AtivacoesDeGrade &ativacoes, const HintsDeGrade &hints) {
    ResultadoSmartTempo res;
    res.bpmOriginal = analise.bpm;
    res.iniciosCompasso = analise.iniciosCompasso;
    const int n = analise.nCompassos();
    if (n <= 0 || analise.iniciosCompasso.size() < 2) {
        res.bpmAjustado = analise.bpm;
        return res;
    }

    // 1. Pontuação multi-padrão de downbeat para os 4 tempos possíveis (0..3):
    //    - Forte peso na energia grave do tempo candidato (kick no tempo 1) + bônus pelo backbeat agudo (caixa/clap em q+1 e q+3)
    //    - Peso em novidade harmônica (trocas de acorde tendem a cair no tempo 1)
    //    - Leve prior de continuidade no tempo 0 (+0,04) para evitar trocas espúrias quando os 4 tempos têm peso idêntico (four-on-the-floor puro).
    for (int q = 0; q < 4; ++q) {
        const double grave = ativacoes.energiaGravePorTempo[static_cast<std::size_t>(q)];
        const double backbeat = 0.5 * (ativacoes.energiaAgudaPorTempo[static_cast<std::size_t>((q + 1) % 4)] +
                                       ativacoes.energiaAgudaPorTempo[static_cast<std::size_t>((q + 3) % 4)]);
        const double harmonia = ativacoes.novidadeHarmonicaPorTempo[static_cast<std::size_t>(q)];
        const double priorZero = (q == 0) ? 0.04 : 0.0;
        res.pontuacaoPorTempo[static_cast<std::size_t>(q)] = 0.55 * grave + 0.20 * backbeat + 0.25 * harmonia + priorZero;
    }

    std::array<int, 4> ordem = {0, 1, 2, 3};
    std::stable_sort(ordem.begin(), ordem.end(), [&](int a, int b) {
        return res.pontuacaoPorTempo[static_cast<std::size_t>(a)] > res.pontuacaoPorTempo[static_cast<std::size_t>(b)];
    });
    const double melhor = res.pontuacaoPorTempo[static_cast<std::size_t>(ordem[0])];
    const double segundo = res.pontuacaoPorTempo[static_cast<std::size_t>(ordem[1])];
    res.confiancaDownbeat = melhor > 1e-12 ? std::clamp((melhor - segundo) / melhor, 0.0, 1.0) : 0.0;

    if (hints.deslocamentoDownbeatForcado.has_value()) {
        const int f = *hints.deslocamentoDownbeatForcado;
        res.deslocamentoTempos = ((f % 4) + 4) % 4;
        res.confiancaDownbeat = 1.0;
    } else if (ordem[0] != 0 && res.confiancaDownbeat >= LIMIAR_CONFIANCA_DESLOCAMENTO) {
        res.deslocamentoTempos = ordem[0];
    } else {
        res.deslocamentoTempos = 0;
    }

    // 2. Dejitter da grade de compassos (equivalente a `MAMutableMetroResult.dejitterTempo`):
    //    suaviza pequenas oscilações de duração entre compassos vizinhos mantendo a duração global e `nCompassos()`.
    std::vector<double> duracoes(static_cast<std::size_t>(n));
    for (int k = 0; k < n; ++k) {
        duracoes[static_cast<std::size_t>(k)] = analise.iniciosCompasso[static_cast<std::size_t>(k) + 1] - analise.iniciosCompasso[static_cast<std::size_t>(k)];
    }
    const double duracaoMediana = mediana<double>(duracoes);
    double bpmEstimado = duracaoMediana > 1e-6 ? (240.0 / duracaoMediana) : analise.bpm;

    if (hints.dobrarTempo && !hints.metadeDoTempo) {
        bpmEstimado *= 2.0;
    } else if (hints.metadeDoTempo && !hints.dobrarTempo) {
        bpmEstimado *= 0.5;
    }

    // Snap para BPM inteiro próximo (equivalente a `convertToAvgTempoSnappingToCloseIntegerTemposWithRoundingDistance`).
    const double bpmInteiro = std::round(bpmEstimado);
    if (hints.snapBpmInteiro && std::abs(bpmEstimado - bpmInteiro) <= hints.toleranciaSnapBpm && bpmInteiro > 0.0) {
        res.bpmAjustado = bpmInteiro;
        res.bpmSnapped = true;
    } else {
        res.bpmAjustado = bpmEstimado;
        res.bpmSnapped = false;
    }

    // Reconstrói as fronteiras preservando exatamente `n + 1` inícios monotônicos em [0, fim].
    const double fim = std::max(analise.duracao, analise.iniciosCompasso.back());
    std::vector<double> refinados = analise.iniciosCompasso;

    if (hints.dejitter && n >= 3) {
        // Média móvel de 3 compassos nas durações (preserva a soma total e elimina micro-jitter de batida).
        std::vector<double> durSuaves = duracoes;
        for (int k = 1; k + 1 < n; ++k) {
            const double dPrev = duracoes[static_cast<std::size_t>(k) - 1];
            const double dCur = duracoes[static_cast<std::size_t>(k)];
            const double dNext = duracoes[static_cast<std::size_t>(k) + 1];
            // Só suaviza se o compasso estiver dentro de ±10% da mediana (preserva mudanças intencionais de tempo).
            if (std::abs(dCur - duracaoMediana) <= 0.10 * duracaoMediana) {
                durSuaves[static_cast<std::size_t>(k)] = 0.25 * dPrev + 0.50 * dCur + 0.25 * dNext;
            }
        }
        const double somaOrig = std::accumulate(duracoes.begin(), duracoes.end(), 0.0);
        const double somaSuave = std::accumulate(durSuaves.begin(), durSuaves.end(), 0.0);
        const double escala = somaSuave > 1e-9 ? (somaOrig / somaSuave) : 1.0;
        refinados[0] = analise.iniciosCompasso[0];
        for (int k = 0; k < n; ++k) {
            refinados[static_cast<std::size_t>(k) + 1] = refinados[static_cast<std::size_t>(k)] + durSuaves[static_cast<std::size_t>(k)] * escala;
        }
    }

    // Aplica deslocamento de fase do downbeat (se deslocamentoTempos != 0): avança ou recua pelo menor caminho (-1, +1 ou +2 tempos).
    if (res.deslocamentoTempos != 0) {
        const int passo = (res.deslocamentoTempos == 3) ? -1 : res.deslocamentoTempos;  // -1, +1 ou +2 tempos
        const double deltaS = static_cast<double>(passo) * (duracaoMediana / 4.0);
        for (double &t : refinados) t = std::clamp(t + deltaS, 0.0, fim);
    }

    // Garante monotonicidade estrita (cada compasso com duração mínima de 1 ms).
    for (int k = 0; k < n; ++k) {
        const auto idx = static_cast<std::size_t>(k);
        if (!(refinados[idx + 1] > refinados[idx] + 1e-3)) {
            refinados[idx + 1] = std::min(fim, refinados[idx] + std::max(duracaoMediana, 0.05));
        }
    }
    res.iniciosCompasso = std::move(refinados);
    return res;
}

nlohmann::json para_json(const ResultadoSmartTempo &resultado) {
    return {
        {"bpm_original", resultado.bpmOriginal},
        {"bpm_ajustado", resultado.bpmAjustado},
        {"bpm_snapped", resultado.bpmSnapped},
        {"deslocamento_tempos", resultado.deslocamentoTempos},
        {"confianca_downbeat", resultado.confiancaDownbeat},
        {"pontuacao_por_tempo", resultado.pontuacaoPorTempo},
        {"inicios_compasso_s", resultado.iniciosCompasso},
    };
}

}  // namespace remix::analise
