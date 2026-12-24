// timeline.hpp: plano de mixagem do set e a timeline multi-deck única (compilação em segundos de saída).
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "automix/dj_effects.hpp"
#include "automix/tempo_ramp.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::automix {

struct BeatCut {
    int32_t start_beat = 0;
    int32_t end_beat = 0;
};

struct TrackPlan {
    std::string id;
    double lufs = -14.0;
    double gain_db = 0.0;
    int32_t cue_in = 0;
    int32_t cue_out = 0;
    int32_t pitch_shift_semitones = 0;
    std::vector<EffectSpec> fx;
    std::vector<LoopSpec> loops;
    std::vector<BeatCut> cuts;
};

struct AutomationCurvesPlan {
    std::vector<double> gain_a, gain_b;
    std::vector<double> eq_a_low, eq_a_mid, eq_a_high;
    std::vector<double> eq_b_low, eq_b_mid, eq_b_high;
    std::vector<double> filter_a_knob, filter_b_knob;
};

struct TransitionPlan {
    int32_t beats = 8;
    RampCurve tempo_ramp = RampCurve::s_curve;
    bool use_stems = false;
    std::string stem_mode = "none";
    std::optional<EffectSpec> fx_out;
    std::optional<EffectSpec> fx_in;
    std::optional<LoopSpec> loop_a, loop_b;
    std::optional<AutomationCurvesPlan> curves;
    std::optional<int32_t> swap_beat;
};

struct MasterPlan {
    int32_t sample_rate = 44100;
    double target_lufs = -14.0;
    double true_peak_db = -1.0;
    double crossover_low_hz = 250.0;
    double crossover_high_hz = 2500.0;
};

// Loop do Catálogo de Sons por cima de uma transição (ABI 12). `start_beat` conta do começo da janela, em batidas da janela, e pode ser negativo.
struct LoopLayerPlan {
    std::string sound_id;
    std::string role = "percussao";
    int32_t transition = 0;
    int32_t start_beat = 0;
    int32_t beats = 0;
    double gain_db = 0.0;
    int32_t semitones = 0;
    int32_t fade_in_beats = 0;
    int32_t fade_out_beats = 0;
};

struct MixPlanData {
    std::vector<TrackPlan> tracks;
    std::vector<TransitionPlan> transitions;
    std::vector<LoopLayerPlan> layers;
    MasterPlan master;
};

enum class SegmentKind { raw, warp, loop, cut };

struct DeckSegment {
    SegmentKind kind = SegmentKind::raw;
    double src_start_s = 0.0, src_end_s = 0.0;
    double out_start_s = 0.0, out_end_s = 0.0;
    std::optional<int32_t> window;
    std::optional<LoopSpec> loop;
};

struct DeckProgram {
    int32_t track_index = 0;
    double entry_s = 0.0, exit_s = 0.0;
    std::vector<DeckSegment> segments;
    int32_t pitch_semitones = 0;
};

struct TransitionWindow {
    int32_t index = 0;
    double start_s = 0.0, end_s = 0.0;
    TempoRamp ramp;
    double a_start_beat = 0.0, b_start_beat = 0.0;
    double b_resume_beat = 0.0;  // posição de B na fonte ao fim da janela, descontadas as repetições
    double tempo_scale = 1.0;
    std::optional<double> swap_s;
    double duration_s() const { return end_s > start_s ? end_s - start_s : 0.0; }
};

struct SetTimeline {
    int32_t sample_rate = 44100;
    double duration_s = 0.0;
    std::vector<DeckProgram> decks;
    std::vector<TransitionWindow> windows;
    std::vector<double> track_offsets_s;
};

MixPlanData parse_mix_plan(const nlohmann::json &j);
std::vector<BeatGrid> parse_grids(const nlohmann::json &j);

// 0.5 / 1.0 / 2.0: a mesma regra de oitava de andamento do planejador.
double tempo_scale_for(double bpm_a, double bpm_b);

// Janela da transição `index`, começando em `start_s` na saída.
TransitionWindow make_window(const MixPlanData &plan, const BeatGrid &ga, const BeatGrid &gb, int32_t index, double start_s);

// Lança ErroDeEntrada quando uma faixa não tem tempo sozinha entre as transições.
SetTimeline compile_timeline(const MixPlanData &plan, const std::vector<BeatGrid> &grids, int32_t sample_rate);

nlohmann::json timeline_to_json(const SetTimeline &t);

}  // namespace remix::automix
