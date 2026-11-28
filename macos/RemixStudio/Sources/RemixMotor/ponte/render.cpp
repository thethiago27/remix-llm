// STUB da Fase 2: devolve RM_ERRO_INTERNO com "não implementado" até a tarefa 15.5 trocar este arquivo.
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_renderizar(RMMotor *, RMJob *, const char *, const char *, const RMStemsDoRender *, const char *, RMRender **,
                                 RMTexto **erro) noexcept {
    return remix::proteger(erro, [] { throw remix::NaoImplementado("rm_renderizar"); });
}
extern "C" const char *rm_render_json(const RMRender *render) noexcept { return render ? render->json.c_str() : ""; }
extern "C" const RMAudio *rm_render_master(const RMRender *render) noexcept { return render ? render->master.get() : nullptr; }
extern "C" const RMAudio *rm_render_bus(const RMRender *, const char *) noexcept { return nullptr; }
extern "C" void rm_render_destruir(RMRender *render) noexcept { delete render; }
