#include "instrumentos/tocador.hpp"

#include <array>
#include <string_view>

#include "comum/erros.hpp"

namespace remix::instrumentos {
namespace {

struct Timbre {
    std::string_view tipo, nome;
    Audio (*tocar)(const Pedido &);
};

constexpr std::array TIMBRES = {
    Timbre{"baixo", "sintetizador", tocarBaixoSintetizador},
    Timbre{"baixo", "eletrico", tocarBaixoEletrico},
};

}  // namespace

Audio tocar(const Pedido &pedido) {
    for (const auto &timbre : TIMBRES) {
        if (timbre.tipo != pedido.tipo || timbre.nome != pedido.timbre) continue;
        Audio audio = timbre.tocar(pedido);
        // o corte da cauda nunca é seco
        const auto fade = std::min<std::int64_t>(audio.amostras, static_cast<std::int64_t>(0.02 * pedido.taxa));
        for (int32_t c = 0; c < audio.canais; ++c) {
            float *x = audio.canal(c);
            for (std::int64_t i = 0; i < fade; ++i) x[audio.amostras - 1 - i] *= static_cast<float>(i) / static_cast<float>(fade);
        }
        if (!audio.finito()) throw std::runtime_error("o instrumento '" + pedido.timbre + "' produziu uma amostra inválida.");
        return audio;
    }
    throw ErroDeEntrada("instrumento desconhecido: '" + pedido.tipo + "' com o timbre '" + pedido.timbre + "'.");
}

}  // namespace remix::instrumentos
