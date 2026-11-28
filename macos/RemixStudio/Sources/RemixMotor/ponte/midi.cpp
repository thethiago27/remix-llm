// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 15.8 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_exportar_midi(const char *, const char *, const char *, RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_exportar_midi"); });
}
