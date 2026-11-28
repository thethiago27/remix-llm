// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 19.4 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_analisar(RMMotor *, RMJob *, const RMEntradaAnalise *, RMTexto **, RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_analisar"); });
}
extern "C" RMStatus rm_harmonia_do_instrumental(RMMotor *, RMJob *, const RMAudio *, RMAudio **, RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_harmonia_do_instrumental"); });
}
