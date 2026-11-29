// Processamento offline em blocos: porta de pedalboard/process.h (processFloat32 e process) e do Chain do pedalboard 0.9.26.
#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <vector>

#include "comum/audio.hpp"
#include "efeitos/base.hpp"

namespace remix::efeitos {

inline constexpr std::uint32_t BLOCO_PADRAO = 8192;  // DEFAULT_BUFFER_SIZE do pedalboard

// Pedalboard::processFloat32: reseta os efeitos (se `resetar`), prepara todos com blocos de min(tamanho_bloco, amostras) e roda
// cada efeito sobre o áudio inteiro, em blocos, na ordem da lista. Com `resetar` (a "provável última chamada" do pedalboard),
// compensa a latência: a saída fica alinhada à entrada e com o mesmo tamanho. Sem `resetar`, a latência sai do fim e a saída
// fica mais curta, como no pedalboard. Ponteiros nulos são ignorados; o mesmo efeito duas vezes é ErroDeEntrada.
Audio processar_efeitos(const Audio &entrada, const std::vector<Efeito *> &efeitos,
                        std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true);

// `efeito(audio, taxa)` no Python: Plugin.process com o próprio efeito.
Audio processar_efeito(const Audio &entrada, Efeito &efeito, std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true);

// pedalboard.Pedalboard, que é um Chain: `pb.Pedalboard([...])(audio, taxa)`. A cadeia é um efeito só para o process.h: cada bloco
// passa por todos os filhos (process.h sobre o bloco, sem crescer o buffer), e a latência dela é a soma das latências dos filhos.
class CadeiaOffline final : public Efeito {
public:
    CadeiaOffline() = default;

    void adicionar(std::unique_ptr<Efeito> efeito);
    std::size_t tamanho() const noexcept { return efeitos_.size(); }
    Efeito &efeito(std::size_t i) const noexcept { return *efeitos_[i]; }

    // `pb.Pedalboard(efeitos)(entrada, taxa, buffer_size=tamanho_bloco, reset=resetar)`
    Audio processar(const Audio &entrada, std::uint32_t tamanho_bloco = BLOCO_PADRAO, bool resetar = true);

    void preparar(const Especificacao &spec) override;
    int processar(BlocoDeAudio bloco) override;
    void resetar() override;
    int latencia_estimada() const noexcept override;

private:
    std::vector<std::unique_ptr<Efeito>> efeitos_;
    Especificacao ultima_spec_{};
};

}  // namespace remix::efeitos
