// `secoes[].volumes` (25/12/2026): o volume que o plano dá à voz, à bateria original (inteira ou por peça) e à harmonia original de cada seção.
// Campo da F-VOZ-POR-SECAO. Multiplica o nível automático do render, que é medido como se todos os volumes do plano fossem 1.
#pragma once

#include <array>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/grade.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

struct VolumesDaSecao {
    double voz = 1.0;
    double bateria = 1.0;
    double harmonia = 1.0;
    std::array<double, 4> pecas = {1.0, 1.0, 1.0, 1.0};  // kick, snare, toms, cymbals

    bool operator==(const VolumesDaSecao &) const = default;
};

/// Lê e valida `secoes[].volumes`: um item por seção, com 1 no que o plano não cita.
std::vector<VolumesDaSecao> lerVolumesDoPlano(const nlohmann::json &plano);

/// Multiplica o bus pelo volume de cada seção, com uma rampa de 10 ms na troca. O volume da última seção vale até o fim (a cauda).
void aplicarVolumesPorSecao(Audio &bus, const Plano &plano, const Grade &grade, const std::vector<VolumesDaSecao> &volumes,
                            double VolumesDaSecao::*campo, int sr);

}  // namespace remix::flags
