// crossover.hpp: Isolador EQ DJ de 3 bandas Linkwitz-Riley de 4ª ordem (LR4) com compensação All-Pass.
#pragma once

#include <string>
#include <vector>

#include "comum/audio.hpp"
#include "dsp/filtros.hpp"

namespace remix::automix {

struct LR4ThreeBandFilter {
    double sr = 44100.0;
    double low_hz = 250.0;
    double high_hz = 2500.0;
    dsp::Sos sos_lp_low;
    dsp::Sos sos_hp_low;
    dsp::Sos sos_lp_high;
    dsp::Sos sos_hp_high;
    dsp::Sos sos_ap_high;
};

struct ThreeBands {
    Audio low;
    Audio mid;
    Audio high;
};

// Butterworth de 2ª ordem em cascata duas vezes: o filtro LR4 de uma banda ("lowpass" ou "highpass").
dsp::Sos lr4_sos(double fc, double sr, const std::string &btype);

LR4ThreeBandFilter design_lr4_3band(double sr, double low_hz = 250.0, double high_hz = 2500.0);

ThreeBands split_3band(const Audio &audio, double low_hz = 250.0, double high_hz = 2500.0,
                       const LR4ThreeBandFilter *crossover = nullptr);

Audio apply_3band_eq(const Audio &audio,
                     const std::vector<float> &g_low,
                     const std::vector<float> &g_mid,
                     const std::vector<float> &g_high,
                     double low_hz = 250.0,
                     double high_hz = 2500.0,
                     const LR4ThreeBandFilter *crossover = nullptr);

}  // namespace remix::automix
