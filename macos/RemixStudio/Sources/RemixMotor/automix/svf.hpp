// svf.hpp: Filtro ressonante Cytomic TPT-SVF e filtro bipolar DJ Color FX (LPF/HPF).
#pragma once

#include <string>
#include <vector>

#include "comum/audio.hpp"

namespace remix::automix {

enum class SVFMode {
    lp,
    hp,
    bp,
    notch,
};

SVFMode parse_svf_mode(const std::string &mode);

Audio svf_filter(const Audio &audio,
                 const std::vector<double> &cutoff_hz,
                 const std::vector<double> &q,
                 SVFMode mode = SVFMode::lp);

Audio dj_color_filter(const Audio &audio,
                      const std::vector<double> &knob,
                      double resonance = 1.25);

}  // namespace remix::automix
