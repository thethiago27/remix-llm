#include "render/grade.hpp"

#include <cmath>
#include <cstddef>

namespace remix {

std::int64_t Grade::amostra(double compasso) const {
    // Python: int(round(compasso * 240.0 / self.bpm * self.sr)).
    // round() é meio-para-par, como std::nearbyint em FE_TONEAREST; ordem das operações idêntica.
    return static_cast<std::int64_t>(std::nearbyint(compasso * 240.0 / bpm * sr));
}

std::int64_t Grade::passo(int compasso, int passo) const {
    const double atraso = ((passo & 1) != 0) ? swing : 0.0;
    return amostra(static_cast<double>(compasso) + (static_cast<double>(passo) + atraso) / static_cast<double>(PASSOS_POR_COMPASSO));
}

std::string_view padraoDoCompasso(std::string_view padrao, int compasso) {
    constexpr std::size_t passos = static_cast<std::size_t>(PASSOS_POR_COMPASSO);
    if (padrao.size() <= passos) return padrao;
    const int nMetades = static_cast<int>(padrao.size() / passos);
    const int metade = ((compasso % nMetades) + nMetades) % nMetades;
    return padrao.substr(static_cast<std::size_t>(metade) * passos, passos);
}

}  // namespace remix
