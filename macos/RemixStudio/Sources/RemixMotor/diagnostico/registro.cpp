#include "diagnostico/registro.hpp"

namespace remix::diagnostico {

__attribute__((weak)) void registrar_dominio(Registro &) {}
__attribute__((weak)) void registrar_efeitos(Registro &) {}
__attribute__((weak)) void registrar_render(Registro &) {}
__attribute__((weak)) void registrar_instrumentos(Registro &) {}
__attribute__((weak)) void registrar_librosa(Registro &) {}
__attribute__((weak)) void registrar_chops(Registro &) {}
__attribute__((weak)) void registrar_analise(Registro &) {}

const Registro &registro() {
    static const Registro tabela = [] {
        Registro r;
        registrar_comum(r);
        registrar_calibraveis(r);
        registrar_vendor(r);
        registrar_dsp(r);
        registrar_lufs(r);
        registrar_sintese(r);
        registrar_fft(r);
        registrar_dominio(r);
        registrar_efeitos(r);
        registrar_render(r);
        registrar_instrumentos(r);
        registrar_librosa(r);
        registrar_chops(r);
        registrar_analise(r);
        registrar_separacao(r);
        return r;
    }();
    return tabela;
}

}  // namespace remix::diagnostico

#include "comum/erros.hpp"
#include "ponte/protecao.hpp"

extern "C" RMStatus rm_diagnostico(RMMotor *motor, const char *primitiva, const char *parametros_json, const RMAudio *entrada,
                                   RMTexto **saida_json, RMAudio **saida_audio, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (saida_json) *saida_json = nullptr;
        if (saida_audio) *saida_audio = nullptr;
        if (!primitiva) throw remix::ErroDeEntrada("rm_diagnostico: primitiva ausente.");
        const auto &tabela = remix::diagnostico::registro();
        const auto achada = tabela.find(primitiva);
        if (achada == tabela.end()) throw remix::ErroDeEntrada(std::string("rm_diagnostico: primitiva desconhecida '") + primitiva + "'.");
        nlohmann::json parametros = nlohmann::json::object();
        if (parametros_json && *parametros_json) {
            try {
                parametros = nlohmann::json::parse(parametros_json);
            } catch (const nlohmann::json::exception &e) {
                throw remix::ErroDeEntrada(std::string("rm_diagnostico: JSON inválido: ") + e.what());
            }
        }
        remix::diagnostico::Contexto ctx{motor, parametros, entrada ? &entrada->audio : nullptr};
        try {
            achada->second(ctx);
        } catch (const nlohmann::json::exception &e) {
            throw remix::ErroDeEntrada(std::string("rm_diagnostico: parâmetros inválidos: ") + e.what());
        }
        if (saida_json) *saida_json = new RMTexto(ctx.saida.dump());
        if (saida_audio && ctx.audio_saida) *saida_audio = new RMAudio(std::move(*ctx.audio_saida));
    });
}
