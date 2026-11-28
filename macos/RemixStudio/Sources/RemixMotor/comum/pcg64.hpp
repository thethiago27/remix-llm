// Porta do gerador de números aleatórios do NumPy 2.4.6 que o código Python usa: `np.random.default_rng(semente)`, que é um PCG64
// semeado por um SeedSequence, e os métodos `random()` e `standard_normal()` (zigurate de 256 camadas).
// Referências do NumPy: numpy/random/bit_generator.pyx (SeedSequence), numpy/random/src/pcg64/pcg64.h (PCG64 XSL-RR de 128 bits)
// e numpy/random/src/distributions/distributions.c (random_standard_normal).
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace remix {

// SeedSequence(entropia) com `entropia` um inteiro não negativo (lista de palavras de 32 bits, menos significativa primeiro).
class SeedSequence {
public:
    explicit SeedSequence(std::uint64_t semente);
    explicit SeedSequence(const std::vector<std::uint32_t> &entropia);
    // generate_state(n_words, dtype=uint32)
    std::vector<std::uint32_t> gerar_estado32(std::size_t n_palavras) const;
    // generate_state(n_words, dtype=uint64): n_palavras * 2 palavras de 32 bits, lidas em pares little-endian
    std::vector<std::uint64_t> gerar_estado64(std::size_t n_palavras) const;
    const std::array<std::uint32_t, 4> &pool() const { return pool_; }

private:
    std::array<std::uint32_t, 4> pool_{};
};

class Pcg64 {
public:
    using u128 = unsigned __int128;

    explicit Pcg64(std::uint64_t semente);                // np.random.default_rng(semente) / np.random.PCG64(semente)
    Pcg64(u128 estado_inicial, u128 sequencia_inicial);   // pcg64_set_seed(seed[2], inc[2])

    std::uint64_t proximo_uint64();
    double random();           // Generator.random(): (next64 >> 11) / 2^53
    double standard_normal();  // Generator.standard_normal(): zigurate

    u128 estado() const { return estado_; }
    u128 incremento() const { return inc_; }
    static std::string decimal(u128 valor);

private:
    void passo();
    u128 estado_ = 0;
    u128 inc_ = 0;
};

}  // namespace remix
