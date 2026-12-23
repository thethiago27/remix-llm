// F-COMP-ESTUDIO: roteamento de circuitos de estúdio por bus e registro no catálogo.
#include "render/flags/comp_estudio.hpp"

#include <string>

namespace remix::flags {

efeitos::ParametrosCompressorEstudio parametrosCompVocal(float thresholdDb, float ratio, float attackMs, float releaseMs) {
    efeitos::ParametrosCompressorEstudio p;
    p.circuito = efeitos::CircuitoCompressor::opto;
    p.threshold_db = thresholdDb;
    p.ratio = ratio;
    p.attack_ms = attackMs;
    p.release_ms = releaseMs;
    p.knee_db = 8.0f;
    p.link = efeitos::ModoLinkEstereo::max;
    p.distorcao = efeitos::DistorcaoCompressor::off;
    p.auto_release = false;
    return p;
}

efeitos::ParametrosCompressorEstudio parametrosCompChops(float thresholdDb, float ratio, float attackMs, float releaseMs) {
    efeitos::ParametrosCompressorEstudio p;
    p.circuito = efeitos::CircuitoCompressor::fet;
    p.threshold_db = thresholdDb;
    p.ratio = ratio;
    p.attack_ms = attackMs;
    p.release_ms = releaseMs;
    p.knee_db = 4.0f;
    p.link = efeitos::ModoLinkEstereo::max;
    p.distorcao = efeitos::DistorcaoCompressor::soft;
    p.auto_release = false;
    return p;
}

efeitos::ParametrosCompressorEstudio parametrosCompBateriaFunk(float thresholdDb, float ratio, float attackMs, float releaseMs) {
    efeitos::ParametrosCompressorEstudio p;
    p.circuito = efeitos::CircuitoCompressor::vcaHermite;
    p.threshold_db = thresholdDb;
    p.ratio = ratio;
    p.attack_ms = attackMs;
    p.release_ms = releaseMs;
    p.knee_db = 10.0f;
    p.link = efeitos::ModoLinkEstereo::max;
    p.distorcao = efeitos::DistorcaoCompressor::soft;
    p.auto_release = false;
    return p;
}

efeitos::ParametrosCompressorEstudio parametrosCompMasterBus(float thresholdDb, float ratio, float attackMs, float releaseMs) {
    efeitos::ParametrosCompressorEstudio p;
    p.circuito = efeitos::CircuitoCompressor::vcaHermite;
    p.threshold_db = thresholdDb;
    p.ratio = ratio;
    p.attack_ms = attackMs;
    p.release_ms = releaseMs;
    p.knee_db = 10.0f;
    p.link = efeitos::ModoLinkEstereo::max;
    p.distorcao = efeitos::DistorcaoCompressor::off;
    p.auto_release = true;
    return p;
}

efeitos::ParametrosCompressorEstudio parametrosCompMasterBanda(float thresholdDb, float ratio, float attackMs, float releaseMs) {
    efeitos::ParametrosCompressorEstudio p;
    p.circuito = efeitos::CircuitoCompressor::vcaHermite;
    p.threshold_db = thresholdDb;
    p.ratio = ratio;
    p.attack_ms = attackMs;
    p.release_ms = releaseMs;
    p.knee_db = 8.0f;
    p.link = efeitos::ModoLinkEstereo::max;
    p.distorcao = efeitos::DistorcaoCompressor::off;
    p.auto_release = true;
    return p;
}

void registrar_comp_estudio(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_COMP_ESTUDIO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3, 5, 6};
    flag.buses = {"bateria", "chops", "vocal", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
