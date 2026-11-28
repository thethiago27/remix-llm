// rm_audio_converter (tarefa 6.4): soxr HQ como o `soxr_hq` do librosa; canais = 1 faz a média dos canais, canais = 2 duplica o mono
// ou fica com os dois primeiros.
#include "comum/erros.hpp"
#include "dsp/reamostragem.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_audio_converter(RMJob *job, const RMAudio *entrada, double taxa, int32_t canais, RMAudio **saida, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (saida) *saida = nullptr;
        if (!entrada || !saida) throw remix::ErroDeEntrada("rm_audio_converter: entrada ou saída ausente.");
        if (job) job->cancelamento.verificar();
        auto convertido = remix::dsp::converter(entrada->audio, taxa, canais, job ? &job->cancelamento : nullptr);
        if (job) {
            job->cancelamento.verificar();
            job->progresso.informar(1.0, "conversão");
        }
        auto *r = new RMAudio(std::move(convertido));
        r->selado = true;  // o resultado de uma operação já nasce imutável
        *saida = r;
    });
}
