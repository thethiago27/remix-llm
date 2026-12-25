#include "render/programacao.hpp"

#include <algorithm>

namespace remix {
int cicloDaSecao(const SecaoDoPlano &secao, int compassosDaFonte) noexcept {
    if (secao.vocal == ModoVocal::loop) return std::min(secao.loopCompassos, compassosDaFonte);
    if (secao.vocal == ModoVocal::stutter) return std::min(2, compassosDaFonte);
    return compassosDaFonte;
}

}  // namespace remix
