// F-BATERIA-PECAS (Frente 3): seleção de peças isoladas da bateria original (`secoes[].bateria_pecas`) via DrumSep.
#pragma once

#include <array>
#include <optional>
#include <string_view>
#include <vector>

#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_BATERIA_PECAS = "F-BATERIA-PECAS";

// Ordem fixa dos 4 sub-stems do DrumSep na ABI 7: kick, snare, toms, cymbals.
inline constexpr std::array<std::string_view, 4> NOMES_PECAS_BATERIA = {"kick", "snare", "toms", "cymbals"};

struct BateriaPecasDaSecao {
    std::array<bool, 4> pecas{};

    bool alguma() const noexcept { return pecas[0] || pecas[1] || pecas[2] || pecas[3]; }
};

// Lê `secoes[].bateria_pecas` do plano JSON (um item por seção). Chamado só quando F-BATERIA-PECAS está ligada.
std::vector<std::optional<BateriaPecasDaSecao>> lerBateriaPecas(const nlohmann::json &plano);

void registrar_bateria_pecas(Catalogo &catalogo);

}  // namespace remix::flags
