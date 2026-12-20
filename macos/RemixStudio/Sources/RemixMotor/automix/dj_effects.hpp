// dj_effects.hpp: Biblioteca de 15 efeitos DJ sincronizados ao BPM, loops e waveform RGB 3-bandas.
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "automix/tempo_ramp.hpp"
#include "comum/audio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::automix {

struct LoopSpec {
    double at_beat = 0.0;
    double length_beats = 4.0;
    int32_t repeats = 2;
    std::string mode = "repeat";
    std::string role = "solo_hook";
    nlohmann::json params = nlohmann::json::object();
};

struct EffectSpec {
    std::string kind;
    double at_beat = 0.0;
    double duration_beats = 4.0;
    nlohmann::json params = nlohmann::json::object();
};

struct WaveformRGB {
    std::vector<float> amp;
    std::vector<float> low;
    std::vector<float> mid;
    std::vector<float> high;
    std::vector<float> rms;
};

Audio effect_filter_sweep(const Audio &audio,
                          const std::string &mode = "hp",
                          double start_hz = 80.0,
                          double end_hz = 4500.0,
                          double q = 1.4,
                          std::optional<double> knob_start = std::nullopt,
                          std::optional<double> knob_end = std::nullopt);

Audio effect_echo_out(const Audio &audio,
                      double bpm,
                      double subdivision = 0.75,
                      double feedback = 0.55,
                      double wet_mix = 0.75,
                      double dry_fade_start = 0.35,
                      double tone_low_hz = 320.0,
                      double tone_high_hz = 5200.0,
                      double tail_beats = 0.0,
                      bool wet_only = false);

Audio effect_reverb_wash(const Audio &audio,
                         double room_size = 0.85,
                         double damping = 0.4,
                         double wet_start = 0.05,
                         double wet_end = 0.80,
                         double dry_end = 0.15,
                         double pre_hpf_hz = 220.0,
                         double tail_seconds = 0.0,
                         bool wet_only = false);

Audio effect_beat_repeat(const Audio &audio,
                         double bpm,
                         const std::vector<double> &divisions = {0.5, 0.25, 0.125},
                         std::optional<double> hpf_start_hz = 150.0,
                         std::optional<double> hpf_end_hz = 2800.0);

Audio effect_vinyl_brake(const Audio &audio,
                         double curve_power = 2.0,
                         double end_fade_ratio = 0.12);

Audio effect_flanger(const Audio &audio,
                     double bpm,
                     double period_beats = 4.0,
                     double min_ms = 0.6,
                     double max_ms = 5.5,
                     double feedback = 0.45,
                     double mix = 0.5,
                     bool isolate_low = true,
                     double low_hz = 220.0);

Audio effect_eq_kill(const Audio &audio,
                     const std::string &band = "low",
                     double gain = 0.0,
                     double low_hz = 250.0,
                     double high_hz = 2500.0);

Audio effect_backspin(const Audio &audio,
                      double speed_end = 5.5,
                      double curve_power = 2.2,
                      double end_fade_ratio = 0.18);

Audio effect_trans_gate(const Audio &audio,
                        double bpm,
                        double subdivision = 0.25,
                        double duty = 0.45,
                        double depth = 0.90,
                        double attack_ms = 4.0,
                        double release_ms = 12.0,
                        const std::vector<int32_t> &pattern = {},
                        bool isolate_low = true,
                        double low_hz = 220.0);

Audio effect_phaser(const Audio &audio,
                    double bpm,
                    double period_beats = 8.0,
                    double min_hz = 260.0,
                    double max_hz = 3400.0,
                    int32_t stages = 6,
                    double feedback = 0.45,
                    double mix = 0.55,
                    bool isolate_low = true,
                    double low_hz = 220.0);

Audio effect_noise_riser(const Audio &audio,
                         const std::string &mode = "up",
                         double start_hz = 280.0,
                         double end_hz = 8200.0,
                         double q = 2.6,
                         double level = 0.28,
                         double mix_dry = 1.0,
                         uint64_t seed = 42);

Audio effect_spiral_echo(const Audio &audio,
                         double bpm,
                         double subdivision = 0.5,
                         double feedback = 0.62,
                         double wet_mix = 0.72,
                         double pitch_ratio = 1.06,
                         double dry_fade_start = 0.50,
                         double tail_beats = 2.0,
                         bool wet_only = false);

Audio effect_bitcrush(const Audio &audio,
                      double bits = 6.0,
                      int32_t downsample = 6,
                      double mix = 0.75,
                      bool ramp = true,
                      bool isolate_low = true,
                      double low_hz = 220.0);

Audio effect_slip_roll(const Audio &audio,
                       double bpm,
                       double loop_beats = 0.5,
                       std::optional<double> hpf_start_hz = 120.0,
                       std::optional<double> hpf_end_hz = 1800.0,
                       double stutter_fade_ms = 4.0,
                       std::optional<double> roll_beats = std::nullopt);

Audio effect_sub_drop(const Audio &audio,
                      double bpm,
                      double start_hz = 92.0,
                      double end_hz = 34.0,
                      double level = 0.42,
                      double decay_beats = 2.5,
                      bool wet_only = false);

Audio render_loop_clip(const Audio &slice_audio,
                       double bpm,
                       const LoopSpec &spec,
                       std::optional<int64_t> target_samples = std::nullopt);

Audio apply_effect_clip(const Audio &audio,
                        double bpm,
                        const EffectSpec &spec,
                        bool wet_only = false);

Audio apply_track_effects(const Audio &audio,
                          const BeatGrid &grid,
                          const std::vector<EffectSpec> &effects,
                          double offset_seconds = 0.0);

WaveformRGB compute_waveform_rgb(const Audio &audio, int32_t n_bins = 420);

}  // namespace remix::automix
