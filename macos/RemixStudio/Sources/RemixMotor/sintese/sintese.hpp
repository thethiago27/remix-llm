// Porta de remixer/sintese.py: os kits de bateria house e funk, o 808, o baixo sintetizado, a sirene e o ruído branco.
// Cálculo em float64 como o NumPy; as saídas são float32 mono, como no Python.
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "comum/audio.hpp"

namespace remix::sintese {

constexpr double SR = 44100.0;

struct KitDeBateria {
    Audio kick, clap, hat, perc;  // mono (sintetizados) ou até 2 canais (samples do usuário)
};

// KitDeBateria.carregar(None, sr, estilo): "house" ou "funk". Os samples do usuário (já a 44.100 Hz) entram por `carregar_com_samples`.
KitDeBateria kit_sintetizado(const std::string &estilo, double sr = SR);
// Samples opcionais do usuário (kick, clap, hat, perc), normalizados como `_normalizar` (pico em 1).
KitDeBateria kit_com_samples(const std::string &estilo, const Audio *samples[4], double sr = SR);

// `desvioSemitons` sobe a nota uma fração de semitom (a afinação de referência da F-AFINACAO-REFERENCIA, tarefa 36.15); 0 dá os mesmos bits de sempre.
Audio nota_808(int midi, std::int64_t duracao_amostras, double sr = SR, bool seco = false, double desvioSemitons = 0.0);
Audio nota_de_baixo(int midi, std::int64_t duracao_amostras, double sr = SR, double desvioSemitons = 0.0);
Audio sirene(std::int64_t n, double tempo_s, double sr = SR);
Audio ruido_branco(std::int64_t n, std::uint64_t semente = 7);

}  // namespace remix::sintese
