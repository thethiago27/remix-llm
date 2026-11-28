// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 9.4 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_medir_audio(RMMotor *, RMJob *, const RMAudio *, const char *, RMTexto **, RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_medir_audio"); });
}
