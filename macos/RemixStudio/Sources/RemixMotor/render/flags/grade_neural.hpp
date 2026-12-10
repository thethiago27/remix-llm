// F-GRADE-NEURAL (tarefa 47.8, design de 09/12/2026, Frente C2, decisão do usuário): a grade de compassos de um modelo de beat e downbeat
// (Beat This!, em CoreML no núcleo), que corrige a fase do tempo 1 em funk e reggaeton. O núcleo roda o modelo, acha o deslocamento do tempo 1
// em relação à grade da análise ({0, 1, 2, 3} tempos), anda cada compasso esse deslocamento, encaixa cada início no downbeat do modelo que está
// perto e grava o resultado nos detalhes, em `grade_neural`:
//   {"modelo", "inicios_compasso_s": [os nCompassos() + 1 inícios], "bpm", "deslocamento_tempos", "confianca_downbeat"}
// A contagem dos compassos nunca muda, então as seções, os acordes, as notas do baixo e as sílabas continuam nos mesmos índices. Com a flag,
// os inícios entram no render no lugar dos da análise, como na F-GRADE-LOCAL (alteraAnalise, fora da Propriedade 28, sem o cache
// compartilhado de compassos esticados). Ela tem precedência sobre a F-GRADE-LOCAL: com as duas efetivas, a local sai das efetivas, com o
// aviso. Sem o campo nos detalhes (o modelo não foi instalado), com a confiança abaixo de 0,60 ou com os inícios de outra análise, a flag é
// desligada com o aviso, e a F-GRADE-LOCAL vale se estiver ligada. O MIDI não muda: ele não lê a grade da fonte.
#pragma once

#include <string>
#include <string_view>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_GRADE_NEURAL = "F-GRADE-NEURAL";

// Abaixo disto, a fase do tempo 1 que o modelo achou não vale o risco de andar a grade inteira (design, C2).
inline constexpr double CONFIANCA_MINIMA_DA_GRADE_NEURAL = 0.60;

void registrar_grade_neural(Catalogo &catalogo);

// Com a F-GRADE-NEURAL efetiva, tira das efetivas a F-GRADE-LOCAL e a F-SMART-TEMPO que estiverem lá, cada uma com o aviso "Flag <id>
// ignorada: a F-GRADE-NEURAL tem precedência sobre ela." (a local antes). Sem a neural, nada muda.
void darPrecedenciaAGradeNeural(FlagsDoRender &flags);

struct GradeNeural {
    Analise analise;               // a análise com os inícios dos compassos da grade neural
    std::string modelo;
    int deslocamentoTempos = 0;
    double confianca = 0.0;
};

// A análise com a grade neural dos detalhes. ErroDeEntrada quando `detalhes.grade_neural` está mal formado: os inícios precisam ser
// nCompassos() + 1 números crescentes dentro da música.
GradeNeural gradeNeural(const Analise &analise, const nlohmann::json &detalhes);

}  // namespace remix::flags
