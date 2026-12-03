// F-GRADE-LOCAL (tarefa 36.9, Componente 12): a fase da grade da análise por bloco de 8 compassos, a partir dos detalhes da análise. A análise
// põe um período e uma fase para a música inteira, e a grade deriva ou perde a trava em trechos (design, sintoma 1: deriva de cerca de 11 ms em
// "Guess" e 18 ms em "Hot & Sexy", que perde a trava nos compassos 80–97, onde está S6, a fonte do drop_3). Os detalhes trazem, por bloco, o
// atraso (de -80 a +80 ms) que alinha a grade aos ataques do agudo da bateria e o contraste dessa trava. Com a flag:
//   - num bloco travado (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`), a fase é o atraso medido;
//   - num bloco onde a trava cai, a fase é a da reta dos atrasos dos blocos travados (mínimos quadrados sobre o compasso do meio de cada bloco),
//     limitada a ±80 ms; com um bloco travado só, o atraso dele; sem nenhum, a grade fica como está.
// Os inícios dos compassos do bloco andam a fase dele, e a análise refinada entra no render no lugar da de sempre: o vocal, a bateria original,
// a harmonia e os chops são cortados nela, e os ganhos que saem deles mudam (buses `vocal`, `bateria`, `harmonia`, `chops`, `sintes`, `fx` e
// master). Por isso `alteraAnalise` é verdadeiro e a flag fica fora da Propriedade 28, e ela só entra em combinações depois do A/B sozinha
// (36.10). O render com a flag não usa o cache compartilhado de compassos esticados, cuja chave não tem a grade. O MIDI não muda. Sem os detalhes,
// ou sem os blocos deles, a flag é desligada com o aviso (Error Scenario 21).
#pragma once

#include <string>
#include <string_view>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"

namespace remix::flags {

inline constexpr std::string_view F_GRADE_LOCAL = "F-GRADE-LOCAL";

void registrar_grade_local(Catalogo &catalogo);

struct FaseDoBloco {
    int primeiro = 0;
    int ultimo = 0;
    double contraste = 0.0;
    double atrasoMs = 0.0;  // o que os inícios dos compassos do bloco andam
    std::string origem;     // "medida" (bloco travado), "reta" (a trava cai) ou "sem trava" (nenhum bloco travado na música)
};

struct GradeLocal {
    Analise analise;                // a análise com os inícios dos compassos refinados
    std::vector<FaseDoBloco> fases; // uma por bloco dos detalhes
};

// A análise com a grade por bloco. ErroDeEntrada quando `detalhes.grade.blocos` está mal formado ou não cobre os compassos da análise.
GradeLocal gradeLocal(const Analise &analise, const nlohmann::json &detalhes);

}  // namespace remix::flags
