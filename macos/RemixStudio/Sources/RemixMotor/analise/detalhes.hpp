// Detalhes da análise (tarefa 30.5, Modelo 8, Função 11): o que a análise v1 calcula e joga fora, ou nem calcula, para as fases de qualidade.
// Não muda nada da análise v1 nem do cache dela. Os métodos seguem os scripts da triagem de 28/11, para comparar número com número:
// tom e classes fortes (`m2_grade_tom.py`), afinação de referência (estimate_tuning com 60 bins por oitava), blocos de grade de 8 compassos e
// força do grave por tempo (`m2b_alinhamento.py`) e baixo por compasso com o pYIN como segundo estimador (`m4_choque.py`). As frases e
// pausas da voz são definidas aqui: o envelope de 10 ms e o limiar de -24 dB do `_DetectorDePausas` do render, com pausas de pelo menos 120 ms.
#pragma once

#include "analise/analise.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::analise {

struct EntradaDosDetalhes {
    const Audio *mix = nullptr;       // obrigatório
    const Audio *vocal = nullptr;     // frases e pausas, classes fortes da voz, afinação e ataques contra a grade
    const Audio *base = nullptr;      // bass ou instrumental: tom e segundo estimador do baixo
    const Audio *harmonia = nullptr;  // other ou instrumental: tom
    const Audio *bateria = nullptr;   // drums: blocos da grade e força do grave por tempo (sem ela, o mix)
};

// O `detalhes.json` do Modelo 8 para a análise `analise` da mesma entrada. Determinístico: a mesma entrada dá o mesmo JSON.
nlohmann::json detalhar(const EntradaDosDetalhes &entrada, const Analise &analise, const ContextoDaAnalise &ctx = {});

}  // namespace remix::analise
