// Implementação de CadeiaOffline reproduzindo `pedalboard/process.h` (blocos de 8.192 amostras, reset e compensação de latência).
#include "efeitos/cadeia.hpp"

#include <algorithm>
#include <cstring>

#include "comum/erros.hpp"

namespace remix::efeitos {

Audio processar_cadeia(const Audio &entrada, const std::vector<Efeito *> &efeitos,
                       std::uint32_t tamanho_bloco, bool resetar) {
    if (entrada.canais <= 0 || entrada.amostras <= 0) {
        return Audio(entrada.canais, entrada.amostras, entrada.taxa);
    }
    if (entrada.taxa <= 0.0) {
        throw ErroDeEntrada("processar_cadeia: taxa de amostragem deve ser positiva.");
    }

    const auto n_canais = static_cast<std::size_t>(entrada.canais);
    const std::uint32_t bloco_max = std::max<std::uint32_t>(
        1u, std::min<std::uint32_t>(tamanho_bloco == 0 ? BLOCO_PADRAO : tamanho_bloco,
                                     static_cast<std::uint32_t>(entrada.amostras)));

    if (resetar) {
        for (Efeito *efeito : efeitos) {
            if (efeito) efeito->resetar();
        }
    }

    const Especificacao spec{entrada.taxa, bloco_max, static_cast<std::uint32_t>(entrada.canais)};
    for (Efeito *efeito : efeitos) {
        if (efeito) efeito->preparar(spec);
    }

    std::int64_t latencia_esperada = 0;
    for (Efeito *efeito : efeitos) {
        if (efeito) latencia_esperada += efeito->latencia_estimada();
    }

    const bool ultima_chamada = resetar;
    std::int64_t tamanho_pretendido = entrada.amostras;
    const std::int64_t tamanho_inicial =
        (latencia_esperada > 0 && ultima_chamada) ? (entrada.amostras + latencia_esperada) : entrada.amostras;

    std::vector<VetorAlinhado<float>> io(n_canais);
    for (std::size_t c = 0; c < n_canais; ++c) {
        io[c].assign(static_cast<std::size_t>(tamanho_inicial), 0.0f);
        std::memcpy(io[c].data(), entrada.canal(static_cast<std::int32_t>(c)),
                    static_cast<std::size_t>(entrada.amostras) * sizeof(float));
    }

    std::vector<float *> ponteiros(n_canais);
    auto atualizar_ponteiros = [&] {
        for (std::size_t c = 0; c < n_canais; ++c) ponteiros[c] = io[c].data();
    };
    atualizar_ponteiros();

    std::int64_t latencia_total = 0;
    std::int64_t inicio_saida_no_buffer = 0;

    for (Efeito *efeito : efeitos) {
        if (!efeito) continue;

        std::int64_t recebidas_do_efeito = 0;
        std::int64_t tam_bloco = static_cast<std::int64_t>(spec.bloco_maximo);

        for (std::int64_t inicio_bloco = inicio_saida_no_buffer;
             inicio_bloco < tamanho_pretendido;
             inicio_bloco += tam_bloco) {
            const std::int64_t fim_bloco =
                std::min<std::int64_t>(inicio_bloco + static_cast<std::int64_t>(spec.bloco_maximo), tamanho_pretendido);
            tam_bloco = fim_bloco - inicio_bloco;

            const int produzidas = efeito->processar(BlocoDeAudio{
                ponteiros.data(), n_canais, static_cast<std::size_t>(inicio_bloco), static_cast<std::size_t>(tam_bloco)});
            if (produzidas < 0 || produzidas > tam_bloco) {
                throw ErroDeEntrada("processar_cadeia: efeito retornou número inválido de amostras.");
            }
            recebidas_do_efeito += produzidas;
            const std::int64_t faltantes = tam_bloco - produzidas;

            if (faltantes > 0 && recebidas_do_efeito > 0) {
                const std::int64_t mover = recebidas_do_efeito - produzidas;
                if (mover > 0) {
                    const std::int64_t fim_esperado = fim_bloco - produzidas;
                    const std::int64_t inicio_esperado = fim_esperado - mover;
                    for (std::size_t c = 0; c < n_canais; ++c) {
                        std::memmove(io[c].data() + inicio_esperado,
                                     io[c].data() + latencia_total,
                                     static_cast<std::size_t>(mover) * sizeof(float));
                    }
                }
            }

            inicio_saida_no_buffer += faltantes;
            latencia_total += faltantes;

            if (faltantes > 0 && ultima_chamada) {
                tamanho_pretendido += faltantes;
                if (tamanho_pretendido > static_cast<std::int64_t>(io[0].size())) {
                    for (std::size_t c = 0; c < n_canais; ++c) {
                        io[c].resize(static_cast<std::size_t>(tamanho_pretendido), 0.0f);
                    }
                    atualizar_ponteiros();
                }
            }
        }
    }

    const std::int64_t amostras_devolvidas = std::max<std::int64_t>(0, tamanho_pretendido - latencia_total);
    Audio saida(entrada.canais, amostras_devolvidas, entrada.taxa);
    if (amostras_devolvidas > 0) {
        for (std::size_t c = 0; c < n_canais; ++c) {
            std::memcpy(saida.canal(static_cast<std::int32_t>(c)),
                        io[c].data() + latencia_total,
                        static_cast<std::size_t>(amostras_devolvidas) * sizeof(float));
        }
    }
    return saida;
}

Audio processar_efeito(const Audio &entrada, Efeito &efeito, std::uint32_t tamanho_bloco, bool resetar) {
    return processar_cadeia(entrada, {&efeito}, tamanho_bloco, resetar);
}

void CadeiaOffline::adicionar(std::unique_ptr<Efeito> efeito) {
    if (efeito) efeitos_.push_back(std::move(efeito));
}

Audio CadeiaOffline::processar(const Audio &entrada, std::uint32_t tamanho_bloco, bool resetar) const {
    std::vector<Efeito *> ptrs;
    ptrs.reserve(efeitos_.size());
    for (const auto &e : efeitos_) ptrs.push_back(e.get());
    return processar_cadeia(entrada, ptrs, tamanho_bloco, resetar);
}

}  // namespace remix::efeitos
