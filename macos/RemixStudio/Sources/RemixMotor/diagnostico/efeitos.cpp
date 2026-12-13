// Primitivas de diagnóstico do módulo efeitos/ para `rm_diagnostico`.
#include "diagnostico/registro.hpp"

#include <memory>
#include <string>

#include "comum/erros.hpp"
#include "efeitos/efeitos.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

const Audio &exigir_entrada(const Contexto &c, const char *nome) {
    if (!c.entrada) {
        throw ErroDeEntrada(std::string(nome) + ": áudio de entrada ausente.");
    }
    return *c.entrada;
}

efeitos::ModoLadder modo_ladder_de(const std::string &nome) {
    if (nome == "LPF12" || nome == "Mode.LPF12") return efeitos::ModoLadder::LPF12;
    if (nome == "HPF12" || nome == "Mode.HPF12") return efeitos::ModoLadder::HPF12;
    if (nome == "BPF12" || nome == "Mode.BPF12") return efeitos::ModoLadder::BPF12;
    if (nome == "LPF24" || nome == "Mode.LPF24") return efeitos::ModoLadder::LPF24;
    if (nome == "HPF24" || nome == "Mode.HPF24") return efeitos::ModoLadder::HPF24;
    if (nome == "BPF24" || nome == "Mode.BPF24") return efeitos::ModoLadder::BPF24;
    throw ErroDeEntrada("LadderFilter: modo desconhecido '" + nome + "'.");
}

efeitos::SalaFDN sala_fdn_de(const std::string &nome) {
    if (nome == "vocal_hall") return efeitos::SalaFDN::vocalHall;
    if (nome == "chamber") return efeitos::SalaFDN::chamber;
    if (nome == "room") return efeitos::SalaFDN::room;
    if (nome == "dense_room") return efeitos::SalaFDN::denseRoom;
    if (nome == "airy") return efeitos::SalaFDN::airy;
    throw ErroDeEntrada("ReverbFDN: sala desconhecida '" + nome + "'.");
}

efeitos::CircuitoCompressor circuito_comp_de(const std::string &nome) {
    if (nome == "digital") return efeitos::CircuitoCompressor::digital;
    if (nome == "opto") return efeitos::CircuitoCompressor::opto;
    if (nome == "vca_hermite" || nome == "vcaHermite") return efeitos::CircuitoCompressor::vcaHermite;
    if (nome == "fet") return efeitos::CircuitoCompressor::fet;
    throw ErroDeEntrada("CompressorEstudio: circuito desconhecido '" + nome + "'.");
}

efeitos::ModoLinkEstereo link_comp_de(const std::string &nome) {
    if (nome == "independente") return efeitos::ModoLinkEstereo::independente;
    if (nome == "max") return efeitos::ModoLinkEstereo::max;
    if (nome == "rms_sum" || nome == "rmsSum") return efeitos::ModoLinkEstereo::rmsSum;
    throw ErroDeEntrada("CompressorEstudio: link desconhecido '" + nome + "'.");
}

efeitos::DistorcaoCompressor distorcao_comp_de(const std::string &nome) {
    if (nome == "off") return efeitos::DistorcaoCompressor::off;
    if (nome == "soft") return efeitos::DistorcaoCompressor::soft;
    if (nome == "hard") return efeitos::DistorcaoCompressor::hard;
    throw ErroDeEntrada("CompressorEstudio: distorção desconhecida '" + nome + "'.");
}

float param_float(const json &p, const char *chave1, const char *chave2, float padrao) {
    if (p.contains(chave1)) return p.at(chave1).get<float>();
    if (chave2 && p.contains(chave2)) return p.at(chave2).get<float>();
    return padrao;
}

