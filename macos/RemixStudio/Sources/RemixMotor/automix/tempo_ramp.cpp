#include "automix/tempo_ramp.hpp"

#include <algorithm>
#include <cmath>
#include <numbers>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"

namespace remix::automix {

namespace {

constexpr double kPi = std::numbers::pi_v<double>;

}  // namespace

RampCurve parse_ramp_curve(const std::string &name) {
    if (name == "constant") return RampCurve::constant;
    if (name == "linear") return RampCurve::linear;
    if (name == "s_curve") return RampCurve::s_curve;
    throw ErroDeEntrada("curva de andamento desconhecida: '" + name + "'");
}

std::string to_string(RampCurve curve) {
    switch (curve) {
        case RampCurve::constant: return "constant";
        case RampCurve::linear: return "linear";
        case RampCurve::s_curve: return "s_curve";
    }
    return "s_curve";
}

BeatGrid BeatGrid::regular(double bpm, int32_t count, double offset,
                           int32_t beats_per_bar, int32_t first_downbeat) {
    if (!std::isfinite(bpm) || bpm <= 0.0) {
        throw ErroDeEntrada("BPM precisa ser maior que zero.");
    }
    if (count < 2) {
        throw ErroDeEntrada("a grade precisa de pelo menos 2 batidas.");
    }
    if (beats_per_bar < 1) {
        throw ErroDeEntrada("beats_per_bar precisa ser >= 1.");
    }
    BeatGrid g;
    g.beats_per_bar = beats_per_bar;
    const double step = 60.0 / bpm;
    g.times.resize(static_cast<std::size_t>(count));
    for (int32_t i = 0; i < count; ++i) {
        g.times[static_cast<std::size_t>(i)] = offset + static_cast<double>(i) * step;
    }
    const int32_t start = ((first_downbeat % beats_per_bar) + beats_per_bar) % beats_per_bar;
    for (int32_t d = start; d < count; d += beats_per_bar) {
        g.downbeats.push_back(d);
    }
    return g;
}

void BeatGrid::validate() const {
    if (times.size() < 2) {
        throw ErroDeEntrada("a grade precisa de pelo menos 2 batidas.");
    }
    for (std::size_t i = 1; i < times.size(); ++i) {
        if (!std::isfinite(times[i - 1]) || !std::isfinite(times[i]) || times[i] <= times[i - 1]) {
            throw ErroDeEntrada("as batidas precisam estar em ordem estritamente crescente.");
        }
    }
    if (beats_per_bar < 1) {
        throw ErroDeEntrada("beats_per_bar precisa ser >= 1.");
    }
    const auto n = static_cast<int32_t>(times.size());
    for (int32_t d : downbeats) {
        if (d < 0 || d >= n) {
            throw ErroDeEntrada("índice de downbeat fora dos limites da grade.");
        }
    }
}

double BeatGrid::period() const {
    validate();
    std::vector<double> diffs;
    diffs.reserve(times.size() - 1);
    for (std::size_t i = 1; i < times.size(); ++i) {
        diffs.push_back(times[i] - times[i - 1]);
    }
    return mediana(std::move(diffs));
}

double BeatGrid::bpm() const {
    return 60.0 / period();
}

int32_t BeatGrid::downbeat_phase() const {
    if (downbeats.empty()) return 0;
    std::vector<int32_t> counts(static_cast<std::size_t>(beats_per_bar), 0);
    for (int32_t d : downbeats) {
        counts[static_cast<std::size_t>(d % beats_per_bar)] += 1;
    }
    int32_t best = 0;
    for (int32_t k = 1; k < beats_per_bar; ++k) {
        if (counts[static_cast<std::size_t>(k)] > counts[static_cast<std::size_t>(best)]) {
            best = k;
        }
    }
    return best;
}

double BeatGrid::time(double beat) const {
    const double last = static_cast<double>(times.size() - 1);
    if (beat < 0.0) {
        return times.front() + beat * period();
    }
    if (beat >= last) {
        return times.back() + (beat - last) * period();
    }
    const auto i = static_cast<std::size_t>(std::floor(beat));
    const double frac = beat - static_cast<double>(i);
    return times[i] + frac * (times[i + 1] - times[i]);
}

double BeatGrid::beat(double t) const {
    if (t < times.front()) {
        return (t - times.front()) / period();
    }
    if (t >= times.back()) {
        return static_cast<double>(times.size() - 1) + (t - times.back()) / period();
    }
    const auto it = std::upper_bound(times.begin(), times.end(), t);
    const auto i = static_cast<std::size_t>(std::distance(times.begin(), it) - 1);
    return static_cast<double>(i) + (t - times[i]) / (times[i + 1] - times[i]);
}

std::vector<double> BeatGrid::times_array(const std::vector<double> &beats) const {
    const double p = period();
    const double last = static_cast<double>(times.size() - 1);
    std::vector<double> out(beats.size());
    for (std::size_t idx = 0; idx < beats.size(); ++idx) {
        const double b = beats[idx];
        if (b < 0.0) {
            out[idx] = times.front() + b * p;
        } else if (b >= last) {
            out[idx] = times.back() + (b - last) * p;
        } else {
            const auto i = static_cast<std::size_t>(std::floor(b));
            const double frac = b - static_cast<double>(i);
            out[idx] = times[i] + frac * (times[i + 1] - times[i]);
        }
    }
    return out;
}

std::vector<double> BeatGrid::beats_array(const std::vector<double> &ts) const {
    const double p = period();
    const double last = static_cast<double>(times.size() - 1);
    std::vector<double> out(ts.size());
    for (std::size_t idx = 0; idx < ts.size(); ++idx) {
        const double t = ts[idx];
        if (t < times.front()) {
            out[idx] = (t - times.front()) / p;
        } else if (t >= times.back()) {
            out[idx] = last + (t - times.back()) / p;
        } else {
            const auto it = std::upper_bound(times.begin(), times.end(), t);
            const auto i = static_cast<std::size_t>(std::distance(times.begin(), it) - 1);
            out[idx] = static_cast<double>(i) + (t - times[i]) / (times[i + 1] - times[i]);
        }
    }
    return out;
}

double BeatGrid::local_bpm(double beat) const {
    const auto last_interval = static_cast<int64_t>(times.size()) - 2;
    const auto i = static_cast<std::size_t>(std::clamp<int64_t>(static_cast<int64_t>(std::floor(beat)), 0, last_interval));
    return 60.0 / (times[i + 1] - times[i]);
}

BeatGrid BeatGrid::regularized(int32_t half_window, double clip_sigma,
                               double floor_seconds, int32_t max_iter) const {
    validate();
    const auto n = static_cast<int32_t>(times.size());
    if (n < 4) return *this;

    const int32_t w_len = std::min(n, 2 * half_window + 1);
    std::vector<double> out(times.size());
    std::vector<double> x(static_cast<std::size_t>(w_len));
    std::vector<double> y(static_cast<std::size_t>(w_len));
    std::vector<uint8_t> keep(static_cast<std::size_t>(w_len));
    std::vector<uint8_t> new_keep(static_cast<std::size_t>(w_len));
    std::vector<double> abs_res;
    abs_res.reserve(static_cast<std::size_t>(w_len));

    for (int32_t i = 0; i < n; ++i) {
        const int32_t lo = std::max(0, std::min(i - half_window, n - w_len));
        for (int32_t j = 0; j < w_len; ++j) {
            x[static_cast<std::size_t>(j)] = static_cast<double>(lo + j - i);
            y[static_cast<std::size_t>(j)] = times[static_cast<std::size_t>(lo + j)];
            keep[static_cast<std::size_t>(j)] = 1;
        }
        double value = times[static_cast<std::size_t>(i)];
        for (int32_t it = 0; it < max_iter; ++it) {
            double s0 = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
            for (int32_t j = 0; j < w_len; ++j) {
                if (!keep[static_cast<std::size_t>(j)]) continue;
                const double xj = x[static_cast<std::size_t>(j)];
                const double yj = y[static_cast<std::size_t>(j)];
                s0 += 1.0;
                sx += xj;
                sy += yj;
                sxx += xj * xj;
                sxy += xj * yj;
            }
            const double den = s0 * sxx - sx * sx;
            if (s0 < 3.0 || den <= 0.0) break;
            const double slope = (s0 * sxy - sx * sy) / den;
            value = (sy - slope * sx) / s0;
            abs_res.clear();
            for (int32_t j = 0; j < w_len; ++j) {
                if (!keep[static_cast<std::size_t>(j)]) continue;
                const double r = std::abs(y[static_cast<std::size_t>(j)] - (value + slope * x[static_cast<std::size_t>(j)]));
                abs_res.push_back(r);
            }
            const double scale = std::max(floor_seconds, 1.4826 * mediana(abs_res));
            int32_t kept_count = 0;
            bool changed = false;
            for (int32_t j = 0; j < w_len; ++j) {
                const double r = std::abs(y[static_cast<std::size_t>(j)] - (value + slope * x[static_cast<std::size_t>(j)]));
                const uint8_t nk = (r <= clip_sigma * scale) ? 1 : 0;
                new_keep[static_cast<std::size_t>(j)] = nk;
                kept_count += nk;
                if (nk != keep[static_cast<std::size_t>(j)]) changed = true;
            }
            if (kept_count < 3 || !changed) break;
            keep.swap(new_keep);
        }
        out[static_cast<std::size_t>(i)] = value;
    }

    const double min_step = 0.25 * period();
    for (std::size_t i = 1; i < out.size(); ++i) {
        if (out[i] < out[i - 1] + min_step) {
            out[i] = out[i - 1] + min_step;
        }
    }

    BeatGrid res;
    res.times = std::move(out);
    res.downbeats = downbeats;
    res.beats_per_bar = beats_per_bar;
    return res;
}

void TempoRamp::validate() const {
    if (!std::isfinite(bpm_start) || bpm_start <= 0.0 ||
        !std::isfinite(bpm_end) || bpm_end <= 0.0) {
        throw ErroDeEntrada("BPMs da rampa precisam ser maiores que zero.");
    }
    if (!std::isfinite(beats) || beats <= 0.0) {
        throw ErroDeEntrada("duração em batidas da rampa precisa ser maior que zero.");
    }
}

bool TempoRamp::is_flat() const noexcept {
    return curve == RampCurve::constant || std::abs(bpm_end - bpm_start) < 1e-6;
}

double TempoRamp::duration() const {
    return time(beats);
}

double TempoRamp::bpm_at_beat(double phi) const {
    validate();
    const double u = std::clamp(phi / beats, 0.0, 1.0);
    if (is_flat()) return bpm_start;
    if (curve == RampCurve::linear) {
        return bpm_start + (bpm_end - bpm_start) * u;
    }
    const double a = 0.5 * (bpm_start + bpm_end);
    const double b = 0.5 * (bpm_end - bpm_start);
    return a - b * std::cos(kPi * u);
}

double TempoRamp::time(double phi) const {
    validate();
    const double p = std::clamp(phi, 0.0, beats);
    const double u = p / beats;
    if (is_flat()) {
        return 60.0 * p / bpm_start;
    }
    if (curve == RampCurve::linear) {
        const double delta = bpm_end - bpm_start;
        return (60.0 * beats / delta) * std::log1p((delta / bpm_start) * u);
    }
    const double geom = std::sqrt(bpm_start * bpm_end);
    const double ratio = std::sqrt(bpm_end / bpm_start);
    const double half_angle = 0.5 * kPi * u;
    const double ang = std::atan2(ratio * std::sin(half_angle), std::cos(half_angle));
    return (120.0 * beats / (kPi * geom)) * ang;
}

double TempoRamp::beat(double t) const {
    validate();
    const double dur = duration();
    const double ts = std::clamp(t, 0.0, dur);
    if (is_flat()) {
        return ts * (bpm_start / 60.0);
    }
    if (curve == RampCurve::linear) {
        const double delta = bpm_end - bpm_start;
        return (beats * bpm_start / delta) * std::expm1(delta * ts / (60.0 * beats));
    }
    const double geom = std::sqrt(bpm_start * bpm_end);
    const double inv_ratio = std::sqrt(bpm_start / bpm_end);
    const double theta = (kPi * geom / (120.0 * beats)) * ts;
    const double u = (2.0 / kPi) * std::atan2(inv_ratio * std::sin(theta), std::cos(theta));
    return beats * u;
}

double TempoRamp::speed_ratio(double phi, double source_bpm) const {
    if (!std::isfinite(source_bpm) || source_bpm <= 0.0) {
        throw ErroDeEntrada("source_bpm precisa ser maior que zero.");
    }
    return bpm_at_beat(phi) / source_bpm;
}

}  // namespace remix::automix
