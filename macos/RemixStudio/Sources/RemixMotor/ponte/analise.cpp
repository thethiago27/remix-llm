// rm_analisar e rm_harmonia_do_instrumental (tarefa 19.4): a análise nativa (Algoritmo 7) e o HPSS do instrumental com margem 4.
#include "analise/analise.hpp"
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

namespace {

const remix::Audio *conferir(const RMAudio *a, const char *nome, bool obrigatorio) {
    if (!a) {
        if (obrigatorio) throw remix::ErroDeEntrada(std::string("rm_analisar: falta o ") + nome + ".");
        return nullptr;
    }
    if (!a->selado) throw remix::ErroDeEntrada(std::string("rm_analisar: o ") + nome + " precisa estar selado.");
    if (a->audio.canais < 1 || !(a->audio.taxa > 0)) throw remix::ErroDeEntrada(std::string("rm_analisar: o ") + nome + " é inválido.");
    remix::exigir_finito(a->audio, nome);
    return &a->audio;
}

std::string analisarParaTexto(RMJob *job, const RMEntradaAnalise *entrada, remix::analise::Rastro *rastro) {
    {
        remix::analise::EntradaDeAnalise e;
        e.mix = conferir(entrada->mix, "mix", true);
        e.vocal = conferir(entrada->vocal, "vocal", false);
        e.base = conferir(entrada->base, "base", false);
        e.harmonia = conferir(entrada->harmonia, "harmonia", false);
        remix::analise::ContextoDaAnalise ctx;
        if (job) {
            ctx.cancelamento = &job->cancelamento;
            ctx.progresso = &job->progresso;
        }
        const auto analise = remix::analise::analisar(e, ctx, rastro);
        if (job) job->cancelamento.verificar();
        return remix::analise::analiseParaTexto(analise);
    }
}

}  // namespace

extern "C" RMStatus rm_analisar(RMMotor *, RMJob *job, const RMEntradaAnalise *entrada, RMTexto **analise_json, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (analise_json) *analise_json = nullptr;
        if (!entrada || !analise_json) throw remix::ErroDeEntrada("rm_analisar: argumento ausente.");
        *analise_json = new RMTexto(analisarParaTexto(job, entrada, nullptr));
    });
}

extern "C" RMStatus rm_analisar_diagnostico(RMMotor *, RMJob *job, const RMEntradaAnalise *entrada, RMTexto **analise_json, RMTexto **rastro_json,
                                            RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (analise_json) *analise_json = nullptr;
        if (rastro_json) *rastro_json = nullptr;
        if (!entrada || !analise_json || !rastro_json) throw remix::ErroDeEntrada("rm_analisar_diagnostico: argumento ausente.");
        remix::analise::Rastro rastro;
        auto texto = analisarParaTexto(job, entrada, &rastro);
        nlohmann::json j = {{"escalares", rastro.escalares}, {"series", rastro.series}};
        *rastro_json = new RMTexto(j.dump());
        *analise_json = new RMTexto(std::move(texto));
    });
}

extern "C" RMStatus rm_harmonia_do_instrumental(RMMotor *, RMJob *job, const RMAudio *instrumental, RMAudio **harmonia, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (harmonia) *harmonia = nullptr;
        if (!instrumental || !harmonia) throw remix::ErroDeEntrada("rm_harmonia_do_instrumental: argumento ausente.");
        if (!instrumental->selado) throw remix::ErroDeEntrada("rm_harmonia_do_instrumental: o instrumental precisa estar selado.");
        remix::analise::ContextoDaAnalise ctx;
        if (job) {
            ctx.cancelamento = &job->cancelamento;
            ctx.progresso = &job->progresso;
        }
        auto saida = remix::analise::harmonia_do_instrumental(instrumental->audio, ctx);
        if (job) job->cancelamento.verificar();
        auto *r = new RMAudio(std::move(saida));
        r->selado = true;
        *harmonia = r;
    });
}
