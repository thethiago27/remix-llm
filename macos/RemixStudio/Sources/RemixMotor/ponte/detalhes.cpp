// rm_detalhar_analise (tarefa 30.5, Função 11): os detalhes da análise (Modelo 8) de uma entrada e da análise dela. Só lê: o JSON e o cache
// da análise v1 não mudam. Erro ou cancelamento deixam `detalhes_json` nulo.
#include "analise/detalhes.hpp"
#include "comum/erros.hpp"
#include "ponte/dominio.hpp"
#include "ponte/protecao.hpp"

namespace {

const remix::Audio *selado(const RMAudio *a, const char *nome) {
    if (!a) return nullptr;
    if (!a->selado) throw remix::ErroDeEntrada(std::string("rm_detalhar_analise: o áudio ") + nome + " precisa estar selado.");
    remix::exigir_finito(a->audio, nome);
    return &a->audio;
}

}  // namespace

extern "C" RMStatus rm_detalhar_analise(RMMotor *, RMJob *job, const RMEntradaAnalise *entrada, const char *analise_json, RMTexto **detalhes_json,
                                        RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (detalhes_json) *detalhes_json = nullptr;
        if (!entrada || !entrada->mix || !analise_json || !detalhes_json) throw remix::ErroDeEntrada("rm_detalhar_analise: argumento ausente.");
        const auto analise = remix::lerAnaliseJSON(analise_json);
        remix::analise::EntradaDosDetalhes e;
        e.mix = selado(entrada->mix, "mix");
        e.vocal = selado(entrada->vocal, "vocal");
        e.base = selado(entrada->base, "base");
        e.harmonia = selado(entrada->harmonia, "harmonia");
        e.bateria = selado(entrada->bateria, "bateria");
        remix::analise::ContextoDaAnalise ctx;
        ctx.cancelamento = job ? &job->cancelamento : nullptr;
        ctx.progresso = job ? &job->progresso : nullptr;
        const auto detalhes = remix::analise::detalhar(e, analise, ctx);
        if (job) job->cancelamento.verificar();
        *detalhes_json = new RMTexto(detalhes.dump());
    });
}
