// tempo_ramp.hpp: Grade de batidas e rampa contínua de andamento com integração analítica de fase.
#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace remix::automix {

enum class RampCurve {
    constant,
    linear,
    s_curve,
};

RampCurve parse_ramp_curve(const std::string &name);
std::string to_string(RampCurve curve);

struct BeatGrid {
    std::vector<double> times;
    std::vector<int32_t> downbeats;
    int32_t beats_per_bar = 4;

    static BeatGrid regular(double bpm, int32_t count, double offset = 0.0,
                            int32_t beats_per_bar = 4, int32_t first_downbeat = 0);

    void validate() const;
    double period() const;
    double bpm() const;
    int32_t downbeat_phase() const;
    std::size_t size() const noexcept { return times.size(); }

    double time(double beat) const;
    double beat(double t) const;
    std::vector<double> times_array(const std::vector<double> &beats) const;
    std::vector<double> beats_array(const std::vector<double> &ts) const;
    double local_bpm(double beat) const;
    BeatGrid regularized(int32_t half_window = 12, double clip_sigma = 2.5,
                         double floor_seconds = 0.002, int32_t max_iter = 4) const;
};

struct TempoRamp {
    double bpm_start = 120.0;
    double bpm_end = 120.0;
    double beats = 16.0;
    RampCurve curve = RampCurve::s_curve;

    void validate() const;
    bool is_flat() const noexcept;
    double duration() const;

    double bpm_at_beat(double phi) const;
    double time(double phi) const;
    double beat(double t) const;
    double speed_ratio(double phi, double source_bpm) const;
};

}  // namespace remix::automix
