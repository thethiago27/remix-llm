// Análise nativa (Algoritmo 7): a cascata de etapas, com um Rastro opcional.
#pragma once

#include <string>

#include "analise/rastro.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/progresso.hpp"
#include "ponte/dominio.hpp"

namespace remix::analise {

struct EntradaDeAnalise {
    const Audio *mix = nullptr;       // obrigatório, qualquer taxa
    const Audio *vocal = nullptr;     // opcional
    const Audio *base = nullptr;      // opcional: bass ou instrumental
    const Audio *harmonia = nullptr;  // opcional: other ou instrumental
};

struct ContextoDaAnalise {
    const Cancelamento *cancelamento = nullptr;
    Progresso *progresso = nullptr;
};

// Lança ErroDeAnalise quando uma etapa não tem como seguir.
Analise analisar(const EntradaDeAnalise &entrada, const ContextoDaAnalise &ctx = {}, Rastro *rastro = nullptr);

// O JSON da análise, com as chaves numa ordem fixa e sem escapar o que não é ASCII.
std::string analiseParaTexto(const Analise &analise);

// Stems.carregar_harmonia: HPSS com margem 4 em cada canal do instrumental, na taxa do próprio áudio.
Audio harmonia_do_instrumental(const Audio &instrumental, const ContextoDaAnalise &ctx = {});

}  // namespace remix::analise
