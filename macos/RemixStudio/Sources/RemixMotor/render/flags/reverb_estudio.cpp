// F-REVERB-ESTUDIO: parsing de `plano.reverb`, presets musicais por bus e registro no catálogo.
#include "render/flags/reverb_estudio.hpp"

#include <cmath>
#include <string>

#include "comum/erros.hpp"

namespace remix::flags {

using nlohmann::json;

std::string_view nome(efeitos::SalaFDN sala) {
    switch (sala) {
        case efeitos::SalaFDN::vocalHall: return "vocal_hall";
        case efeitos::SalaFDN::chamber:   return "chamber";
        case efeitos::SalaFDN::room:      return "room";
        case efeitos::SalaFDN::denseRoom: return "dense_room";
        case efeitos::SalaFDN::airy:      return "airy";
    }
    return "vocal_hall";
}

ReverbDoPlano lerReverb(const json &plano) {
    ReverbDoPlano lido;
    const auto campo = plano.is_object() ? plano.find("reverb") : plano.end();
    if (!plano.is_object() || campo == plano.end() || campo->is_null()) return lido;
    if (!campo->is_object()) {
        throw ErroDeEntrada("Plano: reverb precisa ser um objeto com 'sala', 'pre_delay_ms' e/ou 'mono_maker_hz'.");
    }
    for (auto it = campo->begin(); it != campo->end(); ++it) {
        if (it.key() != "sala" && it.key() != "pre_delay_ms" && it.key() != "mono_maker_hz") {
            throw ErroDeEntrada("Plano: reverb só aceita 'sala', 'pre_delay_ms' e 'mono_maker_hz' (recebi '" + it.key() + "').");
        }
    }
    if (const auto v = campo->find("sala"); v != campo->end() && !v->is_null()) {
        if (*v == "vocal_hall") lido.sala = efeitos::SalaFDN::vocalHall;
        else if (*v == "chamber") lido.sala = efeitos::SalaFDN::chamber;
        else if (*v == "room") lido.sala = efeitos::SalaFDN::room;
        else if (*v == "dense_room") lido.sala = efeitos::SalaFDN::denseRoom;
        else if (*v == "airy") lido.sala = efeitos::SalaFDN::airy;
        else throw ErroDeEntrada("Plano: reverb.sala aceita vocal_hall, chamber, room, dense_room ou airy.");
    }
    if (const auto v = campo->find("pre_delay_ms"); v != campo->end() && !v->is_null()) {
        if (!v->is_number() || v->is_boolean() || !std::isfinite(v->get<double>()) ||
            v->get<double>() < 0.0 || v->get<double>() > 80.0) {
            throw ErroDeEntrada("Plano: reverb.pre_delay_ms precisa ser um número entre 0 e 80.");
        }
        lido.preDelayMs = static_cast<float>(v->get<double>());
    }
    if (const auto v = campo->find("mono_maker_hz"); v != campo->end() && !v->is_null()) {
        if (!v->is_number() || v->is_boolean() || !std::isfinite(v->get<double>())) {
            throw ErroDeEntrada("Plano: reverb.mono_maker_hz precisa ser 0 ou um número entre 40 e 250.");
        }
        const double hz = v->get<double>();
        if (hz != 0.0 && (hz < 40.0 || hz > 250.0)) {
            throw ErroDeEntrada("Plano: reverb.mono_maker_hz precisa ser 0 ou um número entre 40 e 250.");
        }
        lido.monoMakerHz = static_cast<float>(hz);
    }
    return lido;
}

efeitos::ParametrosFDN parametrosReverbVocalLeve(const ReverbDoPlano &config, float molhado) {
    efeitos::ParametrosFDN p;
    p.sala = config.sala.value_or(efeitos::SalaFDN::vocalHall);
    p.room_size = 0.42f;
    p.damping = 0.50f;
    p.wet_level = molhado;
    p.dry_level = 0.95f;
    p.dry_scale = 2.0f;  // paridade exata de ganho seco (1,90) com o Freeverb em tratarVocal / eco_no_vocal
    p.wet_scale = 2.0f;
    p.width = 1.0f;
    p.pre_delay_ms = config.preDelayMs.value_or(18.0f);
    p.mono_maker_hz = config.monoMakerHz.value_or(140.0f);
    p.mod_depth = 0.35f;
    p.mod_rate_hz = 0.60f;
    return p;
}

efeitos::ParametrosFDN parametrosReverbVocalDistante(const ReverbDoPlano &config) {
    efeitos::ParametrosFDN p;
    p.sala = efeitos::SalaFDN::airy;
    p.room_size = 0.85f;
    p.damping = 0.35f;
    p.wet_level = 0.35f;
    p.dry_level = 0.70f;
    p.dry_scale = 2.0f;  // paridade exata de ganho seco (1,40) com o Freeverb em tratarVocal distante
    p.wet_scale = 2.0f;
    p.width = 1.0f;
    p.pre_delay_ms = config.preDelayMs.value_or(28.0f);
    p.mono_maker_hz = config.monoMakerHz.value_or(140.0f);
    p.mod_depth = 0.45f;
    p.mod_rate_hz = 0.55f;
    return p;
}

efeitos::ParametrosFDN parametrosReverbChops(const ReverbDoPlano &config) {
    efeitos::ParametrosFDN p;
    p.sala = config.sala.value_or(efeitos::SalaFDN::chamber);
    p.room_size = 0.35f;
    p.damping = 0.55f;
    p.wet_level = 0.10f;
    p.dry_level = 0.95f;
    p.dry_scale = 2.0f;  // paridade exata de ganho seco (1,90) com o Freeverb em tratarChops
    p.wet_scale = 2.0f;
    p.width = 1.0f;
    p.pre_delay_ms = config.preDelayMs.value_or(10.0f);
    p.mono_maker_hz = config.monoMakerHz.value_or(150.0f);
    p.mod_depth = 0.30f;
    p.mod_rate_hz = 0.70f;
    return p;
}

efeitos::ParametrosFDN parametrosReverbSintes(const ReverbDoPlano &config, float salaOriginal, float molhado) {
    efeitos::ParametrosFDN p;
    p.sala = config.sala.value_or(efeitos::SalaFDN::denseRoom);
    p.room_size = std::clamp(salaOriginal, 0.0f, 1.0f);
    p.damping = 0.50f;
    p.wet_level = std::clamp(molhado, 0.0f, 1.0f);
    p.dry_level = 0.90f;
    p.dry_scale = 2.0f;  // paridade exata de ganho seco (1,80) com o Freeverb em tratarSintes
    p.wet_scale = 2.0f;
    p.width = 1.0f;
    p.pre_delay_ms = config.preDelayMs.value_or(12.0f);
    p.mono_maker_hz = config.monoMakerHz.value_or(150.0f);
    p.mod_depth = 0.35f;
    p.mod_rate_hz = 0.65f;
    return p;
}

efeitos::ParametrosFDN parametrosReverbBreque(const ReverbDoPlano &config, float molhado) {
    efeitos::ParametrosFDN p;
    p.sala = efeitos::SalaFDN::airy;
    p.room_size = 0.85f;
    p.damping = 0.45f;
    p.wet_level = std::clamp(molhado, 0.0f, 1.0f);
    p.dry_level = 0.0f;
    p.dry_scale = 2.0f;
    p.wet_scale = 2.0f;
    p.width = 1.0f;
    p.pre_delay_ms = 0.0f;  // zero pre-delay no breque para não criar buraco no corte
    p.mono_maker_hz = config.monoMakerHz.value_or(140.0f);
    p.mod_depth = 0.45f;
    p.mod_rate_hz = 0.55f;
    return p;
}

void registrar_reverb_estudio(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_REVERB_ESTUDIO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3, 5, 6};
    flag.buses = {"vocal", "chops", "sintes", "fx", "master"};
    flag.camposDaRaiz = {"reverb"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
