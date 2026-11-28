// rm_gerar_musica_teste (tarefa 6.10): a música de web._gerar_musica_demo, com mix e os 4 stems (drums, bass, other, vocals).
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"
#include "teste/musica_de_teste.hpp"

extern "C" RMStatus rm_gerar_musica_teste(RMJob *job, RMAudio **mix, RMAudio *stems[4], RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (mix) *mix = nullptr;
        if (stems)
            for (int i = 0; i < 4; ++i) stems[i] = nullptr;
        if (!mix || !stems) throw remix::ErroDeEntrada("rm_gerar_musica_teste: saídas ausentes.");
        auto musica = remix::teste::gerar_musica_de_teste(job ? &job->cancelamento : nullptr, job ? &job->progresso : nullptr);
        auto selado = [](remix::Audio &&a) {
            auto *r = new RMAudio(std::move(a));
            r->selado = true;
            return r;
        };
        RMAudio *saidas[5] = {nullptr, nullptr, nullptr, nullptr, nullptr};
        try {
            saidas[0] = selado(std::move(musica.mix));
            for (int i = 0; i < 4; ++i) saidas[i + 1] = selado(std::move(musica.stems[static_cast<std::size_t>(i)]));
        } catch (...) {
            for (auto *s : saidas) delete s;
            throw;
        }
        *mix = saidas[0];
        for (int i = 0; i < 4; ++i) stems[i] = saidas[i + 1];
    });
}
