// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 25.2 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_separar(RMMotor *, RMJob *, const char *, const RMAudio *, RMAudio *[4], RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_separar"); });
}
