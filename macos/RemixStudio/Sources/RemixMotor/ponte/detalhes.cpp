// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 30.5 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_detalhar_analise(RMMotor *, RMJob *, const RMEntradaAnalise *, const char *, RMTexto **, RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_detalhar_analise"); });
}
