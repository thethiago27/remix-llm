// perfil_batidas.hpp: Extração de perfil espectral por batida, LUFS, true peak e embedding timbral.
#pragma once

#include <cstddef>
#include <optional>
#include <vector>

#include "automix/tempo_ramp.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"

namespace remix::automix {

// Uma linha por batida da grade; `chroma` é 12 x N e `mfcc` é K x N.
struct BeatSpectralProfileData {
    std::vector<float> rms;
    std::vector<float> low_db;
    std::vector<float> mid_db;
    std::vector<float> high_db;
    std::vector<float> peak;
    std::vector<float> centroid;
    std::vector<float> flatness;
    std::vector<float> percussive_ratio;
    std::vector<float> vocal_activity;
    std::vector<std::vector<float>> chroma;
    std::vector<std::vector<float>> mfcc;

    std::size_t size() const noexcept { return rms.size(); }
};

struct PerfilDeBatidasResultado {
    BeatSpectralProfileData profile;
    double lufs = -24.0;
    double true_peak_db = -1.0;
    std::vector<double> embedding;
    std::vector<double> loudness_short_term;
};

PerfilDeBatidasResultado extrair_perfil_batidas(const Audio &audio,
                                                const Audio *vocal_stem,
                                                const BeatGrid &grid,
                                                const Cancelamento *cancelamento = nullptr);

}  // namespace remix::automix