std::unique_ptr<efeitos::Efeito> construir_efeito(const json &p) {
    const std::string tipo = p.at("tipo").get<std::string>();
    if (tipo == "highpass" || tipo == "HighpassFilter") {
        return std::make_unique<efeitos::FiltroPassaAlta>(
            param_float(p, "cutoff_frequency_hz", "corte_hz", 50.0f));
    }
    if (tipo == "lowpass" || tipo == "LowpassFilter") {
        return std::make_unique<efeitos::FiltroPassaBaixa>(
            param_float(p, "cutoff_frequency_hz", "corte_hz", 50.0f));
    }
    if (tipo == "gain" || tipo == "Gain") {
        return std::make_unique<efeitos::Ganho>(
            param_float(p, "gain_db", "ganho_db", 1.0f));
    }
    if (tipo == "distortion" || tipo == "Distortion") {
        return std::make_unique<efeitos::Distorcao>(
            param_float(p, "drive_db", nullptr, 25.0f));
    }
    if (tipo == "delay" || tipo == "Delay") {
        return std::make_unique<efeitos::Delay>(
            param_float(p, "delay_seconds", "atraso_s", 0.5f),
            param_float(p, "feedback", nullptr, 0.0f),
            param_float(p, "mix", nullptr, 0.5f));
    }
    if (tipo == "compressor" || tipo == "Compressor") {
        return std::make_unique<efeitos::Compressor>(
            param_float(p, "threshold_db", nullptr, 0.0f),
            param_float(p, "ratio", nullptr, 1.0f),
            param_float(p, "attack_ms", nullptr, 1.0f),
            param_float(p, "release_ms", nullptr, 100.0f));
    }
    if (tipo == "reverb" || tipo == "Reverb") {
        efeitos::Reverb::Parametros rp;
        rp.room_size = param_float(p, "room_size", nullptr, 0.5f);
        rp.damping = param_float(p, "damping", nullptr, 0.5f);
        rp.wet_level = param_float(p, "wet_level", nullptr, 0.33f);
        rp.dry_level = param_float(p, "dry_level", nullptr, 0.4f);
        rp.width = param_float(p, "width", nullptr, 1.0f);
        rp.freeze_mode = param_float(p, "freeze_mode", nullptr, 0.0f);
        return std::make_unique<efeitos::Reverb>(rp);
    }
    if (tipo == "ladder" || tipo == "LadderFilter") {
        const std::string modo = p.contains("mode") ? p.at("mode").get<std::string>() : p.value("modo", std::string("LPF12"));
        return std::make_unique<efeitos::LadderFilter>(
            modo_ladder_de(modo),
            param_float(p, "cutoff_hz", "corte_hz", 200.0f),
            param_float(p, "resonance", "ressonancia", 0.0f),
            param_float(p, "drive", nullptr, 1.0f));
    }
    if (tipo == "limiter" || tipo == "BrickwallLimiter") {
        return std::make_unique<efeitos::BrickwallLimiter>(
            param_float(p, "ceiling_db", "teto_db", -1.0f),
            param_float(p, "release_ms", nullptr, 100.0f),
            param_float(p, "lookahead_ms", nullptr, 5.0f),
            p.value("true_peak", false));
    }
    throw ErroDeEntrada("efeito desconhecido: '" + tipo + "'.");
}

}  // namespace

