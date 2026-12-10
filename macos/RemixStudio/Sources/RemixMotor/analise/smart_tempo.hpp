// Smart Tempo (inspirado em MAMusicAnalysis: MAMetroAnalysis / hasCachedIntermediateResults / analyzePostProcessOnly,
// MAMetroHints e MAMutableMetroResult): pós-processamento determinístico de grade musical a partir de ativações intermediárias
// em cache — detecção multi-padrão da fase do tempo "1" (downbeat), dejitter de compassos, snap para BPM inteiro próximo e
// aplicação instantânea de hints (deslocamento de downbeat, dobrar/metade do tempo) preservando `nCompassos()`.
#pragma once

#include <array>
#include <optional>
#include <vector>

#include "librosa/cqt.hpp"
#include "ponte/dominio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::analise {

// Cache intermediário leve das ativações por tempo do compasso (0..3), reutilizado por `pos_processar_grade` sem recalcular DSP.
struct AtivacoesDeGrade {
    std::array<double, 4> energiaGravePorTempo{};
    std::array<double, 4> energiaAgudaPorTempo{};
    std::array<double, 4> novidadeHarmonicaPorTempo{};
};

// Hints interativos equivalentes ao MAMetroHints / MAMutableMetroResult.
struct HintsDeGrade {
    std::optional<int> deslocamentoDownbeatForcado;  // 0..3: força fase do tempo "1"
    bool dobrarTempo = false;                        // convertToDoubleTempo
    bool metadeDoTempo = false;                      // convertToHalfTempo
    bool snapBpmInteiro = true;                      // convertToAvgTempoSnappingToCloseIntegerTempos
    double toleranciaSnapBpm = 0.35;                 // distância máxima em BPM para snap ao inteiro
    bool dejitter = true;                            // dejitterTempo
};

struct ResultadoSmartTempo {
    double bpmOriginal = 0.0;
    double bpmAjustado = 0.0;
    bool bpmSnapped = false;
    int deslocamentoTempos = 0;       // 0..3 (em tempos de semínima)
    double confiancaDownbeat = 0.0;   // [0..1]
    std::array<double, 4> pontuacaoPorTempo{};
    std::vector<double> iniciosCompasso;  // exatamente `analise.iniciosCompasso.size()` fronteiras
};

// Extrai as ativações intermediárias de ataque grave, agudo e novidade harmônica por tempo (0..3) sem novas FFTs.
AtivacoesDeGrade extrair_ativacoes_grade(const std::vector<double> &onGrave, const std::vector<double> &onAgudo,
                                         double sr, const Analise &analise, const librosa::MatrizFloat *croma = nullptr);

// Pós-processamento puro sobre as ativações em cache (padrão `analyzePostProcessOnly`): pode ser re-executado com novos
// `HintsDeGrade` em microssegundos sem refazer a extração de envelopes.
ResultadoSmartTempo pos_processar_grade(const Analise &analise, const AtivacoesDeGrade &ativacoes,
                                        const HintsDeGrade &hints = {});

nlohmann::json para_json(const ResultadoSmartTempo &resultado);

}  // namespace remix::analise
