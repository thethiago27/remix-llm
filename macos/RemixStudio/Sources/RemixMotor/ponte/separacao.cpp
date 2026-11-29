// rm_separar (tarefa 25.2): htdemucs de 4 stems pelo demucs.cpp. Os pesos já chegam verificados por SHA-256 (GerenciadorDePesos).
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"
#include "separacao/separacao.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace {

remix::separacao::OpcoesDaSeparacao lerOpcoes(const char *opcoes_json) {
    remix::separacao::OpcoesDaSeparacao opcoes;
    if (!opcoes_json || !*opcoes_json) return opcoes;
    nlohmann::json j;
    try {
        j = nlohmann::json::parse(opcoes_json);
    } catch (const nlohmann::json::exception &) {
        throw remix::ErroDeEntrada("rm_separar: opções em JSON inválido.");
    }
    if (!j.is_object()) throw remix::ErroDeEntrada("rm_separar: as opções precisam ser um objeto JSON.");
    if (j.contains("segmentos")) {
        if (!j["segmentos"].is_number_integer() || j["segmentos"].get<long long>() < 1 || j["segmentos"].get<long long>() > 64)
            throw remix::ErroDeEntrada("rm_separar: \"segmentos\" precisa ser um inteiro de 1 a 64.");
        opcoes.segmentos = static_cast<int>(j["segmentos"].get<long long>());
    }
    if (j.contains("blas_multithread")) {
        if (!j["blas_multithread"].is_boolean()) throw remix::ErroDeEntrada("rm_separar: \"blas_multithread\" precisa ser true ou false.");
        opcoes.blasMultithread = j["blas_multithread"].get<bool>();
    }
    return opcoes;
}

}  // namespace

extern "C" RMStatus rm_separar(RMMotor *, RMJob *job, const char *caminho_pesos, const RMAudio *mix, const char *opcoes_json,
                               RMAudio *stems[4], RMTexto **erro) noexcept {
    if (stems) {
        for (int i = 0; i < 4; ++i) stems[i] = nullptr;
    }
    return remix::proteger(erro, [&] {
        if (!caminho_pesos || !*caminho_pesos || !mix || !stems) throw remix::ErroDeEntrada("rm_separar: argumento ausente.");
        if (!mix->selado) throw remix::ErroDeEntrada("rm_separar: o mix precisa estar selado.");
        const auto opcoes = lerOpcoes(opcoes_json);
        remix::separacao::ContextoDaSeparacao ctx;
        if (job) {
            ctx.cancelamento = &job->cancelamento;
            ctx.progresso = &job->progresso;
            job->cancelamento.verificar();
        }
        if (mix->audio.canais != 2 || mix->audio.taxa != remix::separacao::TAXA)
            throw remix::ErroDeEntrada("rm_separar: o mix precisa ser estéreo a 44.100 Hz.");
        const auto pesos = remix::separacao::carregarPesos(caminho_pesos);
        auto separados = remix::separacao::separar(pesos, mix->audio, opcoes, ctx);
        std::array<std::unique_ptr<RMAudio>, 4> saida;
        for (std::size_t i = 0; i < 4; ++i) {
            saida[i] = std::make_unique<RMAudio>(std::move(separados[i]));
            saida[i]->selado = true;
        }
        for (std::size_t i = 0; i < 4; ++i) stems[i] = saida[i].release();  // só depois de tudo pronto: erro deixa os quatro NULL
    });
}
