#include "render/loops_do_catalogo.hpp"

#include <algorithm>
#include <cmath>
#include <memory>

#include "comum/calibraveis.hpp"
#include "efeitos/efeitos.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/mix.hpp"
#include "render/renderizador_interno.hpp"
#include "render/time_stretch.hpp"

namespace remix {

std::optional<Audio> esticarLoopDoCatalogo(const LoopDoCatalogo &loop, const Grade &grade, bool semDeriva) {
    const std::int64_t alvo = static_cast<std::int64_t>(loop.compassos) * (grade.amostra(1) - grade.amostra(0));
    if (alvo <= 0) return std::nullopt;
    const double fator = static_cast<double>(loop.audio->amostras) / static_cast<double>(alvo);
    if (!std::isfinite(fator) || fator < 0.4 || fator > 2.5) return std::nullopt;
    const TipoDeStem tipoStretch = (loop.papel == flags::PapelDoLoop::percussao || loop.papel == flags::PapelDoLoop::bateria)
                                       ? TipoDeStem::bateria
                                       : TipoDeStem::harmonia;
    OpcoesTimeStretch opcoes = opcoesTimeStretchPorStem(tipoStretch);
    opcoes.semDeriva = semDeriva;
    Audio esticado = timeStretch(*loop.audio, SR_MIX, fator, loop.semitons, opcoes);
    Audio ajustado(2, alvo, SR_MIX);
    const std::int64_t copiar = std::min(esticado.amostras, alvo);
    for (int32_t c = 0; c < 2; ++c) {
        const int32_t srcC = std::min(c, esticado.canais - 1);
        if (copiar > 0) std::copy_n(esticado.canal(srcC), static_cast<std::size_t>(copiar), ajustado.canal(c));
    }
    return ajustado;
}

double corteDoLoopHz(flags::PapelDoLoop papel) {
    switch (papel) {
    case flags::PapelDoLoop::percussao: return 220.0;
    case flags::PapelDoLoop::bateria: return 30.0;
    case flags::PapelDoLoop::baixo: return 30.0;
    case flags::PapelDoLoop::harmonico: return 200.0;
    case flags::PapelDoLoop::textura: return 180.0;
    }
    return 200.0;
}

double corteDaBatidaHz(flags::PapelDoLoop papel) { return papel == flags::PapelDoLoop::percussao ? 220.0 : 30.0; }

Audio tratarBusDosLoopsHarmonicos(const Audio &bus, Audio *semSubNoMolhado, const flags::ReverbDoPlano *reverbEstudio) {
    constexpr float GANHO = 0.45f, SALA = 0.85f, MOLHADO = 0.3f, CORTE_HZ = 150.0f;
    efeitos::CadeiaOffline cadeia;
    cadeia.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(CORTE_HZ));
    double ganhoDoSeco = 1.0;  // o quanto do seco atravessa o reverb (F-FX-SEM-SUB)
    if (reverbEstudio) {
        auto reverb = std::make_unique<efeitos::ReverbFDN>(flags::parametrosReverbSintes(*reverbEstudio, SALA, MOLHADO));
        ganhoDoSeco = static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    } else {
        auto reverb = std::make_unique<efeitos::Reverb>(SALA, 0.5f, MOLHADO, 0.9f, 1.0f);
        ganhoDoSeco = static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    }
    Audio tratado = cadeia.processar(bus);
    if (semSubNoMolhado) {
        efeitos::FiltroPassaAlta filtro(CORTE_HZ);
        *semSubNoMolhado = tratado;
        flags::tirarOSubDoMolhado(*semSubNoMolhado, efeitos::processar_efeito(bus, filtro), ganhoDoSeco, calibraveis::FX_SEM_SUB_CROSSOVER_HZ,
                                  SR_MIX);
        multiplicarPorEscalar(*semSubNoMolhado, GANHO);
    }
    multiplicarPorEscalar(tratado, GANHO);
    return tratado;
}

namespace {

// `voltas` cópias seguidas do som, para um efeito com memória entrar em regime antes da última.
Audio repetir(const Audio &som, std::int64_t voltas) {
    Audio saida(som.canais, som.amostras * voltas, som.taxa);
    for (int32_t c = 0; c < som.canais; ++c) {
        for (std::int64_t v = 0; v < voltas; ++v) std::copy_n(som.canal(c), static_cast<std::size_t>(som.amostras), saida.canal(c) + v * som.amostras);
    }
    return saida;
}

Audio ultimaVolta(const Audio &audio, std::int64_t amostras) {
    Audio saida(audio.canais, amostras, audio.taxa);
    for (int32_t c = 0; c < audio.canais; ++c) {
        std::copy_n(audio.canal(c) + (audio.amostras - amostras), static_cast<std::size_t>(amostras), saida.canal(c));
    }
    return saida;
}

}  // namespace

Audio prepararSomDaEscuta(const LoopDoCatalogo &som, const PreparoDaEscuta &preparo) {
    constexpr double REGIME_S = 6.0;  // a cauda do reverb dos loops harmônicos já não se ouve depois disso
    const bool percussivo = som.papel == flags::PapelDoLoop::percussao || som.papel == flags::PapelDoLoop::bateria;
    if (preparo.parte) {
        if (percussivo) return preparo.funk ? pegadaDaBateriaDeFunk(*som.audio, preparo.compEstudio) : *som.audio;
        if (som.papel == flags::PapelDoLoop::baixo) return *som.audio;
        Audio semSub;
        Audio tratado = tratarBusDosLoopsHarmonicos(*som.audio, preparo.fxSemSub ? &semSub : nullptr, preparo.reverbEstudio ? &*preparo.reverbEstudio : nullptr);
        return preparo.fxSemSub ? semSub : tratado;
    }
    if (som.compassos == 0) {
        Audio pronto = filtroPassaAltaDeQuartaOrdem(*som.audio, corteDaBatidaHz(som.papel), SR_MIX);
        multiplicarPorEscalar(pronto, static_cast<float>(som.ganho));
        return preparo.funk ? pegadaDaBateriaDeFunk(pronto, preparo.compEstudio) : pronto;
    }
    const Grade grade{preparo.bpm, SR_MIX, 0.0};
    const auto esticado = esticarLoopDoCatalogo(som, grade, preparo.semDeriva);
    if (!esticado) return Audio();
    Audio volta = filtroPassaAltaDeQuartaOrdem(*esticado, corteDoLoopHz(som.papel), SR_MIX);
    multiplicarPorEscalar(volta, static_cast<float>(som.ganho));
    if (percussivo) return preparo.funk ? ultimaVolta(pegadaDaBateriaDeFunk(repetir(volta, 2), preparo.compEstudio), volta.amostras) : volta;
    if (som.papel == flags::PapelDoLoop::baixo) return volta;
    const auto voltas = static_cast<std::int64_t>(std::ceil(REGIME_S * SR_MIX / static_cast<double>(volta.amostras))) + 1;
    Audio semSub;
    const Audio tratado = tratarBusDosLoopsHarmonicos(repetir(volta, voltas), preparo.fxSemSub ? &semSub : nullptr,
                                                      preparo.reverbEstudio ? &*preparo.reverbEstudio : nullptr);
    return ultimaVolta(preparo.fxSemSub ? semSub : tratado, volta.amostras);
}

}  // namespace remix
