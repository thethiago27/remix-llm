#include "comum/pcg64.hpp"

#include <algorithm>
#include <cmath>

namespace remix::zig {
extern const std::uint64_t ki_double[256];
extern const double wi_double[256];
extern const double fi_double[256];
}  // namespace remix::zig

namespace remix {
namespace {

constexpr std::uint32_t INIT_A = 0x43b0d7e5u, MULT_A = 0x931e8875u, INIT_B = 0x8b51f9ddu, MULT_B = 0x58f38dedu;
constexpr std::uint32_t MIX_MULT_L = 0xca01f9ddu, MIX_MULT_R = 0x4973f715u;
constexpr int XSHIFT = 16;  // itemsize(uint32) * 8 // 2

// hashmix(value, hash_const): o hash_const avança a cada chamada (cdef uint32_t hash_const[1] no .pyx)
std::uint32_t hashmix(std::uint32_t valor, std::uint32_t &hash_const) {
    valor ^= hash_const;
    hash_const *= MULT_A;
    valor *= hash_const;
    valor ^= valor >> XSHIFT;
    return valor;
}

std::uint32_t mix(std::uint32_t x, std::uint32_t y) {
    std::uint32_t resultado = MIX_MULT_L * x - MIX_MULT_R * y;
    resultado ^= resultado >> XSHIFT;
    return resultado;
}

constexpr Pcg64::u128 multiplicador_padrao() {
    return (static_cast<Pcg64::u128>(2549297995355413924ULL) << 64) + 4865540595714422341ULL;
}

constexpr double ziggurat_nor_r = 3.6541528853610087963519472518;
constexpr double ziggurat_nor_inv_r = 0.27366123732975827203338247596;

}  // namespace

SeedSequence::SeedSequence(std::uint64_t semente)
    : SeedSequence([&] {
          std::vector<std::uint32_t> palavras;  // _coerce_to_uint32_array(int): palavras de 32 bits, a menos significativa primeiro; 0 -> [0]
          if (semente == 0) palavras.push_back(0);
          while (semente > 0) {
              palavras.push_back(static_cast<std::uint32_t>(semente & 0xFFFFFFFFu));
              semente >>= 32;
          }
          return palavras;
      }()) {}

SeedSequence::SeedSequence(const std::vector<std::uint32_t> &entropia) {
    std::uint32_t hash_const = INIT_A;
    for (std::size_t i = 0; i < pool_.size(); ++i) pool_[i] = hashmix(i < entropia.size() ? entropia[i] : 0u, hash_const);
    for (std::size_t origem = 0; origem < pool_.size(); ++origem)
        for (std::size_t destino = 0; destino < pool_.size(); ++destino)
            if (origem != destino) pool_[destino] = mix(pool_[destino], hashmix(pool_[origem], hash_const));
    for (std::size_t origem = pool_.size(); origem < entropia.size(); ++origem)
        for (std::size_t destino = 0; destino < pool_.size(); ++destino)
            pool_[destino] = mix(pool_[destino], hashmix(entropia[origem], hash_const));
}

std::vector<std::uint32_t> SeedSequence::gerar_estado32(std::size_t n_palavras) const {
    std::vector<std::uint32_t> estado(n_palavras);
    std::uint32_t hash_const = INIT_B;
    for (std::size_t i = 0; i < n_palavras; ++i) {
        std::uint32_t valor = pool_[i % pool_.size()];  // itertools.cycle(pool)
        valor ^= hash_const;
        hash_const *= MULT_B;
        valor *= hash_const;
        valor ^= valor >> XSHIFT;
        estado[i] = valor;
    }
    return estado;
}

std::vector<std::uint64_t> SeedSequence::gerar_estado64(std::size_t n_palavras) const {
    const auto palavras = gerar_estado32(n_palavras * 2);
    std::vector<std::uint64_t> estado(n_palavras);
    for (std::size_t i = 0; i < n_palavras; ++i)
        estado[i] = static_cast<std::uint64_t>(palavras[2 * i]) | (static_cast<std::uint64_t>(palavras[2 * i + 1]) << 32);  // little-endian
    return estado;
}

Pcg64::Pcg64(std::uint64_t semente) {
    const auto val = SeedSequence(semente).gerar_estado64(4);
    const u128 s = (static_cast<u128>(val[0]) << 64) | val[1];
    const u128 i = (static_cast<u128>(val[2]) << 64) | val[3];
    *this = Pcg64(s, i);
}

Pcg64::Pcg64(u128 estado_inicial, u128 sequencia_inicial) {  // pcg_setseq_128_srandom_r
    estado_ = 0;
    inc_ = (sequencia_inicial << 1u) | 1u;
    passo();
    estado_ += estado_inicial;
    passo();
}

void Pcg64::passo() { estado_ = estado_ * multiplicador_padrao() + inc_; }

std::uint64_t Pcg64::proximo_uint64() {  // pcg_setseq_128_xsl_rr_64_random_r: avança e só então lê
    passo();
    const std::uint64_t alto = static_cast<std::uint64_t>(estado_ >> 64), baixo = static_cast<std::uint64_t>(estado_);
    const unsigned rot = static_cast<unsigned>(alto >> 58u);
    const std::uint64_t valor = alto ^ baixo;
    return (valor >> rot) | (valor << ((-rot) & 63u));
}

double Pcg64::random() { return static_cast<double>(proximo_uint64() >> 11) * (1.0 / 9007199254740992.0); }

double Pcg64::standard_normal() {
    while (true) {
        std::uint64_t r = proximo_uint64();
        const int idx = static_cast<int>(r & 0xff);
        r >>= 8;
        const int sinal = static_cast<int>(r & 0x1);
        const std::uint64_t rabs = (r >> 1) & 0x000fffffffffffffULL;
        double x = static_cast<double>(rabs) * zig::wi_double[idx];
        if (sinal & 0x1) x = -x;
        if (rabs < zig::ki_double[idx]) return x;  // 99,3% das vezes
        if (idx == 0) {
            while (true) {
                const double xx = -ziggurat_nor_inv_r * std::log1p(-random());
                const double yy = -std::log1p(-random());
                if (yy + yy > xx * xx) return ((rabs >> 8) & 0x1) ? -(ziggurat_nor_r + xx) : ziggurat_nor_r + xx;
            }
        } else if ((zig::fi_double[idx - 1] - zig::fi_double[idx]) * random() + zig::fi_double[idx] < std::exp(-0.5 * x * x)) {
            return x;
        }
    }
}

std::string Pcg64::decimal(u128 valor) {
    if (valor == 0) return "0";
    std::string s;
    while (valor > 0) {
        s.push_back(static_cast<char>('0' + static_cast<int>(valor % 10)));
        valor /= 10;
    }
    std::reverse(s.begin(), s.end());
    return s;
}

}  // namespace remix
