#include "render/time_stretch.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <vector>

#include "RubberBandStretcher.h"
#include "comum/erros.hpp"

namespace remix {
namespace {

using RB = RubberBand::RubberBandStretcher;

RB::Options converterOpcoes(const OpcoesTimeStretch &opcoes) noexcept {
    RB::Options flags = RB::OptionProcessOffline | RB::OptionThreadingNever |
                        RB::OptionChannelsTogether | RB::OptionPitchHighQuality;
    flags |= opcoes.altaQualidade ? RB::OptionEngineFiner : RB::OptionEngineFaster;

    switch (opcoes.transientes) {
        case Transientes::crisp:  flags |= RB::OptionTransientsCrisp; break;
        case Transientes::mixed:  flags |= RB::OptionTransientsMixed; break;
        case Transientes::smooth: flags |= RB::OptionTransientsSmooth; break;
    }

    switch (opcoes.detector) {
        case Detector::compound:   flags |= RB::OptionDetectorCompound; break;
        case Detector::percussive: flags |= RB::OptionDetectorPercussive; break;
        case Detector::soft:       flags |= RB::OptionDetectorSoft; break;
    }

    flags |= opcoes.continuidadeDeFase ? RB::OptionPhaseLaminar : RB::OptionPhaseIndependent;

    if (!opcoes.janelaLonga.has_value()) {
        flags |= RB::OptionWindowStandard;
    } else if (*opcoes.janelaLonga) {
        flags |= RB::OptionWindowLong;
    } else {
        flags |= RB::OptionWindowShort;
    }

    flags |= opcoes.suavizacaoNoTempo ? RB::OptionSmoothingOn : RB::OptionSmoothingOff;
    flags |= opcoes.preservarFormantes ? RB::OptionFormantPreserved : RB::OptionFormantShifted;
    return flags;
}

}  // namespace

OpcoesTimeStretch opcoesTimeStretchPorStem(TipoDeStem tipo) noexcept {
    OpcoesTimeStretch opcoes;
    switch (tipo) {
        case TipoDeStem::vocal:
            opcoes.preservarFormantes = true;
            opcoes.transientes = Transientes::smooth;
            opcoes.detector = Detector::soft;
            break;
        case TipoDeStem::bateria:
            opcoes.preservarFormantes = false;
            opcoes.transientes = Transientes::crisp;
            opcoes.detector = Detector::percussive;
            break;
        case TipoDeStem::harmonia:
            opcoes.preservarFormantes = false;
            opcoes.transientes = Transientes::mixed;
            opcoes.janelaLonga = true;
            break;
    }
    return opcoes;
}

Audio timeStretch(const Audio &entrada, double taxa, double fator, double semitons,
                  const OpcoesTimeStretch &opcoes) {
    if (entrada.canais <= 0 || entrada.amostras < 0 ||
        static_cast<std::size_t>(entrada.canais) != entrada.dados.size()) {
        throw ErroDeEntrada("timeStretch: áudio de entrada inválido.");
    }
    if (!(taxa > 0.0) || !std::isfinite(taxa)) {
        throw ErroDeEntrada("timeStretch: taxa de amostragem inválida.");
    }
    if (!(fator > 0.0) || !std::isfinite(fator)) {
        throw ErroDeEntrada("timeStretch: fator de esticamento deve ser maior que zero e finito.");
    }
    if (!std::isfinite(semitons)) {
        throw ErroDeEntrada("timeStretch: transposição em semitons deve ser finita.");
    }

    const std::size_t canais = static_cast<std::size_t>(entrada.canais);
    const std::size_t totalAmostras = static_cast<std::size_t>(entrada.amostras);
    if (totalAmostras == 0) {
        return Audio(entrada.canais, 0, taxa);
    }

    const double timeRatio = 1.0 / fator;
    const double pitchScale = std::pow(2.0, semitons / 12.0);
    const RB::Options rbOpcoes = converterOpcoes(opcoes);

    RB stretcher(static_cast<std::size_t>(std::nearbyint(taxa)), canais, rbOpcoes, timeRatio, pitchScale);
    stretcher.setExpectedInputDuration(totalAmostras);
    const std::size_t maxProcessSize = stretcher.getProcessSizeLimit();
    stretcher.setMaxProcessSize(maxProcessSize);

    // 1ª passagem (offline): study() em blocos de 2.048 amostras, como em pedalboard/TimeStretch.h.
    constexpr std::size_t kBlocoStudy = 2048;
    std::vector<const float *> ponteirosEntrada(canais);
    for (std::size_t pos = 0; pos < totalAmostras; pos += kBlocoStudy) {
        const std::size_t n = std::min(kBlocoStudy, totalAmostras - pos);
        const bool ultimo = (pos + n >= totalAmostras);
        for (std::size_t c = 0; c < canais; ++c) {
            ponteirosEntrada[c] = entrada.canal(static_cast<std::int32_t>(c)) + pos;
        }
        stretcher.study(ponteirosEntrada.data(), n, ultimo);
    }

    // 2ª passagem: process() + retrieve() até drenar todas as amostras disponíveis.
    const std::size_t estimativaSaida =
        static_cast<std::size_t>(std::ceil(static_cast<double>(totalAmostras) * timeRatio)) + 1024;
    std::vector<std::vector<float>> acumulador(canais);
    for (auto &ch : acumulador) ch.reserve(estimativaSaida);
    std::vector<float *> ponteirosSaida(canais);

    auto drenar = [&]() {
        while (true) {
            const int disponivel = stretcher.available();
            if (disponivel <= 0) break;
            const std::size_t k = static_cast<std::size_t>(disponivel);
            const std::size_t anterior = acumulador[0].size();
            for (std::size_t c = 0; c < canais; ++c) {
                acumulador[c].resize(anterior + k);
                ponteirosSaida[c] = acumulador[c].data() + anterior;
            }
            const std::size_t obtidas = stretcher.retrieve(ponteirosSaida.data(), k);
            if (obtidas < k) {
                for (std::size_t c = 0; c < canais; ++c) {
                    acumulador[c].resize(anterior + obtidas);
                }
            }
            if (obtidas == 0) break;
        }
    };

    for (std::size_t pos = 0; pos < totalAmostras; ) {
        const std::size_t n = std::min(maxProcessSize, totalAmostras - pos);
        const bool ultimo = (pos + n >= totalAmostras);
        for (std::size_t c = 0; c < canais; ++c) {
            ponteirosEntrada[c] = entrada.canal(static_cast<std::int32_t>(c)) + pos;
        }
        stretcher.process(ponteirosEntrada.data(), n, ultimo);
        pos += n;
        drenar();
    }
    drenar();

    const std::int64_t amostrasSaida = static_cast<std::int64_t>(acumulador[0].size());
    Audio saida(entrada.canais, amostrasSaida, taxa);
    if (amostrasSaida > 0) {
        for (std::size_t c = 0; c < canais; ++c) {
            std::memcpy(saida.canal(static_cast<std::int32_t>(c)), acumulador[c].data(),
                        static_cast<std::size_t>(amostrasSaida) * sizeof(float));
        }
    }
    return saida;
}

Audio afinarComFormantes(const Audio &entrada, double taxa, double semitons) {
    OpcoesTimeStretch opcoes;
    opcoes.preservarFormantes = true;
    return timeStretch(entrada, taxa, 1.0, semitons, opcoes);
}

}  // namespace remix
