// F-SAT-NEURAL (v1/v2): campo `saturacao` (incluindo `bypass_below_hz`), pesos dual-mode e saturação de bus com proteção ChromaGlow.
#include "render/flags/sat_neural.hpp"

#include <algorithm>
#include <cmath>
#include <filesystem>
#include <string>
#include <utility>
#include <vector>

#include "comum/erros.hpp"
#include "dsp/filtros.hpp"
#include "ponte/dominio.hpp"
#include "comum/calibraveis.hpp"
#include "render/flags/sat_neural_v3.hpp"

namespace remix::flags {
namespace {

dsp::Sos lr4Saturacao(double corteHz, const std::string &tipo, double sr) {
    const auto bw2 = dsp::butter(2, {corteHz}, tipo, sr);
    dsp::Sos sos = bw2;
    sos.insert(sos.end(), bw2.begin(), bw2.end());
    return sos;
}

double energiaTotalBus(const Audio &bus) {
    double soma = 0.0;
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        const float *x = bus.canal(c);
        for (std::int64_t i = 0; i < bus.amostras; ++i) {
            soma += static_cast<double>(x[i]) * static_cast<double>(x[i]);
        }
    }
    return soma;
}

}  // namespace

using nlohmann::json;

std::string_view nome(PerfilDeSaturacao perfil) {
    switch (perfil) {
        case PerfilDeSaturacao::calor: return "calor";
        case PerfilDeSaturacao::fita: return "fita";
        case PerfilDeSaturacao::clube: return "clube";
    }
    return "fita";
}

