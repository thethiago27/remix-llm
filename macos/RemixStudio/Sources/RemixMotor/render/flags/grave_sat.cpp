// F-GRAVE-SAT-MULTIBANDA (tarefa 34.4): o registro da flag, a saturação só acima do crossover e a pegada do funk com ela.
#include "render/flags/grave_sat.hpp"
#include "render/flags/comp_estudio.hpp"

#include <cmath>
#include <memory>
#include <string>
#include <vector>

#include "comum/calibraveis.hpp"
#include "dsp/filtros.hpp"
#include "efeitos/efeitos.hpp"

namespace remix::flags {
namespace {

// A energia do áudio, a soma dos quadrados de todas as amostras, em double.
double energia(const Audio &audio) {
    double soma = 0.0;
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const float *p = audio.canal(c);
        for (std::int64_t i = 0; i < audio.amostras; ++i) soma += static_cast<double>(p[i]) * static_cast<double>(p[i]);
    }
    return soma;
}

// O bus com a energia da referência; um dos dois em silêncio fica como está.
void igualarEnergia(Audio &bus, const Audio &referencia) {
    const double atual = energia(bus), alvo = energia(referencia);
    if (!(atual > 0.0) || !(alvo > 0.0)) return;
    const auto ganho = static_cast<float>(std::sqrt(alvo / atual));
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *p = bus.canal(c);
        for (std::int64_t i = 0; i < bus.amostras; ++i) p[i] *= ganho;
    }
}

Audio processar(efeitos::CadeiaOffline &cadeia, const Audio &entrada) { return cadeia.processar(entrada); }

}  // namespace

Audio saturarSoAcimaDoCrossover(const Audio &entrada, float driveDb, double crossoverHz, int sr) {
    const auto drive = static_cast<double>(efeitos::db_para_ganho(driveDb));  // o mesmo ganho do Distorcao
    const auto passaBaixa = dsp::butter(2, {crossoverHz}, "lowpass", sr);
    Audio saida(entrada.canais, entrada.amostras, entrada.taxa);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        const float *x = entrada.canal(c);
        const std::vector<double> sinal(x, x + entrada.amostras);
        // ida e volta: |H|² nas duas bandas, que somam 1, então o agudo é o sinal menos o grave
        const auto grave = dsp::sosfiltfilt(passaBaixa, sinal.data(), sinal.size());
        std::vector<double> saturado(sinal.size());
        for (std::size_t i = 0; i < sinal.size(); ++i) saturado[i] = std::tanh(drive * (sinal[i] - grave[i]));
        const auto graveDoSaturado = dsp::sosfiltfilt(passaBaixa, saturado.data(), saturado.size());
        float *y = saida.canal(c);
        for (std::size_t i = 0; i < sinal.size(); ++i) {
            const double agudo = sinal[i] - grave[i];
            y[i] = static_cast<float>(drive * grave[i] + 0.5 * drive * agudo + 0.5 * (saturado[i] - graveDoSaturado[i]));
        }
    }
    return saida;
}

std::pair<Audio, Audio> pegadaMultibanda(const Audio &bateria, const Audio &baixo808, const Audio &bateriaSemFlag, const Audio &baixo808SemFlag,
                                         int sr, bool compEstudio) {
    const double crossover = calibraveis::GRAVE_SAT_CROSSOVER_HZ;
    // a bateria: o compressor da pegada, a saturação da flag no lugar do Distortion(9 dB) e o Gain(-6 dB)
    efeitos::CadeiaOffline compressor;
    if (compEstudio) {
        compressor.adicionar(std::make_unique<efeitos::CompressorEstudio>(parametrosCompBateriaFunk(-16.0f, 4.0f, 6.0f, 50.0f)));
    } else {
        compressor.adicionar(std::make_unique<efeitos::Compressor>(-16.0f, 4.0f, 6.0f, 50.0f));
    }
    efeitos::CadeiaOffline depoisDaBateria;
    depoisDaBateria.adicionar(std::make_unique<efeitos::Ganho>(-6.0f));
    Audio novaBateria = processar(depoisDaBateria, saturarSoAcimaDoCrossover(processar(compressor, bateria), 9.0f, crossover, sr));
    // o 808: a saturação da flag no lugar do Distortion(6 dB), e o LowpassFilter(2500) e o Gain(-4 dB) de sempre
    efeitos::CadeiaOffline depoisDo808;
    depoisDo808.adicionar(std::make_unique<efeitos::FiltroPassaBaixa>(2500.0f));
    depoisDo808.adicionar(std::make_unique<efeitos::Ganho>(-4.0f));
    Audio novo808 = processar(depoisDo808, saturarSoAcimaDoCrossover(baixo808, 6.0f, crossover, sr));
    igualarEnergia(novaBateria, bateriaSemFlag);
    igualarEnergia(novo808, baixo808SemFlag);
    return {std::move(novaBateria), std::move(novo808)};
}

void registrar_grave_sat(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_GRAVE_SAT_MULTIBANDA);
    flag.sintomas = {3};
    flag.buses = {"bateria", "baixo", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
