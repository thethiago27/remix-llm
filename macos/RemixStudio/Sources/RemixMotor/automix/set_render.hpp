// set_render.hpp: render multi-deck do set (transição isolada e set completo) e a master do set, tudo no motor.
#pragma once

#include <functional>
#include <string>
#include <vector>

#include "automix/dj_effects.hpp"
#include "automix/timeline.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"

namespace remix::automix {

struct DeckStems {
    const Audio *vocals = nullptr;
    const Audio *instrumental = nullptr;
};

// Um loop do Catálogo que as camadas do plano podem citar pelo id.
struct LoopSource {
    std::string id;
    const Audio *audio = nullptr;
    int32_t bars = 0;
};

struct MasterResult {
    Audio audio;
    double lufs = -70.0;
    double true_peak_db = -120.0;
};

struct RenderResult {
    Audio audio;
    double lufs = -70.0;
    double true_peak_db = -120.0;
    double kick_offset_ms = 0.0;
    double kick_confidence = 0.0;
    WaveformRGB waveform;
    SetTimeline timeline;  // só no render do set
};

using ProgressFn = std::function<void(double fracao, const std::string &etapa)>;

// Fades lineares/cosseno nas pontas, ganho até `max_gain_db` para o LUFS alvo e limitador True-Peak (EBU R128).
MasterResult master_set(const Audio &entrada, double target_lufs, double true_peak_db, double fade_in_s, double fade_out_s,
                        double max_gain_db = 6.0);

RenderResult render_transition(const MixPlanData &plan, int32_t index, const Audio &audio_a, const Audio &audio_b,
                               const BeatGrid &grid_a, const BeatGrid &grid_b, const DeckStems &stems_a,
                               const DeckStems &stems_b, bool high_quality, const Cancelamento *cancelamento,
                               const std::vector<LoopSource> &loops = {});

RenderResult render_set(const MixPlanData &plan, const std::vector<const Audio *> &audios, const std::vector<BeatGrid> &grids,
                        const std::vector<DeckStems> &stems, bool high_quality, const Cancelamento *cancelamento,
                        const ProgressFn &progresso, const std::vector<LoopSource> &loops = {});

nlohmann::json waveform_to_json(const WaveformRGB &wf);

}  // namespace remix::automix