void registrar_efeitos(Registro &r) {
    r["efeito_highpass"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_highpass");
        efeitos::FiltroPassaAlta f(param_float(c.parametros, "cutoff_frequency_hz", "corte_hz", 50.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, f, bloco, true));
    };

    r["efeito_lowpass"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_lowpass");
        efeitos::FiltroPassaBaixa f(param_float(c.parametros, "cutoff_frequency_hz", "corte_hz", 50.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, f, bloco, true));
    };

    r["efeito_gain"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_gain");
        efeitos::Ganho g(param_float(c.parametros, "gain_db", "ganho_db", 1.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, g, bloco, true));
    };

    r["efeito_distortion"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_distortion");
        efeitos::Distorcao d(param_float(c.parametros, "drive_db", nullptr, 25.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, d, bloco, true));
    };

    r["efeito_delay"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_delay");
        efeitos::Delay d(param_float(c.parametros, "delay_seconds", "atraso_s", 0.5f),
                         param_float(c.parametros, "feedback", nullptr, 0.0f),
                         param_float(c.parametros, "mix", nullptr, 0.5f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, d, bloco, true));
    };

    r["efeito_compressor"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_compressor");
        efeitos::Compressor comp(param_float(c.parametros, "threshold_db", nullptr, 0.0f),
                                 param_float(c.parametros, "ratio", nullptr, 1.0f),
                                 param_float(c.parametros, "attack_ms", nullptr, 1.0f),
                                 param_float(c.parametros, "release_ms", nullptr, 100.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, comp, bloco, true));
    };

    r["efeito_reverb"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_reverb");
        efeitos::Reverb::Parametros rp;
        rp.room_size = param_float(c.parametros, "room_size", nullptr, 0.5f);
        rp.damping = param_float(c.parametros, "damping", nullptr, 0.5f);
        rp.wet_level = param_float(c.parametros, "wet_level", nullptr, 0.33f);
        rp.dry_level = param_float(c.parametros, "dry_level", nullptr, 0.4f);
        rp.width = param_float(c.parametros, "width", nullptr, 1.0f);
        rp.freeze_mode = param_float(c.parametros, "freeze_mode", nullptr, 0.0f);
        efeitos::Reverb rev(rp);
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, rev, bloco, true));
    };

    r["efeito_ladder"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_ladder");
        const std::string modo = c.parametros.contains("mode")
                                     ? c.parametros.at("mode").get<std::string>()
                                     : c.parametros.value("modo", std::string("LPF12"));
        efeitos::LadderFilter lad(modo_ladder_de(modo),
                                  param_float(c.parametros, "cutoff_hz", "corte_hz", 200.0f),
                                  param_float(c.parametros, "resonance", "ressonancia", 0.0f),
                                  param_float(c.parametros, "drive", nullptr, 1.0f));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, lad, bloco, true));
    };

    r["efeito_cadeia"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_cadeia");
        efeitos::CadeiaOffline cadeia;
        for (const auto &item : c.parametros.at("efeitos")) {
            cadeia.adicionar(construir_efeito(item));
        }
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        const bool resetar = c.parametros.value("resetar", true);
        c.audio_saida = std::make_unique<Audio>(cadeia.processar(in, bloco, resetar));
    };

    r["ladder_varredura"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "ladder_varredura");
        const std::string modo = c.parametros.at("modo").get<std::string>();
        const float corte_ini = param_float(c.parametros, "corte_inicial_hz", "inicio_hz", 200.0f);
        const float ressonancia = param_float(c.parametros, "ressonancia", "resonance", 0.0f);
        const float drive = param_float(c.parametros, "drive", nullptr, 1.0f);
        const float inicio_hz = c.parametros.at("inicio_hz").get<float>();
        const float fim_hz = c.parametros.at("fim_hz").get<float>();
        const auto duracao = c.parametros.value<std::int64_t>("duracao_varredura", in.amostras);
        const auto bloco = c.parametros.value<std::int64_t>("bloco", 128);
        const auto crossfade = c.parametros.value<std::int64_t>("crossfade_fim", 0);

        efeitos::LadderFilter filtro(modo_ladder_de(modo), corte_ini, ressonancia, drive);
        c.audio_saida = std::make_unique<Audio>(
            efeitos::varrer_filtro_com_cauda(in, filtro, inicio_hz, fim_hz, duracao, bloco, crossfade));
    };

    r["limiter"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "limiter");
        efeitos::BrickwallLimiter lim(
            param_float(c.parametros, "ceiling_db", "teto_db", -1.0f),
            param_float(c.parametros, "release_ms", nullptr, 100.0f),
            param_float(c.parametros, "lookahead_ms", nullptr, 5.0f),
            c.parametros.value("true_peak", false));
        const auto bloco = c.parametros.value("bloco", efeitos::BLOCO_PADRAO);
        const bool resetar = c.parametros.value("resetar", true);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, lim, bloco, resetar));
        c.saida["latencia_amostras"] = lim.latencia_estimada();
    };

    r["efeito_reverb_fdn"] = [](Contexto &c) {
        const Audio &in = exigir_entrada(c, "efeito_reverb_fdn");
        const auto &p = c.parametros;
        efeitos::ParametrosFDN rp;
        if (p.contains("sala")) rp.sala = sala_fdn_de(p.at("sala").get<std::string>());
        rp.room_size = param_float(p, "room_size", nullptr, rp.room_size);
        rp.damping = param_float(p, "damping", nullptr, rp.damping);
        rp.wet_level = param_float(p, "wet_level", nullptr, rp.wet_level);
        rp.dry_level = param_float(p, "dry_level", nullptr, rp.dry_level);
        rp.dry_scale = param_float(p, "dry_scale", nullptr, rp.dry_scale);
        rp.wet_scale = param_float(p, "wet_scale", nullptr, rp.wet_scale);
        rp.width = param_float(p, "width", nullptr, rp.width);
        rp.pre_delay_ms = param_float(p, "pre_delay_ms", nullptr, rp.pre_delay_ms);
        rp.mono_maker_hz = param_float(p, "mono_maker_hz", nullptr, rp.mono_maker_hz);
        rp.mod_depth = param_float(p, "mod_depth", nullptr, rp.mod_depth);
        rp.mod_rate_hz = param_float(p, "mod_rate_hz", nullptr, rp.mod_rate_hz);
        efeitos::ReverbFDN rev(rp);
        const auto bloco = p.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, rev, bloco, true));
        c.saida["ganho_seco"] = rev.ganho_seco();
    };

    r["efeito_compressor_estudio"] = [](Contexto &c) {
        const auto &p = c.parametros;
        efeitos::ParametrosCompressorEstudio cp;
        if (p.contains("circuito")) cp.circuito = circuito_comp_de(p.at("circuito").get<std::string>());
        cp.threshold_db = param_float(p, "threshold_db", nullptr, cp.threshold_db);
        cp.ratio = param_float(p, "ratio", nullptr, cp.ratio);
        cp.attack_ms = param_float(p, "attack_ms", nullptr, cp.attack_ms);
        cp.release_ms = param_float(p, "release_ms", nullptr, cp.release_ms);
        cp.knee_db = param_float(p, "knee_db", nullptr, cp.knee_db);
        if (p.contains("link")) cp.link = link_comp_de(p.at("link").get<std::string>());
        if (p.contains("distorcao")) cp.distorcao = distorcao_comp_de(p.at("distorcao").get<std::string>());
        cp.mix = param_float(p, "mix", nullptr, cp.mix);
        cp.auto_release = p.value("auto_release", cp.auto_release);
        efeitos::CompressorEstudio comp(cp);
        if (p.contains("curva_db")) {
            json reducoes = json::array();
            for (const auto &v : p.at("curva_db")) {
                reducoes.push_back(comp.reducao_estatica_db(v.get<float>()));
            }
            c.saida["reducoes_db"] = std::move(reducoes);
            if (!c.entrada) return;
        }
        const Audio &in = exigir_entrada(c, "efeito_compressor_estudio");
        const auto bloco = p.value("bloco", efeitos::BLOCO_PADRAO);
        c.audio_saida = std::make_unique<Audio>(efeitos::processar_efeito(in, comp, bloco, true));
    };
}

}  // namespace remix::diagnostico