SaturacaoDoPlano lerSaturacao(const json &plano, bool funk) {
    SaturacaoDoPlano lida;
    if (funk) {
        // no funk, no lugar da antiga F-GRAVE-SAT-MULTIBANDA (22/12/2026): os loops de baixo também saturam, com o sub limpo abaixo do crossover;
        // `buses` e `bypass_below_hz` do plano, quando vêm, mandam
        lida.baixo = true;
        lida.bypassBelowHz = calibraveis::GRAVE_SAT_CROSSOVER_HZ;
    }
    const auto campo = plano.is_object() ? plano.find("saturacao") : plano.end();
    if (!plano.is_object() || campo == plano.end() || campo->is_null()) return lida;
    if (!campo->is_object()) {
        throw ErroDeEntrada("Plano: saturacao precisa ser um objeto com 'perfil', 'drive', 'buses' e opcionalmente 'bypass_below_hz'.");
    }
    for (auto it = campo->begin(); it != campo->end(); ++it) {
        if (it.key() != "perfil" && it.key() != "drive" && it.key() != "buses" && it.key() != "bypass_below_hz") {
            throw ErroDeEntrada("Plano: saturacao só aceita 'perfil', 'drive', 'buses' e 'bypass_below_hz' (recebi '" + it.key() + "').");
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
    if (const auto v = campo->find("bypass_below_hz"); v != campo->end() && !v->is_null()) {
        if (!v->is_number() || v->is_boolean() || !std::isfinite(v->get<double>())) {
            throw ErroDeEntrada("Plano: saturacao.bypass_below_hz precisa ser 0 ou um número entre 30 e 250.");
        }
        const double hz = v->get<double>();
        if (hz != 0.0 && (hz < 30.0 || hz > 250.0)) {
            throw ErroDeEntrada("Plano: saturacao.bypass_below_hz precisa ser 0 ou um número entre 30 e 250.");
        }
        lida.bypassBelowHz = hz;
    }
    return lida;
}

std::optional<SaturacaoNeural> prepararSaturacaoNeural(FlagsDoRender &flags, const json &opcoes, const json &plano, bool funk) {
    conferirSaturacaoV3(flags, opcoes);
    if (!flags.ligada(F_SAT_NEURAL)) return std::nullopt;
    SaturacaoNeural saturacao{lerSaturacao(plano, funk), nullptr};
    const auto ignorar = [&](const std::string &motivo) {
        std::erase(flags.efetivas, std::string(F_SAT_NEURAL));
        flags.avisos.push_back("Flag " + std::string(F_SAT_NEURAL) + " ignorada: " + motivo + ".");
        conferirSaturacaoV3(flags, opcoes);  // sem ela, a v3 também sai, com o aviso dela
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

void saturarBus(Audio &bus, const SaturacaoNeural &saturacao, int sr) {
    const double soma = energiaTotalBus(bus);
    const double total = static_cast<double>(bus.canais) * static_cast<double>(bus.amostras);
    if (total <= 0.0 || soma <= 0.0 || !std::isfinite(soma)) return;
    const double rms = std::sqrt(soma / total);
    // Piso de silêncio: uma cauda denormal de reverb/biquad (RMS abaixo de -180 dBFS) fica intacta.
    if (rms < 1e-9) return;

    const double fs = (bus.taxa > 0.0) ? bus.taxa : static_cast<double>(sr);
    const double fc = saturacao.plano.bypassBelowHz;
    const bool usarDcBlocker = (saturacao.modelo->versao() >= 2) || (fc > 0.0);
    const float drive = static_cast<float>(saturacao.plano.drive);

    if (fc <= 0.0) {
        // Caminho full-band: no v1 (sem DC blocker), mantém comportamento bit a bit idêntico ao contrato original.
        const auto entrada = static_cast<float>(std::pow(10.0, NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS / 20.0) / rms);
        const auto dc5 = usarDcBlocker ? dsp::butter(2, {5.0}, "highpass", fs) : dsp::Sos{};
        double somaDepois = 0.0;
        for (std::int32_t c = 0; c < bus.canais; ++c) {
            float *x = bus.canal(c);
            for (std::int64_t i = 0; i < bus.amostras; ++i) x[i] *= entrada;
            saturacao.modelo->processar(x, bus.amostras, drive);
            if (usarDcBlocker) {
                std::vector<double> xd(x, x + bus.amostras);
                const auto yd = dsp::sosfilt(dc5, xd.data(), xd.size());
                for (std::int64_t i = 0; i < bus.amostras; ++i) x[i] = static_cast<float>(yd[static_cast<std::size_t>(i)]);
            }
            for (std::int64_t i = 0; i < bus.amostras; ++i) somaDepois += static_cast<double>(x[i]) * static_cast<double>(x[i]);
        }
        if (somaDepois <= 0.0 || !std::isfinite(somaDepois)) return;
        const auto volta = static_cast<float>(std::sqrt(soma / somaDepois));
        for (std::int32_t c = 0; c < bus.canais; ++c) {
            float *x = bus.canal(c);
            for (std::int64_t i = 0; i < bus.amostras; ++i) x[i] *= volta;
        }
        return;
    }

    // Caminho Bypass Below (crossover LR4 causal + saturação só na banda > fc + DC blocker 5 Hz + compensação de RMS).
    const double corteSeguro = std::clamp(fc, 30.0, std::min(250.0, 0.40 * fs));
    const auto lp4 = lr4Saturacao(corteSeguro, "lowpass", fs);
    const auto hp4 = lr4Saturacao(corteSeguro, "highpass", fs);
    const auto dc5 = dsp::butter(2, {5.0}, "highpass", fs);

    std::vector<std::vector<double>> subCanais(static_cast<std::size_t>(bus.canais));
    std::vector<std::vector<float>> altoCanais(static_cast<std::size_t>(bus.canais));
    double somaAlto = 0.0;
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        const float *x = bus.canal(c);
        std::vector<double> xd(x, x + bus.amostras);
        subCanais[static_cast<std::size_t>(c)] = dsp::sosfilt(lp4, xd.data(), xd.size());
        const auto altoD = dsp::sosfilt(hp4, xd.data(), xd.size());
        auto &altoF = altoCanais[static_cast<std::size_t>(c)];
        altoF.resize(static_cast<std::size_t>(bus.amostras));
        for (std::int64_t i = 0; i < bus.amostras; ++i) {
            const double v = altoD[static_cast<std::size_t>(i)];
            altoF[static_cast<std::size_t>(i)] = static_cast<float>(v);
            somaAlto += v * v;
        }
    }

    const double rmsAlto = std::sqrt(somaAlto / total);
    if (rmsAlto < 1e-9 || !std::isfinite(somaAlto)) return;

    const auto entradaAlto = static_cast<float>(std::pow(10.0, NIVEL_DE_ENTRADA_DA_SATURACAO_DBFS / 20.0) / rmsAlto);
    double somaAltoDepois = 0.0;
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        auto &altoF = altoCanais[static_cast<std::size_t>(c)];
        for (float &v : altoF) v *= entradaAlto;
        saturacao.modelo->processar(altoF.data(), bus.amostras, drive);
        std::vector<double> yd(altoF.begin(), altoF.end());
        const auto semDc = dsp::sosfilt(dc5, yd.data(), yd.size());
        for (std::int64_t i = 0; i < bus.amostras; ++i) {
            const double v = semDc[static_cast<std::size_t>(i)];
            altoF[static_cast<std::size_t>(i)] = static_cast<float>(v);
            somaAltoDepois += v * v;
        }
    }
    if (somaAltoDepois <= 0.0 || !std::isfinite(somaAltoDepois)) return;

    const double voltaAlto = std::sqrt(somaAlto / somaAltoDepois);
    double somaTotalDepois = 0.0;
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *out = bus.canal(c);
        const auto &sub = subCanais[static_cast<std::size_t>(c)];
        const auto &alto = altoCanais[static_cast<std::size_t>(c)];
        for (std::int64_t i = 0; i < bus.amostras; ++i) {
            const double y = sub[static_cast<std::size_t>(i)] + static_cast<double>(alto[static_cast<std::size_t>(i)]) * voltaAlto;
            out[i] = static_cast<float>(y);
            somaTotalDepois += y * y;
        }
    }
    if (somaTotalDepois > 0.0 && std::isfinite(somaTotalDepois)) {
        const auto voltaTotal = static_cast<float>(std::sqrt(soma / somaTotalDepois));
        for (std::int32_t c = 0; c < bus.canais; ++c) {
            float *out = bus.canal(c);
            for (std::int64_t i = 0; i < bus.amostras; ++i) out[i] *= voltaTotal;
        }
    }
}

void registrar_sat_neural(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SAT_NEURAL);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3, 6};
    flag.buses = {"bateria", "baixo", "master"};
    flag.camposDaRaiz = {"saturacao"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
