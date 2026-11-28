// Vetor com alocação alinhada em 64 bytes (linha de cache do Apple Silicon e largura de vetor do vDSP/NEON).
#pragma once

#include <cstddef>
#include <new>
#include <vector>

namespace remix {

constexpr std::size_t ALINHAMENTO = 64;

template <typename T>
struct AlocadorAlinhado {
    using value_type = T;
    AlocadorAlinhado() noexcept = default;
    template <typename U>
    AlocadorAlinhado(const AlocadorAlinhado<U> &) noexcept {}
    T *allocate(std::size_t n) {
        return static_cast<T *>(::operator new(n * sizeof(T), std::align_val_t(ALINHAMENTO)));
    }
    void deallocate(T *p, std::size_t) noexcept { ::operator delete(p, std::align_val_t(ALINHAMENTO)); }
    template <typename U>
    bool operator==(const AlocadorAlinhado<U> &) const noexcept { return true; }
    template <typename U>
    bool operator!=(const AlocadorAlinhado<U> &) const noexcept { return false; }
};

template <typename T>
using VetorAlinhado = std::vector<T, AlocadorAlinhado<T>>;

}  // namespace remix
