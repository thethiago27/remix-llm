// rm_exportar_midi (tarefa 15.8): grava o SMF do plano num temporário e renomeia.
#include "comum/erros.hpp"
#include "midi/midi.hpp"
#include "ponte/dominio.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_exportar_midi(const char *analise_json, const char *plano_json, const char *caminho, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (!analise_json || !plano_json || !caminho) throw remix::ErroDeEntrada("rm_exportar_midi: argumento ausente.");
        const auto analise = remix::lerAnaliseJSON(analise_json);
        const auto plano = remix::lerPlanoJSON(plano_json);
        if (plano.secoes.empty() || !(plano.bpm > 0.0)) throw remix::ErroDeEntrada("rm_exportar_midi: plano sem seções ou com BPM inválido.");
        for (const auto &secao : plano.secoes) {
            if (secao.compassos <= 0 || secao.baixo.graus.empty()) throw remix::ErroDeEntrada("rm_exportar_midi: seção '" + secao.nome + "' inválida.");
            if (!secao.fonte.empty() && !analise.secao(secao.fonte)) throw remix::ErroDeEntrada("rm_exportar_midi: fonte inexistente na seção '" + secao.nome + "'.");
        }
        remix::exportarMidi(plano, analise, caminho);
    });
}
