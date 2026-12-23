// F-MASTER-DINAMICO (tarefa 34.6): o registro da flag e a normalização com o limiter que tira no máximo `L-MASTER-DINAMICO-REDUCAO-MAX-DB`.
#include "render/flags/master_dinamico.hpp"

#include <algorithm>
#include <cmath>
#include <string>

#include "comum/calibraveis.hpp"

namespace remix::flags {

Audio normalizarELimitarComReducaoMaxima(const Audio &mix, std::optional<double> lufs, double lufsAlvo, CapturaDoMaster *captura) {
    const double ganhoDb = lufs ? std::clamp(lufsAlvo - *lufs, -40.0, 24.0) : 0.0;
    const auto normalizar = [&](double db) {
        Audio normalizada = mix;
        if (lufs || db != 0.0) master::multiplicar(normalizada, master::ganhoLinear(db));
        return normalizada;
    };
    Audio normalizada = normalizar(ganhoDb);
    float pico = 0.0f;
    Audio saida = master::limitar(normalizada, &pico);
    // a redução que o limiter aplicou no maior pico do detector dele (true peak), contra o teto
    const double reducao = pico > master::tetoLinear() ? 20.0 * std::log10(static_cast<double>(pico) / static_cast<double>(master::tetoLinear())) : 0.0;
    const double excesso = reducao - calibraveis::MASTER_DINAMICO_REDUCAO_MAX_DB;
    if (excesso > 0.0) {
        normalizada = normalizar(ganhoDb - excesso);
        saida = master::limitar(normalizada);
    }
    if (captura) {
        captura->preLimiter = std::move(normalizada);
        captura->compensacaoDb = 0.0;  // sem a segunda passada
    }
    return saida;
}

void registrar_master_dinamico(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_MASTER_DINAMICO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5, 6, 3};
    flag.buses = {"master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
