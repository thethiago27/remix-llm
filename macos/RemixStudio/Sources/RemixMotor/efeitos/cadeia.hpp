// CadeiaOffline: porta de pedalboard/process.h (blocos de 8.192 amostras, reset antes de cada chamada e compensação de latência).
#pragma once

#include <cstdint>
#include <memory>
#include <vector>

#include "comum/audio.hpp"
#include "efeitos/base.hpp"

namespace remix::efeitos {

inline constexpr std::uint32_t BLOCO_PADRAO = 8192;

// Processa `entrada` através de uma lista de efeitos com blocos de `tamanho_bloco` amostras e compensação de latência.
Audio processar_cadeia(const Audio &entrada, const std::vector<Efeito *> &efeitos,
                       std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true);

Audio processar_efeito(const Audio &entrada, Efeito &efeito,
                       std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true);

// Contêiner de cadeia de efeitos (equivalente a `pedalboard.Pedalboard`).
class CadeiaOffline {
public:
    CadeiaOffline() = default;

    void adicionar(std::unique_ptr<Efeito> efeito);
    Audio processar(const Audio &entrada, std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true) const;

private:
    std::vector<std::unique_ptr<Efeito>> efeitos_;
};

}  // namespace remix::efeitos
