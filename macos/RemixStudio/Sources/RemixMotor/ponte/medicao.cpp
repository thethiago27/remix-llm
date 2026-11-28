// rm_medir_audio (tarefa 9.4): mede um áudio qualquer. Por enquanto só `lufs_integrado` (o que o preparo do A/B precisa); as métricas v2
// (Momentary, Short-term, LRA, true peak...) entram na fase Q1 com o mesmo formato de saída.
#include <algorithm>
#include <string>

#include "comum/erros.hpp"
#include "metricas/lufs.hpp"
#include "ponte/protecao.hpp"
#include "terceiros/nlohmann/json.hpp"

extern "C" RMStatus rm_medir_audio(RMMotor *, RMJob *job, const RMAudio *audio, const char *opcoes_json, RMTexto **metricas_json,
                                   RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (metricas_json) *metricas_json = nullptr;
        if (!audio || !metricas_json) throw remix::ErroDeEntrada("rm_medir_audio: áudio ou saída ausente.");
        if (!audio->selado) throw remix::ErroDeEntrada("rm_medir_audio: o áudio precisa estar selado.");
        if (job) job->cancelamento.verificar();

        nlohmann::json opcoes = nlohmann::json::object();
        if (opcoes_json && *opcoes_json) {
            opcoes = nlohmann::json::parse(opcoes_json, nullptr, /*exceptions=*/false);
            if (!opcoes.is_object()) throw remix::ErroDeEntrada("rm_medir_audio: opcoes_json não é um objeto JSON válido.");
        }
        std::vector<std::string> pedidas = {"lufs_integrado"};  // sem lista, o padrão é a única métrica que existe hoje
        if (opcoes.contains("metricas")) {
            if (!opcoes["metricas"].is_array()) throw remix::ErroDeEntrada("rm_medir_audio: 'metricas' precisa ser uma lista.");
            pedidas = opcoes["metricas"].get<std::vector<std::string>>();
        }
        for (const auto &nome : pedidas)
            if (nome != "lufs_integrado") throw remix::ErroDeEntrada("Métrica ainda não implementada: " + nome + ".");

        const auto &a = audio->audio;
        if (a.canais < 1 || a.canais > 5) throw remix::ErroDeEntrada("Só é possível medir áudio com 1 a 5 canais.");
        if (static_cast<double>(a.amostras) < 0.4 * a.taxa) throw remix::ErroDeEntrada("Áudio curto demais para medir loudness (mínimo de 0,4 s).");

        nlohmann::json saida = nlohmann::json::object();
        const auto lufs = remix::lufs_integrado(a);  // nullopt: silêncio (o -inf do pyloudnorm)
        saida["lufs_integrado"] = lufs ? nlohmann::json(*lufs) : nlohmann::json(nullptr);
        if (job) job->progresso.informar(1.0, "medição");
        *metricas_json = new RMTexto(saida.dump());
    });
}
