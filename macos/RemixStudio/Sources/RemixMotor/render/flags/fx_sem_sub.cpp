// F-FX-SEM-SUB (tarefa 34.10): o registro da flag e o passa-alta dos efeitos.
#include "render/flags/fx_sem_sub.hpp"

#include <algorithm>
#include <string>
#include <vector>

#include "dsp/filtros.hpp"

namespace remix::flags {
namespace {

constexpr std::int64_t AMOSTRAS_MINIMAS_DO_FILTRO = 64;  // o sosfiltfilt precisa de mais amostras que o preenchimento das bordas

// O grave de um canal: o Butterworth de 2ª ordem ida e volta, o mesmo da antiga F-GRAVE-SAT-MULTIBANDA.
std::vector<double> graveDe(const std::vector<double> &sinal, double crossoverHz, int sr) {
    return dsp::sosfiltfilt(dsp::butter(2, {crossoverHz}, "lowpass", sr), sinal.data(), sinal.size());
}

}  // namespace

void tirarOSub(Audio &audio, double crossoverHz, int sr) {
    if (audio.amostras < AMOSTRAS_MINIMAS_DO_FILTRO) return;
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        float *x = audio.canal(c);
        const std::vector<double> sinal(x, x + audio.amostras);
        const auto grave = graveDe(sinal, crossoverHz, sr);
        for (std::int64_t i = 0; i < audio.amostras; ++i) x[i] = static_cast<float>(sinal[static_cast<std::size_t>(i)] - grave[static_cast<std::size_t>(i)]);
    }
}

void tirarOSubDoMolhado(Audio &saida, const Audio &seco, double ganhoDoSeco, double crossoverHz, int sr) {
    if (saida.amostras < AMOSTRAS_MINIMAS_DO_FILTRO) return;
    for (std::int32_t c = 0; c < saida.canais; ++c) {
        float *y = saida.canal(c);
        const float *x = seco.canal(std::min<std::int32_t>(c, seco.canais - 1));
        std::vector<double> molhado(static_cast<std::size_t>(saida.amostras));
        for (std::int64_t i = 0; i < saida.amostras; ++i) {
            const double entrada = i < seco.amostras ? static_cast<double>(x[i]) : 0.0;
            molhado[static_cast<std::size_t>(i)] = static_cast<double>(y[i]) - ganhoDoSeco * entrada;
        }
        const auto grave = graveDe(molhado, crossoverHz, sr);
        for (std::int64_t i = 0; i < saida.amostras; ++i) y[i] = static_cast<float>(static_cast<double>(y[i]) - grave[static_cast<std::size_t>(i)]);
    }
}

void registrar_fx_sem_sub(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_FX_SEM_SUB);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3};
    flag.buses = {"fx", "sintes", "chops", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
