// rm_medir_audio (tarefas 9.4 e 30.3): mede um áudio qualquer, por exemplo um remix.wav do Python numa sessão A/B, e devolve o
// `metricas-v2.json` do Modelo 8: {"versao": 1, "global": {...}, "secoes": [...]}, só com as métricas pedidas.
// Opções: {"metricas": ["lufs_integrado", "momentary", "short_term", "true_peak", "plr", "lra", "bandas", "impacto", "emendas",
// "ataques"], "secoes": [{"nome": "drop_1", "compassos": 8}, ...], "grade": {"bpm": 120, "inicio_s": 0, "swing": 0}}.
// Sem "metricas", só o LUFS integrado (o que o preparo do A/B usa). As seções são consecutivas desde o compasso 0 da grade.
#include <string>

#include "comum/erros.hpp"
#include "metricas/v2/render.hpp"
#include "ponte/protecao.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace {

using nlohmann::json;
using remix::ErroDeEntrada;

remix::v2::PedidoDeMedicao lerPedido(const char *opcoes_json, double taxa) {
    json opcoes = json::object();
    if (opcoes_json && *opcoes_json) {
        opcoes = json::parse(opcoes_json, nullptr, /*allow_exceptions=*/false);
        if (!opcoes.is_object()) throw ErroDeEntrada("rm_medir_audio: opcoes_json não é um objeto JSON válido.");
    }
    remix::v2::PedidoDeMedicao pedido;
    if (opcoes.contains("metricas")) {
        if (!opcoes["metricas"].is_array()) throw ErroDeEntrada("rm_medir_audio: 'metricas' precisa ser uma lista.");
        pedido.metricas.clear();
        for (const auto &item : opcoes["metricas"]) {
            if (!item.is_string()) throw ErroDeEntrada("rm_medir_audio: cada métrica é um texto.");
            const auto nome = item.get<std::string>();
            const auto metrica = remix::v2::metricaPeloNome(nome);
            if (!metrica) throw ErroDeEntrada("Métrica desconhecida: " + nome + ".");
            pedido.metricas.push_back(*metrica);
        }
    }
    if (opcoes.contains("grade")) {
        const auto &g = opcoes["grade"];
        if (!g.is_object() || !g.contains("bpm") || !g["bpm"].is_number()) throw ErroDeEntrada("rm_medir_audio: 'grade' precisa de 'bpm'.");
        pedido.grade.bpm = g["bpm"].get<double>();
        pedido.grade.inicioS = g.contains("inicio_s") && g["inicio_s"].is_number() ? g["inicio_s"].get<double>() : 0.0;
        pedido.grade.swing = g.contains("swing") && g["swing"].is_number() ? g["swing"].get<double>() : 0.0;
        if (!(pedido.grade.bpm > 0.0) || !(pedido.grade.inicioS >= 0.0) || !(pedido.grade.swing >= 0.0 && pedido.grade.swing < 1.0)) {
            throw ErroDeEntrada("rm_medir_audio: a grade precisa de bpm positivo, inicio_s maior ou igual a 0 e swing em [0, 1).");
        }
        pedido.grade.taxa = taxa;
        pedido.temGrade = true;
    }
    if (opcoes.contains("secoes")) {
        if (!opcoes["secoes"].is_array()) throw ErroDeEntrada("rm_medir_audio: 'secoes' precisa ser uma lista.");
        if (!pedido.temGrade) throw ErroDeEntrada("rm_medir_audio: 'secoes' precisa de 'grade'.");
        int inicio = 0;
        for (const auto &s : opcoes["secoes"]) {
            if (!s.is_object() || !s.contains("nome") || !s["nome"].is_string() || !s.contains("compassos") || !s["compassos"].is_number_integer() ||
                s["compassos"].get<int>() <= 0) {
                throw ErroDeEntrada("rm_medir_audio: cada seção precisa de 'nome' e de 'compassos' inteiro positivo.");
            }
            const int compassos = s["compassos"].get<int>();
            pedido.secoes.push_back({s["nome"].get<std::string>(), inicio, compassos, true});
            inicio += compassos;
        }
    }
    return pedido;
}

}  // namespace

extern "C" RMStatus rm_medir_audio(RMMotor *, RMJob *job, const RMAudio *audio, const char *opcoes_json, RMTexto **metricas_json,
                                   RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (metricas_json) *metricas_json = nullptr;
        if (!audio || !metricas_json) throw ErroDeEntrada("rm_medir_audio: áudio ou saída ausente.");
        if (!audio->selado) throw ErroDeEntrada("rm_medir_audio: o áudio precisa estar selado.");
        const remix::Cancelamento *cancelamento = job ? &job->cancelamento : nullptr;
        if (cancelamento) cancelamento->verificar();

        const auto &a = audio->audio;
        const auto pedido = lerPedido(opcoes_json, a.taxa);
        if (a.canais < 1 || a.canais > 5) throw ErroDeEntrada("Só é possível medir áudio com 1 a 5 canais.");
        if (static_cast<double>(a.amostras) < 0.4 * a.taxa) throw ErroDeEntrada("Áudio curto demais para medir loudness (mínimo de 0,4 s).");

        const auto saida = remix::v2::medirAudio(a, pedido, cancelamento);
        if (cancelamento) cancelamento->verificar();
        if (job) job->progresso.informar(1.0, "medição");
        *metricas_json = new RMTexto(saida.dump());
    });
}
