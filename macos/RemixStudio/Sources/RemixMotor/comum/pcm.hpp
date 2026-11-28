// Conversão float -> PCM como o libsndfile 1.2.2 do soundfile 0.14 (ver docs/spikes-da-fase-2.md): lrint(x * 2^31) saturado em int32 e
// deslocamento aritmético para a profundidade. Medido contra `sf.write` em 900 mil amostras: 0 divergências.
#pragma once

#include <cmath>
#include <cstdint>

namespace remix {

inline std::int32_t float_para_int32(float x) {
    const double escalado = std::nearbyint(static_cast<double>(x) * 2147483648.0);
    if (!(escalado == escalado)) return 0;
    if (escalado >= 2147483647.0) return INT32_MAX;
    if (escalado <= -2147483648.0) return INT32_MIN;
    return static_cast<std::int32_t>(escalado);
}

// O inteiro com sinal de `bits` bits (16 ou 24) que o libsndfile grava para `x`.
inline std::int32_t float_para_pcm(float x, int bits) { return float_para_int32(x) >> (32 - bits); }

// O float32 que o soundfile devolve ao ler de volta esse PCM (inteiro / 2^(bits-1), exato em float32).
inline float pcm_para_float(std::int32_t k, int bits) { return static_cast<float>(k) / static_cast<float>(1 << (bits - 1)); }

// O que acontece com um float depois de gravar em WAV de `bits` bits e ler de volta.
inline float quantizar_como_wav(float x, int bits) { return pcm_para_float(float_para_pcm(x, bits), bits); }

}  // namespace remix
