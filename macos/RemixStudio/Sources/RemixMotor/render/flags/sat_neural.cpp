// F-SAT-NEURAL (tarefa 47.9): o campo `saturacao`, os pesos, a precedência sobre a F-GRAVE-SAT-MULTIBANDA e a saturação de um bus.
#include "render/flags/sat_neural.hpp"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <string>
#include <utility>

#include "comum/erros.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/grave_sat.hpp"

namespace remix::flags {

using nlohmann::json;

std::string_view nome(PerfilDeSaturacao perfil) {
    switch (perfil) {
        case PerfilDeSaturacao::calor: return "calor";
        case PerfilDeSaturacao::fita: return "fita";
        case PerfilDeSaturacao::clube: return "clube";
    }
    return "fita";
}

SaturacaoDoPlano lerSaturacao(const json &plano) {
    SaturacaoDoPlano lida;
    const auto campo = plano.is_object() ? plano.find("saturacao") : plano.end();
    if (!plano.is_object() || campo == plano.end() || campo->is_null()) return lida;
    if (!campo->is_object()) throw ErroDeEntrada("Plano: saturacao precisa ser um objeto com 'perfil', 'drive' e 'buses'.");
    for (auto it = campo->begin(); it != campo->end(); ++it) {
        if (it.key() != "perfil" && it.key() != "drive" && it.key() != "buses") {
            throw ErroDeEntrada("Plano: saturacao só aceita 'perfil', 'drive' e 'buses' (recebi '" + it.key() + "').");
        }
    }
    if (const auto v = campo->find("perfil"); v != campo->end() && !v->is_null()) {
        if (*v == "calor") lida.perfil = PerfilDeSaturacao::calor;
        else if (*v == "fita") lida.perfil = PerfilDeSaturacao::fita;
        else if (*v == "clube") lida.perfil = PerfilDeSaturacao::clube;
        else throw ErroDeEntrada("Plano: saturacao.perfil aceita calor, fita ou clube.");
    }
    if (const auto v = campo->find("drive"); v != campo->end() && !v->is_null()) {
        if (!v->is_number() || v->is_boolean() || !std::isfinite(v->get<double>()) || v->get<double>() < 0.0 || v->get<double>() > 1.0) {
            throw ErroDeEntrada("Plano: saturacao.drive precisa ser um número entre 0 e 1.");
        }
        lida.drive = v->get<double>();
    }
    if (const auto v = campo->find("buses"); v != campo->end() && !v->is_null()) {
        const std::string formato = "Plano: saturacao.buses precisa ser uma lista não vazia, sem repetição, de bateria, baixo e master.";
        if (!v->is_array() || v->empty()) throw ErroDeEntrada(formato);
        lida.bateria = lida.baixo = lida.master = false;
        for (const auto &bus : *v) {
            bool *marcado = nullptr;
            if (bus == "bateria") marcado = &lida.bateria;
            else if (bus == "baixo") marcado = &lida.baixo;
            else if (bus == "master") marcado = &lida.master;
            if (!marcado || *marcado) throw ErroDeEntrada(formato);
            *marcado = true;
        }
    }
    return lida;
}

std::optional<SaturacaoNeural> prepararSaturacaoNeural(FlagsDoRender &flags, const json &opcoes, const json &plano) {
    if (!flags.ligada(F_SAT_NEURAL)) return std::nullopt;
    SaturacaoNeural saturacao{lerSaturacao(plano), nullptr};
    const auto ignorar = [&](const std::string &motivo) {
        std::erase(flags.efetivas, std::string(F_SAT_NEURAL));
        flags.avisos.push_back("Flag " + std::string(F_SAT_NEURAL) + " ignorada: " + motivo + ".");
        return std::nullopt;
    };
    const auto pesos = opcoes.find("pesos_saturacao");
    if (pesos == opcoes.end() || pesos->is_null()) return ignorar("pesos de saturação neural não instalados");
    if (!pesos->is_string()) {
        throw ErroDeEntrada("opcoes_render.json: 'pesos_saturacao' precisa ser o caminho da pasta dos modelos de saturação, não " + pesos->dump() + ".");
    }
    const std::string perfil(nome(saturacao.plano.perfil));
    const std::filesystem::path caminho = std::filesystem::path(pesos->get<std::string>()) / (perfil + ".mlmodelc");
    std::error_code semErro;
    if (!std::filesystem::is_directory(caminho, semErro)) return ignorar("os pesos de saturação neural não têm o perfil " + perfil);
    std::string erro;
    std::unique_ptr<efeitos::SaturacaoBNNS> modelo = efeitos::SaturacaoBNNS::abrir(caminho.string(), erro);
    if (!modelo) return ignorar("o modelo do perfil " + perfil + " não abriu (" + erro + ")");
    saturacao.modelo = std::move(modelo);
    return saturacao;
}

void darPrecedenciaASaturacaoNeural(FlagsDoRender &flags, const Plano &plano, const SaturacaoDoPlano &saturacao) {
    if (plano.kit != Kit::funk || !flags.ligada(F_SAT_NEURAL) || !flags.ligada(F_GRAVE_SAT_MULTIBANDA)) return;
    if (!saturacao.bateria || !saturacao.baixo) return;
    std::erase(flags.efetivas, std::string(F_GRAVE_SAT_MULTIBANDA));
    flags.avisos.push_back("Flag " + std::string(F_GRAVE_SAT_MULTIBANDA) + " ignorada: a " + std::string(F_SAT_NEURAL) +
                           " satura a bateria e o baixo no lugar dela.");
}

void saturarBus(Audio &bus, const SaturacaoNeural &saturacao) {
    double soma = 0.0;
    for (int32_t c = 0; c < bus.canais; ++c) {
        const float *x = bus.canal(c);
        for (int64_t i = 0; i < bus.amostras; ++i) soma += static_cast<double>(x[i]) * x[i];
    }
    const double total = static_cast<double>(bus.canais) * static_cast<double>(bus.amostras);
    if (total <= 0.0 || soma <= 0.0 || !std::isfinite(soma)) return;
    const double rms = std::sqrt(soma / total);
    // Piso de silêncio: uma cauda denormal de reverb/biquad (RMS abaixo de ~3.7e-40) faria a entrada estourar para +inf ao virar float
    // e 0 * inf virar NaN em cada amostra zerada, que o TCN propagaria até o portão V-NAO-FINITO. Abaixo do piso (-180 dBFS), o bus fica
    // como está.
    if (rms < 1e-9) return;
    const auto entrada = static_cast<float>(std::pow(10.0, NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS / 20.0) / rms);
    double somaDepois = 0.0;
    for (int32_t c = 0; c < bus.canais; ++c) {
        float *x = bus.canal(c);
        for (int64_t i = 0; i < bus.amostras; ++i) x[i] *= entrada;
        saturacao.modelo->processar(x, bus.amostras, static_cast<float>(saturacao.plano.drive));
        for (int64_t i = 0; i < bus.amostras; ++i) somaDepois += static_cast<double>(x[i]) * x[i];
    }
    if (somaDepois <= 0.0) return;
    const auto volta = static_cast<float>(std::sqrt(soma / somaDepois));
    for (int32_t c = 0; c < bus.canais; ++c) {
        float *x = bus.canal(c);
        for (int64_t i = 0; i < bus.amostras; ++i) x[i] *= volta;
    }
}

void registrar_sat_neural(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SAT_NEURAL);
    flag.sintomas = {3, 6};
    flag.buses = {"bateria", "baixo", "master"};
    flag.camposDaRaiz = {"saturacao"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
