#include "automix/dj_effects.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <functional>
#include <numbers>

#include "automix/crossover.hpp"
#include "automix/stretch.hpp"
#include "automix/svf.hpp"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "comum/pcg64.hpp"
#include "dsp/filtros.hpp"
#include "efeitos/reverb.hpp"
#include "render/time_stretch.hpp"

namespace remix::automix {

namespace {

constexpr double kPi = std::numbers::pi_v<double>;

dsp::Sos lr4_hpf_sos(double fc, double sr) {
    const double wn = std::min(std::max(20.0, fc), 0.45 * sr);
    const dsp::Sos b2 = dsp::butter(2, {wn}, "highpass", sr);
    dsp::Sos out;
    out.reserve(b2.size() * 2);
    for (const auto &s : b2) out.push_back(s);
    for (const auto &s : b2) out.push_back(s);
    return out;
}

Audio sosfilt_audio(const Audio &audio, const dsp::Sos &sos) {
    const auto n = static_cast<std::size_t>(audio.amostras);
    Audio out(audio.canais, audio.amostras, audio.taxa);
    if (n == 0) return out;
    std::vector<double> x64(n);
    for (int32_t c = 0; c < audio.canais; ++c) {
        const float *src = audio.canal(c);
        for (std::size_t i = 0; i < n; ++i) x64[i] = static_cast<double>(src[i]);
        const auto y64 = dsp::sosfilt(sos, x64.data(), n);
        float *dst = out.canal(c);
        for (std::size_t i = 0; i < n; ++i) dst[i] = static_cast<float>(y64[i]);
    }
    return out;
}

Audio apply_mid_high_fx(const Audio &audio,
                        const std::function<Audio(const Audio &)> &fn,
                        double low_hz = 220.0,
                        double high_hz = 2500.0) {
    const Audio x = ensure_stereo(audio);
    const double fc_lo = std::max(200.0, low_hz);
    const double fc_hi = std::min(0.45 * x.taxa, std::max(fc_lo * 2.0, high_hz));
    if (fc_lo >= fc_hi || fc_hi >= 0.48 * x.taxa) {
        return ensure_stereo(fn(x));
    }
    const auto co = design_lr4_3band(x.taxa, fc_lo, fc_hi);
    const auto bands = split_3band(x, fc_lo, fc_hi, &co);
    Audio mid_high(2, x.amostras, x.taxa);
    for (int32_t c = 0; c < 2; ++c) {
        const float *m = bands.mid.canal(c);
        const float *h = bands.high.canal(c);
        float *dst = mid_high.canal(c);
        for (int64_t i = 0; i < x.amostras; ++i) dst[i] = m[i] + h[i];
    }
    const Audio fx_mh = ensure_stereo(fn(mid_high));
    if (fx_mh.amostras != bands.low.amostras) return fx_mh;
    Audio out(2, x.amostras, x.taxa);
    for (int32_t c = 0; c < 2; ++c) {
        const float *l = bands.low.canal(c);
        const float *fx = fx_mh.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < x.amostras; ++i) dst[i] = l[i] + fx[i];
    }
    return out;
}

std::vector<float> raised_cosine_ramp(int64_t n) {
    std::vector<float> r(static_cast<std::size_t>(std::max<int64_t>(0, n)));
    if (n <= 0) return r;
    if (n == 1) {
        r[0] = 1.0f;
        return r;
    }
    const double inv = 1.0 / static_cast<double>(n - 1);
    for (int64_t i = 0; i < n; ++i) {
        r[static_cast<std::size_t>(i)] = static_cast<float>(0.5 * (1.0 - std::cos(kPi * static_cast<double>(i) * inv)));
    }
    return r;
}

int64_t musical_fade_samples(double sr, double bpm, double beats, int64_t max_samples) {
    const double beat_sec = 60.0 / std::max(20.0, bpm);
    const double sec = std::clamp(beats * beat_sec, 0.025, 0.300);
    return std::min<int64_t>(std::max<int64_t>(16, static_cast<int64_t>(std::llround(sec * sr))),
                             std::max<int64_t>(0, max_samples));
}

Audio tile_power_complementary(const Audio &grain, int64_t length, int64_t fade) {
    const Audio g = ensure_stereo(grain);
    const int64_t gl = g.amostras;
    if (gl < 8 || length <= 0) {
        return Audio(2, std::max<int64_t>(0, length), g.taxa);
    }
    const int64_t f = std::min<int64_t>(fade, gl / 4);
    Audio buf(2, length, g.taxa);

    std::vector<float> w, wi;
    if (f > 1) {
        double num = 0.0, e_tail = 0.0, e_head = 0.0;
        for (int32_t c = 0; c < 2; ++c) {
            const float *gc = g.canal(c);
            for (int64_t i = 0; i < f; ++i) {
                const double a = static_cast<double>(gc[gl - f + i]);
                const double b = static_cast<double>(gc[i]);
                num += a * b;
                e_tail += a * a;
                e_head += b * b;
            }
        }
        const double den = std::sqrt(e_tail * e_head);
        const double r = (den > 1e-12) ? std::clamp(num / den, -0.99, 1.0) : 1.0;
        w.resize(static_cast<std::size_t>(f));
        wi.resize(static_cast<std::size_t>(f));
        const double inv = 1.0 / static_cast<double>(f - 1);
        for (int64_t i = 0; i < f; ++i) {
            const double w0 = static_cast<double>(i) * inv;
            const double wi0 = 1.0 - w0;
            const double norm = std::sqrt(w0 * w0 + 2.0 * r * w0 * wi0 + wi0 * wi0 + 1e-12);
            w[static_cast<std::size_t>(i)] = static_cast<float>(w0 / norm);
            wi[static_cast<std::size_t>(i)] = static_cast<float>(wi0 / norm);
        }
    }

    int64_t pos = 0;
    bool first = true;
    while (pos < length) {
        const int64_t take = std::min(gl, length - pos);
        if (!first && !w.empty()) {
            const int64_t ov = std::min(f, take);
            for (int32_t c = 0; c < 2; ++c) {
                const float *gc = g.canal(c);
                float *dst = buf.canal(c) + pos;
                for (int64_t i = 0; i < ov; ++i) {
                    dst[i] = gc[gl - f + i] * wi[static_cast<std::size_t>(i)] +
                             gc[i] * w[static_cast<std::size_t>(i)];
                }
                if (take > ov) {
                    std::memcpy(dst + ov, gc + ov, static_cast<std::size_t>(take - ov) * sizeof(float));
                }
            }
        } else {
            for (int32_t c = 0; c < 2; ++c) {
                std::memcpy(buf.canal(c) + pos, g.canal(c), static_cast<std::size_t>(take) * sizeof(float));
            }
        }
        pos += gl;
        first = false;
    }
    return buf;
}

void crossfade_power_complementary_inplace(const float *prev_l, const float *prev_r,
                                           float *next_l, float *next_r, int64_t f) {
    if (f <= 1) return;
    double num = 0.0, ea = 0.0, eb = 0.0;
    for (int64_t i = 0; i < f; ++i) {
        const double al = prev_l[i], ar = prev_r[i];
        const double bl = next_l[i], br = next_r[i];
        num += al * bl + ar * br;
        ea += al * al + ar * ar;
        eb += bl * bl + br * br;
    }
    const double den = std::sqrt(ea * eb);
    const double r = (den > 1e-12) ? std::clamp(num / den, -0.99, 1.0) : 1.0;
    const double inv = 1.0 / static_cast<double>(f - 1);
    for (int64_t i = 0; i < f; ++i) {
        const double w0 = static_cast<double>(i) * inv;
        const double wi0 = 1.0 - w0;
        const double norm = std::sqrt(w0 * w0 + 2.0 * r * w0 * wi0 + wi0 * wi0 + 1e-12);
        const auto w = static_cast<float>(w0 / norm);
        const auto wi = static_cast<float>(wi0 / norm);
        next_l[i] = prev_l[i] * wi + next_l[i] * w;
        next_r[i] = prev_r[i] * wi + next_r[i] * w;
    }
}

// Interpolação cúbica Catmull-Rom de precisão float64 sobre amostra uniformemente espaçada.
float cubic_sample(const float *y, int64_t n, double pos) {
    if (n <= 0) return 0.0f;
    if (n == 1) return y[0];
    const double clamped = std::clamp(pos, 0.0, static_cast<double>(n - 1));
    const auto i1 = static_cast<int64_t>(std::floor(clamped));
    if (i1 >= n - 1) return y[n - 1];
    const double t = clamped - static_cast<double>(i1);
    const int64_t i0 = std::max<int64_t>(0, i1 - 1);
    const int64_t i2 = std::min<int64_t>(n - 1, i1 + 1);
    const int64_t i3 = std::min<int64_t>(n - 1, i1 + 2);
    const double y0 = y[i0], y1 = y[i1], y2 = y[i2], y3 = y[i3];
    const double a0 = -0.5 * y0 + 1.5 * y1 - 1.5 * y2 + 0.5 * y3;
    const double a1 = y0 - 2.5 * y1 + 2.0 * y2 - 0.5 * y3;
    const double a2 = -0.5 * y0 + 0.5 * y2;
    const double a3 = y1;
    return static_cast<float>(((a0 * t + a1) * t + a2) * t + a3);
}

double json_num(const nlohmann::json &p, const char *key, double fallback) {
    auto it = p.find(key);
    if (it == p.end() || it->is_null()) return fallback;
    if (it->is_number()) return it->get<double>();
    return fallback;
}

std::optional<double> json_opt_num(const nlohmann::json &p, const char *key, std::optional<double> fallback) {
    auto it = p.find(key);
    if (it == p.end()) return fallback;
    if (it->is_null()) return std::nullopt;
    if (it->is_number()) return it->get<double>();
    return fallback;
}

bool json_bool(const nlohmann::json &p, const char *key, bool fallback) {
    auto it = p.find(key);
    if (it == p.end() || it->is_null()) return fallback;
    if (it->is_boolean()) return it->get<bool>();
    return fallback;
}

std::string json_str(const nlohmann::json &p, const char *key, const std::string &fallback) {
    auto it = p.find(key);
    if (it == p.end() || it->is_null()) return fallback;
    if (it->is_string()) return it->get<std::string>();
    return fallback;
}

}  // namespace

Audio effect_filter_sweep(const Audio &audio,
                          const std::string &mode,
                          double start_hz,
                          double end_hz,
                          double q,
                          std::optional<double> knob_start,
                          std::optional<double> knob_end) {
    const Audio x = ensure_stereo(audio);
    const auto n = static_cast<std::size_t>(x.amostras);
    if (n == 0) return x;

    if (mode == "color" || (knob_start.has_value() && knob_end.has_value())) {
        const double ks = knob_start.value_or(-0.7);
        const double ke = knob_end.value_or(0.7);
        return dj_color_filter(x, linspace(ks, ke, static_cast<int64_t>(n), true), q);
    }

    const double s_hz = std::max(20.0, start_hz);
    const double e_hz = std::max(20.0, end_hz);
    const double ratio = e_hz / s_hz;
    const auto u = linspace(0.0, 1.0, static_cast<int64_t>(n), true);
    std::vector<double> cutoff(n);
    for (std::size_t i = 0; i < n; ++i) {
        cutoff[i] = s_hz * std::pow(ratio, u[i]);
    }
    const SVFMode svf_mode = (mode == "hp" || mode == "hpf" || mode == "highpass") ? SVFMode::hp : SVFMode::lp;
    return svf_filter(x, cutoff, {q}, svf_mode);
}

Audio effect_echo_out(const Audio &audio,
                      double bpm,
                      double subdivision,
                      double feedback,
                      double wet_mix,
                      double dry_fade_start,
                      double tone_low_hz,
                      double tone_high_hz,
                      double tail_beats,
                      bool wet_only) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    const double sr = x.taxa;
    const double eff_bpm = std::max(20.0, bpm);
    const auto tail_samples = std::max<int64_t>(0, static_cast<int64_t>(std::llround(std::max(0.0, tail_beats) * (60.0 / eff_bpm) * sr)));
    const int64_t total = n + tail_samples;

    Audio padded(2, total, sr);
    if (n > 0) {
        const auto bytes = static_cast<std::size_t>(n) * sizeof(float);
        std::memcpy(padded.canal(0), x.canal(0), bytes);
        std::memcpy(padded.canal(1), x.canal(1), bytes);
    }

    const double delay_sec = std::max(0.02, subdivision * (60.0 / eff_bpm));
    const auto delay_samples = std::max<std::size_t>(1, static_cast<std::size_t>(std::llround(delay_sec * sr)));

    std::vector<float> dry_env(static_cast<std::size_t>(total), 0.0f);
    const double fade_start = std::clamp(dry_fade_start, 0.0, 0.95);
    const auto u = linspace(0.0, 1.0, n, true);
    for (int64_t i = 0; i < n; ++i) {
        const double ui = u[static_cast<std::size_t>(i)];
        if (ui >= fade_start) {
            const double tf = (ui - fade_start) / std::max(1e-6, 1.0 - fade_start);
            dry_env[static_cast<std::size_t>(i)] = static_cast<float>(std::cos(0.5 * kPi * tf));
        } else {
            dry_env[static_cast<std::size_t>(i)] = 1.0f;
        }
    }

    const double hpf_send_hz = std::max(200.0, std::min(260.0, tone_low_hz));
    const Audio send_sig = sosfilt_audio(padded, lr4_hpf_sos(hpf_send_hz, sr));

    const double eff_low_hz = std::max(200.0, tone_low_hz);
    const double lp_alpha = 1.0 - std::exp(-2.0 * kPi * tone_high_hz / sr);
    const double rc_hp = 1.0 / (2.0 * kPi * eff_low_hz);
    const double hp_alpha = rc_hp / (rc_hp + 1.0 / sr);
    const double fb = std::clamp(feedback, 0.0, 0.92);

    Audio wet(2, total, sr);
    std::vector<double> buf_l(delay_samples, 0.0), buf_r(delay_samples, 0.0);
    double lp_l = 0.0, lp_r = 0.0;
    double hp_l_px = 0.0, hp_l_py = 0.0;
    double hp_r_px = 0.0, hp_r_py = 0.0;
    std::size_t idx = 0;
    const float *sl = send_sig.canal(0);
    const float *sr_ch = send_sig.canal(1);
    float *wl = wet.canal(0);
    float *wr = wet.canal(1);

    for (int64_t i = 0; i < total; ++i) {
        const double dl = buf_l[idx];
        const double dr = buf_r[idx];
        wl[i] = static_cast<float>(dl);
        wr[i] = static_cast<float>(dr);

        lp_l += lp_alpha * (dl - lp_l);
        lp_r += lp_alpha * (dr - lp_r);

        const double flt_l = hp_alpha * (hp_l_py + lp_l - hp_l_px);
        hp_l_px = lp_l;
        hp_l_py = flt_l;

        const double flt_r = hp_alpha * (hp_r_py + lp_r - hp_r_px);
        hp_r_px = lp_r;
        hp_r_py = flt_r;

        const double s = static_cast<double>(dry_env[static_cast<std::size_t>(i)]);
        buf_l[idx] = static_cast<double>(sl[i]) * s + fb * flt_r;
        buf_r[idx] = static_cast<double>(sr_ch[i]) * s + fb * flt_l;

        idx += 1;
        if (idx >= delay_samples) idx = 0;
    }

    Audio wet_filt = sosfilt_audio(wet, lr4_hpf_sos(std::max(200.0, hpf_send_hz - 20.0), sr));
    const auto wm = static_cast<float>(wet_mix);
    if (wet_only) {
        for (int32_t c = 0; c < 2; ++c) {
            float *p = wet_filt.canal(c);
            for (int64_t i = 0; i < total; ++i) p[i] *= wm;
        }
        return wet_filt;
    }

    Audio out(2, total, sr);
    for (int32_t c = 0; c < 2; ++c) {
        const float *p = padded.canal(c);
        const float *w = wet_filt.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < total; ++i) {
            dst[i] = p[i] * dry_env[static_cast<std::size_t>(i)] + w[i] * wm;
        }
    }
    return out;
}

Audio effect_reverb_wash(const Audio &audio,
                         double room_size,
                         double damping,
                         double wet_start,
                         double wet_end,
                         double dry_end,
                         double pre_hpf_hz,
                         double tail_seconds,
                         bool wet_only) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    const double sr = x.taxa;
    const auto tail_samples = std::max<int64_t>(0, static_cast<int64_t>(std::llround(std::max(0.0, tail_seconds) * sr)));
    const int64_t total = n + tail_samples;

    Audio padded(2, total, sr);
    if (n > 0) {
        const auto bytes = static_cast<std::size_t>(n) * sizeof(float);
        std::memcpy(padded.canal(0), x.canal(0), bytes);
        std::memcpy(padded.canal(1), x.canal(1), bytes);
    }

    const auto hpf = lr4_hpf_sos(std::max(200.0, pre_hpf_hz), sr);
    Audio rev_buf = sosfilt_audio(padded, hpf);

    efeitos::Reverb::Parametros params;
    params.room_size = static_cast<float>(std::clamp(room_size, 0.0, 1.0));
    params.damping = static_cast<float>(std::clamp(damping, 0.0, 1.0));
    params.wet_level = 1.0f;
    params.dry_level = 0.0f;
    params.width = 1.0f;
    efeitos::Reverb reverb(params);
    efeitos::Especificacao spec;
    spec.taxa = sr;
    constexpr std::size_t kBloco = 4096;
    spec.bloco_maximo = static_cast<std::uint32_t>(kBloco);
    spec.canais = 2;
    reverb.preparar(spec);
    if (total > 0) {
        float *ptrs[2] = {rev_buf.canal(0), rev_buf.canal(1)};
        const auto n_tot = static_cast<std::size_t>(total);
        for (std::size_t offset = 0; offset < n_tot; offset += kBloco) {
            const std::size_t chunk = std::min(kBloco, n_tot - offset);
            reverb.processar(efeitos::BlocoDeAudio{ptrs, 2, offset, chunk});
        }
    }
    Audio wet = sosfilt_audio(rev_buf, hpf);

    const auto u = linspace(0.0, 1.0, n, true);
    std::vector<float> wet_env(static_cast<std::size_t>(total), static_cast<float>(wet_end));
    std::vector<float> dry_env(static_cast<std::size_t>(total), 0.0f);
    for (int64_t i = 0; i < n; ++i) {
        const double ui = u[static_cast<std::size_t>(i)];
        wet_env[static_cast<std::size_t>(i)] = static_cast<float>(wet_start + (wet_end - wet_start) * std::pow(ui, 1.4));
        dry_env[static_cast<std::size_t>(i)] = static_cast<float>(1.0 + (dry_end - 1.0) * std::pow(ui, 1.6));
    }

    Audio out(2, total, sr);
    for (int32_t c = 0; c < 2; ++c) {
        const float *p = padded.canal(c);
        const float *w = wet.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < total; ++i) {
            const float ws = w[i] * wet_env[static_cast<std::size_t>(i)];
            dst[i] = wet_only ? ws : (p[i] * dry_env[static_cast<std::size_t>(i)] + ws);
        }
    }
    return out;
}

Audio effect_beat_repeat(const Audio &audio,
                         double bpm,
                         const std::vector<double> &divisions,
                         std::optional<double> hpf_start_hz,
                         std::optional<double> hpf_end_hz) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32 || divisions.empty()) return x;

    const double beat_samples = (60.0 / std::max(20.0, bpm)) * x.taxa;
    const auto n_stages = static_cast<int64_t>(divisions.size());
    const int64_t stage_len = n / n_stages;
    const int64_t fade = std::min<int64_t>(static_cast<int64_t>(std::llround(0.006 * x.taxa)),
                                           std::max<int64_t>(4, stage_len / 16));
    Audio out(2, n, x.taxa);

    for (int64_t s_idx = 0; s_idx < n_stages; ++s_idx) {
        const int64_t s0 = s_idx * stage_len;
        const int64_t s1 = (s_idx == n_stages - 1) ? n : (s_idx + 1) * stage_len;
        const int64_t cur_len = s1 - s0;
        if (cur_len <= 0) continue;
        const auto chunk_len = std::max<int64_t>(
            16, static_cast<int64_t>(std::llround(std::max(0.03125, divisions[static_cast<std::size_t>(s_idx)]) * beat_samples)));
        const int64_t src_end = std::min(n, s0 + chunk_len);
        const Audio grain = take_samples(x, s0, src_end - s0);
        if (grain.amostras < 16) {
            for (int32_t c = 0; c < 2; ++c) {
                std::memcpy(out.canal(c) + s0, x.canal(c) + s0, static_cast<std::size_t>(cur_len) * sizeof(float));
            }
            continue;
        }
        Audio chunk = tile_power_complementary(grain, cur_len, fade);
        if (s_idx > 0 && s0 > 0) {
            const int64_t f_join = std::min({fade, cur_len / 4, s0 / 4});
            if (f_join > 1) {
                crossfade_power_complementary_inplace(
                    out.canal(0) + s0 - f_join, out.canal(1) + s0 - f_join,
                    chunk.canal(0), chunk.canal(1), f_join);
            }
        }
        for (int32_t c = 0; c < 2; ++c) {
            std::memcpy(out.canal(c) + s0, chunk.canal(c), static_cast<std::size_t>(cur_len) * sizeof(float));
        }
    }

    if (hpf_start_hz.has_value() && hpf_end_hz.has_value()) {
        return effect_filter_sweep(out, "hp", *hpf_start_hz, *hpf_end_hz, 1.5);
    }
    return out;
}

Audio effect_vinyl_brake(const Audio &audio, double curve_power, double end_fade_ratio) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 16) return x;

    const double p = std::max(0.5, curve_power);
    const auto u = linspace(0.0, 1.0, n, true);
    Audio out(2, n, x.taxa);
    const float *xl = x.canal(0);
    const float *xr = x.canal(1);
    float *ol = out.canal(0);
    float *or_ch = out.canal(1);
    const double max_pos = static_cast<double>(n - 1);
    for (int64_t i = 0; i < n; ++i) {
        const double src_pos = (max_pos / (p + 1.0)) * (1.0 - std::pow(1.0 - u[static_cast<std::size_t>(i)], p + 1.0));
        ol[i] = cubic_sample(xl, n, src_pos);
        or_ch[i] = cubic_sample(xr, n, src_pos);
    }

    const int64_t fade_n = std::max<int64_t>(8, static_cast<int64_t>(std::llround(static_cast<double>(n) * std::clamp(end_fade_ratio, 0.02, 0.5))));
    const auto fu = linspace(0.0, 1.0, fade_n, true);
    for (int64_t i = 0; i < fade_n; ++i) {
        const auto g = static_cast<float>(std::cos(0.5 * kPi * fu[static_cast<std::size_t>(i)]));
        ol[n - fade_n + i] *= g;
        or_ch[n - fade_n + i] *= g;
    }
    return out;
}

Audio effect_flanger(const Audio &audio,
                     double bpm,
                     double period_beats,
                     double min_ms,
                     double max_ms,
                     double feedback,
                     double mix,
                     bool isolate_low,
                     double low_hz) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 16) return x;

    auto run = [&](const Audio &sig) -> Audio {
        const double sr = sig.taxa;
        const double lfo_hz = (std::max(20.0, bpm) / 60.0) / std::max(0.25, period_beats);
        const double min_s = min_ms * 1e-3 * sr;
        const double max_s = max_ms * 1e-3 * sr;
        const double mid_s = 0.5 * (min_s + max_s);
        const double amp_s = 0.5 * (max_s - min_s);
        const auto max_d = static_cast<std::size_t>(std::ceil(max_s)) + 4;
        const double fb = std::clamp(feedback, -0.85, 0.85);
        const double mx = std::clamp(mix, 0.0, 1.0);

        Audio out(2, n, sr);
        for (int32_t c = 0; c < 2; ++c) {
            const double phase_off = (c == 1) ? (0.5 * kPi) : 0.0;
            std::vector<double> buf(max_d, 0.0);
            std::size_t w = 0;
            const float *inp_ch = sig.canal(c);
            float *dst = out.canal(c);
            for (int64_t i = 0; i < n; ++i) {
                const double t = static_cast<double>(i) / sr;
                const double d = mid_s + amp_s * std::sin(2.0 * kPi * lfo_hz * t + phase_off);
                double r = static_cast<double>(w) - d;
                while (r < 0.0) r += static_cast<double>(max_d);
                const auto i0 = static_cast<std::size_t>(std::floor(r)) % max_d;
                const auto i1 = (i0 + 1) % max_d;
                const double frac = r - std::floor(r);
                const double delayed = (1.0 - frac) * buf[i0] + frac * buf[i1];
                const double inp = static_cast<double>(inp_ch[i]);
                buf[w] = inp + fb * delayed;
                dst[i] = static_cast<float>((1.0 - mx) * inp + mx * delayed);
                w = (w + 1) % max_d;
            }
        }
        return out;
    };

    return isolate_low ? apply_mid_high_fx(x, run, low_hz) : run(x);
}

Audio effect_eq_kill(const Audio &audio,
                     const std::string &band,
                     double gain,
                     double low_hz,
                     double high_hz) {
    const Audio x = ensure_stereo(audio);
    const auto g = static_cast<float>(gain);
    return apply_3band_eq(
        x,
        {band == "low" ? g : 1.0f},
        {band == "mid" ? g : 1.0f},
        {band == "high" ? g : 1.0f},
        low_hz,
        high_hz);
}

Audio effect_backspin(const Audio &audio,
                      double speed_end,
                      double curve_power,
                      double end_fade_ratio) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return x;

    const double p = std::max(0.6, curve_power);
    const double v0 = 0.55;
    const double v1 = std::max(1.5, speed_end);
    const double f_max = std::max(1e-6, v0 + (v1 - v0) / (p + 1.0));
    const auto u = linspace(0.0, 1.0, n, true);

    Audio out(2, n, x.taxa);
    const float *xl = x.canal(0);
    const float *xr = x.canal(1);
    float *ol = out.canal(0);
    float *or_ch = out.canal(1);
    const double max_pos = static_cast<double>(n - 1);
    for (int64_t i = 0; i < n; ++i) {
        const double ui = u[static_cast<std::size_t>(i)];
        const double fu = v0 * ui + ((v1 - v0) / (p + 1.0)) * std::pow(ui, p + 1.0);
        const double src_pos = max_pos * (1.0 - fu / f_max);
        ol[i] = cubic_sample(xl, n, src_pos);
        or_ch[i] = cubic_sample(xr, n, src_pos);
    }

    out = effect_filter_sweep(out, "hp", 90.0, 1900.0, 1.15);

    const int64_t fade_n = std::max<int64_t>(8, static_cast<int64_t>(std::llround(static_cast<double>(n) * std::clamp(end_fade_ratio, 0.04, 0.5))));
    const auto fu = linspace(0.0, 1.0, fade_n, true);
    for (int64_t i = 0; i < fade_n; ++i) {
        const auto g = static_cast<float>(std::cos(0.5 * kPi * fu[static_cast<std::size_t>(i)]));
        out.canal(0)[n - fade_n + i] *= g;
        out.canal(1)[n - fade_n + i] *= g;
    }
    return out;
}

Audio effect_trans_gate(const Audio &audio,
                        double bpm,
                        double subdivision,
                        double duty,
                        double depth,
                        double attack_ms,
                        double release_ms,
                        const std::vector<int32_t> &pattern,
                        bool isolate_low,
                        double low_hz) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return x;

    const double sr = x.taxa;
    const double sub = std::max(0.0625, subdivision);
    const double dty = std::clamp(duty, 0.1, 0.95);
    const double dep = std::clamp(depth, 0.0, 1.0);
    const double beat_sec = 60.0 / std::max(20.0, bpm);
    const double atk = 1.0 - std::exp(-1.0 / std::max(1.0, std::max(0.5, attack_ms) * 1e-3 * sr));
    const double rel = 1.0 - std::exp(-1.0 / std::max(1.0, std::max(0.5, release_ms) * 1e-3 * sr));

    std::vector<float> gain(static_cast<std::size_t>(n));
    double env = 1.0;
    for (int64_t i = 0; i < n; ++i) {
        const double beats_t = static_cast<double>(i) / (sr * beat_sec);
        const double step_f = beats_t / sub;
        const auto step_idx = static_cast<int64_t>(std::floor(step_f));
        const double phase = step_f - static_cast<double>(step_idx);
        double target = (phase < dty) ? 1.0 : 0.0;
        if (!pattern.empty()) {
            const auto pat_idx = static_cast<std::size_t>(step_idx % static_cast<int64_t>(pattern.size()));
            if (pattern[pat_idx] <= 0) target = 0.0;
        }
        if (i == 0) env = target;
        else env += (target > env ? atk : rel) * (target - env);
        gain[static_cast<std::size_t>(i)] = static_cast<float>((1.0 - dep) + dep * env);
    }

    auto apply_gain = [&](const Audio &sig) -> Audio {
        Audio out(2, sig.amostras, sig.taxa);
        for (int32_t c = 0; c < 2; ++c) {
            const float *src = sig.canal(c);
            float *dst = out.canal(c);
            for (int64_t i = 0; i < sig.amostras; ++i) {
                dst[i] = src[i] * gain[static_cast<std::size_t>(i)];
            }
        }
        return out;
    };

    return isolate_low ? apply_mid_high_fx(x, apply_gain, low_hz) : apply_gain(x);
}

Audio effect_phaser(const Audio &audio,
                    double bpm,
                    double period_beats,
                    double min_hz,
                    double max_hz,
                    int32_t stages,
                    double feedback,
                    double mix,
                    bool isolate_low,
                    double low_hz) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return x;

    auto run = [&](const Audio &sig) -> Audio {
        const double sr = sig.taxa;
        const double lfo_hz = (std::max(20.0, bpm) / 60.0) / std::max(0.5, period_beats);
        const double lo = std::max(40.0, min_hz);
        const double hi = std::min(sr * 0.42, std::max(lo + 40.0, max_hz));
        const double log_lo = std::log(lo);
        const double log_hi = std::log(hi);
        const int32_t n_st = std::clamp<int32_t>(stages, 2, 12);
        const double fb = std::clamp(feedback, -0.82, 0.82);
        const double mx = std::clamp(mix, 0.0, 1.0);

        Audio out(2, n, sr);
        std::vector<double> states(static_cast<std::size_t>(n_st), 0.0);
        for (int32_t c = 0; c < 2; ++c) {
            std::fill(states.begin(), states.end(), 0.0);
            const double phase_off = (c == 1) ? (0.5 * kPi) : 0.0;
            double fb_val = 0.0;
            const float *src = sig.canal(c);
            float *dst = out.canal(c);
            for (int64_t i = 0; i < n; ++i) {
                const double t = static_cast<double>(i) / sr;
                const double lfo = 0.5 * (1.0 + std::sin(2.0 * kPi * lfo_hz * t + phase_off));
                const double fc = std::exp(log_lo + (log_hi - log_lo) * lfo);
                const double tn = std::tan(kPi * fc / sr);
                const double a = (tn - 1.0) / (tn + 1.0);
                const double inp = static_cast<double>(src[i]);
                double s = inp + fb * fb_val;
                for (int32_t st = 0; st < n_st; ++st) {
                    const double y = a * s + states[static_cast<std::size_t>(st)];
                    states[static_cast<std::size_t>(st)] = s - a * y;
                    s = y;
                }
                fb_val = s;
                dst[i] = static_cast<float>((1.0 - mx) * inp + mx * s);
            }
        }
        return out;
    };

    return isolate_low ? apply_mid_high_fx(x, run, low_hz) : run(x);
}

Audio effect_noise_riser(const Audio &audio,
                         const std::string &mode,
                         double start_hz,
                         double end_hz,
                         double q,
                         double level,
                         double mix_dry,
                         uint64_t seed) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return x;
    const double sr = x.taxa;

    Pcg64 rng(seed);
    Audio white(2, n, sr);
    for (int32_t c = 0; c < 2; ++c) {
        float *dst = white.canal(c);
        for (int64_t i = 0; i < n; ++i) {
            dst[i] = static_cast<float>(rng.standard_normal());
        }
    }
    const auto sos_pink = dsp::butter(1, {std::min(3200.0, 0.45 * sr)}, "lowpass", sr);
    const Audio pink = sosfilt_audio(white, sos_pink);

    const auto u = linspace(0.0, 1.0, n, true);
    const double s_hz = std::max(40.0, start_hz);
    const double e_hz = std::max(40.0, end_hz);
    std::vector<double> cutoff(static_cast<std::size_t>(n));
    std::vector<float> env(static_cast<std::size_t>(n));
    for (int64_t i = 0; i < n; ++i) {
        const double ui = u[static_cast<std::size_t>(i)];
        if (mode == "down") {
            cutoff[static_cast<std::size_t>(i)] = e_hz * std::pow(s_hz / e_hz, ui);
            env[static_cast<std::size_t>(i)] = static_cast<float>(std::pow(1.0 - ui, 1.7) * (1.0 - std::exp(-ui * 60.0)));
        } else {
            cutoff[static_cast<std::size_t>(i)] = s_hz * std::pow(e_hz / s_hz, ui);
            env[static_cast<std::size_t>(i)] = static_cast<float>(std::pow(ui, 1.85));
        }
    }
    if (mode != "down") {
        const int64_t tail = std::min<int64_t>(static_cast<int64_t>(0.006 * sr), n / 8);
        if (tail > 1) {
            for (int64_t i = 0; i < tail; ++i) {
                const float g = 1.0f - static_cast<float>(i) / static_cast<float>(tail - 1);
                env[static_cast<std::size_t>(n - tail + i)] *= g;
            }
        }
    }

    const Audio swept = svf_filter(pink, cutoff, {std::clamp(q, 0.6, 6.0)}, SVFMode::bp);
    double sum_sw = 0.0, sum_x = 0.0;
    for (int32_t c = 0; c < 2; ++c) {
        const float *sw = swept.canal(c);
        const float *xc = x.canal(c);
        for (int64_t i = 0; i < n; ++i) {
            sum_sw += static_cast<double>(sw[i]) * static_cast<double>(sw[i]);
            sum_x += static_cast<double>(xc[i]) * static_cast<double>(xc[i]);
        }
    }
    const double rms_n = std::sqrt(sum_sw / static_cast<double>(2 * n)) + 1e-6;
    const double ref_rms = std::max(0.08, std::sqrt(sum_x / static_cast<double>(2 * n)));
    const double scale = (ref_rms * std::clamp(level, 0.02, 1.5)) / rms_n;

    Audio out(2, n, sr);
    const auto md = static_cast<float>(mix_dry);
    for (int32_t c = 0; c < 2; ++c) {
        const float *xc = x.canal(c);
        const float *sw = swept.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < n; ++i) {
            dst[i] = xc[i] * md + static_cast<float>(static_cast<double>(sw[i]) * scale) * env[static_cast<std::size_t>(i)];
        }
    }
    return out;
}

Audio effect_spiral_echo(const Audio &audio,
                         double bpm,
                         double subdivision,
                         double feedback,
                         double wet_mix,
                         double pitch_ratio,
                         double dry_fade_start,
                         double tail_beats,
                         bool wet_only) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return wet_only ? Audio(2, n, x.taxa) : x;

    const double sr = x.taxa;
    const double beat_sec = 60.0 / std::max(20.0, bpm);
    const auto delay_samples = std::max<int64_t>(64, static_cast<int64_t>(std::llround(std::max(0.0625, subdivision) * beat_sec * sr)));
    const auto tail_samples = std::max<int64_t>(0, static_cast<int64_t>(std::llround(std::max(0.0, tail_beats) * beat_sec * sr)));
    const int64_t total = n + tail_samples;

    const auto u = linspace(0.0, 1.0, n, true);
    const double fs = std::clamp(dry_fade_start, 0.0, 0.98);
    Audio dry(2, n, sr);
    Audio out(2, total, sr);
    for (int64_t i = 0; i < n; ++i) {
        const double ui = u[static_cast<std::size_t>(i)];
        float g = 1.0f;
        if (ui >= fs) {
            const double tf = (ui - fs) / std::max(1e-6, 1.0 - fs);
            g = static_cast<float>(std::cos(0.5 * kPi * tf));
        }
        dry.canal(0)[i] = x.canal(0)[i] * g;
        dry.canal(1)[i] = x.canal(1)[i] * g;
        out.canal(0)[i] = dry.canal(0)[i];
        out.canal(1)[i] = dry.canal(1)[i];
    }

    const auto sos_hpf = lr4_hpf_sos(240.0, sr);
    const double lo_hz = std::min(300.0, 0.40 * 0.5 * sr);
    const double hi_hz = std::min(5600.0, 0.46 * 0.5 * sr);
    const auto sos_bp = dsp::butter(2, {lo_hz, hi_hz}, "bandpass", sr);

    const double fb = std::clamp(feedback, 0.1, 0.88);
    const double pr = std::clamp(pitch_ratio, 0.80, 1.25);
    const double semitones = 12.0 * std::log2(pr);

    Audio tap = sosfilt_audio(sosfilt_audio(dry, sos_hpf), sos_bp);
    Audio wet(2, total, sr);
    double gain = fb;
    for (int k = 1; k <= 10; ++k) {
        const int64_t offset = static_cast<int64_t>(k) * delay_samples;
        if (offset >= total || gain < 0.02) break;
        const int64_t take = std::min(tap.amostras, total - offset);
        Audio swapped(2, take, sr);
        std::memcpy(swapped.canal(0), tap.canal(1), static_cast<std::size_t>(take) * sizeof(float));
        std::memcpy(swapped.canal(1), tap.canal(0), static_cast<std::size_t>(take) * sizeof(float));
        Audio shifted = (std::abs(semitones) > 1e-3) ? fit_length(afinarComFormantes(swapped, sr, semitones), take) : swapped;
        tap = sosfilt_audio(shifted, sos_bp);
        const auto gf = static_cast<float>(gain);
        for (int32_t c = 0; c < 2; ++c) {
            const float *tc = tap.canal(c);
            float *wc = wet.canal(c) + offset;
            for (int64_t i = 0; i < take; ++i) wc[i] += tc[i] * gf;
        }
        gain *= fb;
    }

    wet = sosfilt_audio(wet, sos_hpf);
    const auto wm = static_cast<float>(std::clamp(wet_mix, 0.0, 1.2));
    if (wet_only) {
        for (int32_t c = 0; c < 2; ++c) {
            float *wc = wet.canal(c);
            for (int64_t i = 0; i < total; ++i) wc[i] *= wm;
        }
        return wet;
    }
    for (int32_t c = 0; c < 2; ++c) {
        const float *wc = wet.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < total; ++i) dst[i] += wc[i] * wm;
    }
    return out;
}

Audio effect_bitcrush(const Audio &audio,
                      double bits,
                      int32_t downsample,
                      double mix,
                      bool ramp,
                      bool isolate_low,
                      double low_hz) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 16) return x;

    const int32_t ds = std::clamp<int32_t>(downsample, 1, 32);
    const double levels = std::pow(2.0, std::clamp(bits, 2.0, 14.0));
    const double mx = std::clamp(mix, 0.0, 1.0);
    std::vector<float> w(static_cast<std::size_t>(n), static_cast<float>(mx));
    if (ramp) {
        const auto u = linspace(0.0, 1.0, n, true);
        for (int64_t i = 0; i < n; ++i) {
            w[static_cast<std::size_t>(i)] = static_cast<float>(0.15 * mx + 0.85 * mx * std::pow(u[static_cast<std::size_t>(i)], 1.3));
        }
    }

    auto crush_buf = [&](const Audio &sig) -> Audio {
        Audio held(2, sig.amostras, sig.taxa);
        for (int32_t c = 0; c < 2; ++c) {
            const float *src = sig.canal(c);
            float *dst = held.canal(c);
            float last_q = 0.0f;
            for (int64_t i = 0; i < sig.amostras; ++i) {
                if (i % ds == 0) {
                    last_q = static_cast<float>(std::round(static_cast<double>(src[i]) * levels) / levels);
                }
                dst[i] = last_q;
            }
        }
        return held;
    };

    if (isolate_low) {
        const double fc_lo = std::max(200.0, low_hz);
        const auto sos_hpf = lr4_hpf_sos(fc_lo, x.taxa);
        return apply_mid_high_fx(x, [&](const Audio &mh) -> Audio {
            const Audio h_mh = crush_buf(mh);
            Audio diff(2, mh.amostras, mh.taxa);
            for (int32_t c = 0; c < 2; ++c) {
                const float *m = mh.canal(c);
                const float *h = h_mh.canal(c);
                float *d = diff.canal(c);
                for (int64_t i = 0; i < mh.amostras; ++i) {
                    d[i] = (h[i] - m[i]) * w[static_cast<std::size_t>(i)];
                }
            }
            const Audio diff_wet = sosfilt_audio(diff, sos_hpf);
            Audio res(2, mh.amostras, mh.taxa);
            for (int32_t c = 0; c < 2; ++c) {
                const float *m = mh.canal(c);
                const float *dw = diff_wet.canal(c);
                float *dst = res.canal(c);
                for (int64_t i = 0; i < mh.amostras; ++i) dst[i] = m[i] + dw[i];
            }
            return res;
        }, fc_lo);
    }

    const Audio held = crush_buf(x);
    Audio out(2, n, x.taxa);
    for (int32_t c = 0; c < 2; ++c) {
        const float *xc = x.canal(c);
        const float *hc = held.canal(c);
        float *dst = out.canal(c);
        for (int64_t i = 0; i < n; ++i) {
            const float wi = w[static_cast<std::size_t>(i)];
            dst[i] = xc[i] * (1.0f - wi) + hc[i] * wi;
        }
    }
    return out;
}

Audio effect_slip_roll(const Audio &audio,
                       double bpm,
                       double loop_beats,
                       std::optional<double> hpf_start_hz,
                       std::optional<double> hpf_end_hz,
                       double stutter_fade_ms,
                       std::optional<double> roll_beats) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return x;
    const double sr = x.taxa;
    const double beat_samples = (60.0 / std::max(20.0, bpm)) * sr;
    const int64_t chunk_len = std::clamp<int64_t>(static_cast<int64_t>(std::llround(std::max(0.0625, loop_beats) * beat_samples)), 32, n);
    const int64_t roll_n = roll_beats.has_value()
                               ? std::clamp<int64_t>(static_cast<int64_t>(std::llround(std::max(0.0625, *roll_beats) * beat_samples)), chunk_len, n)
                               : n;
    const int64_t fade = std::min<int64_t>(static_cast<int64_t>(std::llround(std::max(1.0, stutter_fade_ms) * 1e-3 * sr)), chunk_len / 4);

    Audio rolled = tile_power_complementary(take_samples(x, 0, chunk_len), roll_n, fade);
    if (hpf_start_hz.has_value() && hpf_end_hz.has_value()) {
        rolled = effect_filter_sweep(rolled, "hp", *hpf_start_hz, *hpf_end_hz, 1.4);
    }
    if (roll_n >= n) return fit_length(rolled, n);

    Audio out = x;
    for (int32_t c = 0; c < 2; ++c) {
        std::memcpy(out.canal(c), rolled.canal(c), static_cast<std::size_t>(roll_n) * sizeof(float));
    }
    const int64_t xf = musical_fade_samples(sr, bpm, 0.125, std::min(roll_n / 4, (n - roll_n) / 2));
    if (xf > 1) {
        const auto w = raised_cosine_ramp(xf);
        for (int32_t c = 0; c < 2; ++c) {
            const float *rc = rolled.canal(c);
            const float *xc = x.canal(c);
            float *dst = out.canal(c);
            for (int64_t i = 0; i < xf; ++i) {
                const float wi = w[static_cast<std::size_t>(i)];
                dst[roll_n - xf + i] = rc[roll_n - xf + i] * (1.0f - wi) + xc[roll_n - xf + i] * wi;
            }
        }
    }
    return out;
}

Audio effect_sub_drop(const Audio &audio,
                      double bpm,
                      double start_hz,
                      double end_hz,
                      double level,
                      double decay_beats,
                      bool wet_only) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    if (n < 32) return wet_only ? Audio(2, n, x.taxa) : x;

    const double sr = x.taxa;
    const double beat_sec = 60.0 / std::max(20.0, bpm);
    const int64_t drop_len = std::min(n, std::max<int64_t>(64, static_cast<int64_t>(std::llround(std::max(0.5, decay_beats) * beat_sec * sr))));

    const double s_hz = std::max(40.0, start_hz);
    const double e_hz = std::max(24.0, std::min(s_hz, end_hz));
    const double tau_f = std::max(0.06, 0.32 * beat_sec);
    const double dur = std::max(0.1, static_cast<double>(drop_len) / sr);
    const int64_t fo_n = std::min<int64_t>(static_cast<int64_t>(0.04 * sr), drop_len / 4);

    double sum_sq = 0.0;
    for (int32_t c = 0; c < 2; ++c) {
        const float *xc = x.canal(c);
        for (int64_t i = 0; i < n; ++i) sum_sq += static_cast<double>(xc[i]) * static_cast<double>(xc[i]);
    }
    const double ref_rms = std::max(0.10, std::sqrt(sum_sq / static_cast<double>(2 * n)));
    const double amp = ref_rms * std::clamp(level, 0.05, 1.2);

    std::vector<float> sub(static_cast<std::size_t>(drop_len));
    double phase = 0.0;
    for (int64_t i = 0; i < drop_len; ++i) {
        const double t = static_cast<double>(i) / sr;
        const double f_inst = e_hz + (s_hz - e_hz) * std::exp(-t / tau_f);
        phase += (2.0 * kPi * f_inst) / sr;
        const double atk = 1.0 - std::exp(-t / 0.005);
        const double dec = std::exp(-t / (0.42 * dur));
        double fo = 1.0;
        if (fo_n > 1 && i >= drop_len - fo_n) {
            const double u = static_cast<double>(i - (drop_len - fo_n)) / static_cast<double>(fo_n - 1);
            fo = std::cos(0.5 * kPi * u);
        }
        sub[static_cast<std::size_t>(i)] = static_cast<float>(std::tanh(1.35 * std::sin(phase)) * atk * dec * fo * amp);
    }

    if (wet_only) {
        Audio wet_out(2, n, sr);
        std::memcpy(wet_out.canal(0), sub.data(), static_cast<std::size_t>(drop_len) * sizeof(float));
        std::memcpy(wet_out.canal(1), sub.data(), static_cast<std::size_t>(drop_len) * sizeof(float));
        return wet_out;
    }

    Audio out = x;
    const int64_t duck_n = std::min<int64_t>(static_cast<int64_t>(0.08 * sr), drop_len);
    if (duck_n > 4) {
        const double inv = 1.0 / static_cast<double>(duck_n - 1);
        for (int64_t i = 0; i < duck_n; ++i) {
            const auto d = static_cast<float>(0.78 + 0.22 * static_cast<double>(i) * inv);
            out.canal(0)[i] *= d;
            out.canal(1)[i] *= d;
        }
    }
    for (int64_t i = 0; i < drop_len; ++i) {
        out.canal(0)[i] += sub[static_cast<std::size_t>(i)];
        out.canal(1)[i] += sub[static_cast<std::size_t>(i)];
    }
    return out;
}

Audio render_loop_clip(const Audio &slice_audio,
                       double bpm,
                       const LoopSpec &spec,
                       std::optional<int64_t> target_samples) {
    const Audio src = ensure_stereo(slice_audio);
    const int64_t m = src.amostras;
    if (m < 32) return src;
    const double sr = src.taxa;
    const int64_t raw_total = target_samples.has_value() ? *target_samples : (m * std::max<int64_t>(2, spec.repeats));
    const int64_t total = std::max(m, raw_total);
    const int64_t fade = std::min<int64_t>(static_cast<int64_t>(std::llround(0.008 * sr)), std::max<int64_t>(4, m / 12));
    const auto &p = spec.params;

    if (spec.mode == "roll_halving") {
        const double beat_samples = (60.0 / std::max(20.0, bpm)) * sr;
        const double total_beats = static_cast<double>(total) / std::max(1.0, beat_samples);
        const double slice_beats = static_cast<double>(m) / std::max(1.0, beat_samples);
        const double allowed[6] = {0.125, 0.25, 0.5, 1.0, 2.0, 4.0};
        auto clamp_p2 = [&](double target_b) -> double {
            double first_usable = allowed[0];
            double last_eligible = -1.0;
            for (double b : allowed) {
                if (b <= slice_beats * 1.02) {
                    if (b <= target_b * 1.02) last_eligible = b;
                }
            }
            return last_eligible > 0.0 ? last_eligible : first_usable;
        };
        const double p2_span = std::pow(2.0, std::floor(std::log2(std::max(0.5, total_beats))));
        const double lead_beats = std::max(0.0, total_beats - p2_span);
        const double base_g = clamp_p2(std::min(slice_beats, p2_span * 0.5));
        std::vector<std::pair<double, double>> stages;
        if (lead_beats >= 0.125) {
            double rem = lead_beats;
            for (double b : {16.0, 8.0, 4.0, 2.0, 1.0, 0.5, 0.25, 0.125}) {
                if (rem >= b - 1e-4) {
                    stages.emplace_back(b, std::min(base_g, clamp_p2(b)));
                    rem -= b;
                }
            }
            if (rem >= 1e-3) stages.emplace_back(rem, std::min(base_g, clamp_p2(rem)));
        }
        const double fracs[4] = {0.5, 0.25, 0.125, 0.125};
        for (int idx = 0; idx < 4; ++idx) {
            stages.emplace_back(p2_span * fracs[idx], clamp_p2(base_g / static_cast<double>(1 << idx)));
        }
        std::vector<double> cum(stages.size() + 1, 0.0);
        for (std::size_t i = 0; i < stages.size(); ++i) cum[i + 1] = cum[i] + stages[i].first;
        const double scale = (cum.back() > 0.0) ? (total_beats / cum.back()) : 1.0;
        std::vector<int64_t> edges(cum.size());
        for (std::size_t i = 0; i < cum.size(); ++i) edges[i] = static_cast<int64_t>(std::llround(cum[i] * scale * beat_samples));
        edges.front() = 0;
        edges.back() = total;

        Audio out_roll(2, total, sr);
        for (std::size_t idx = 0; idx < stages.size(); ++idx) {
            const int64_t s0 = edges[idx];
            const int64_t s1 = edges[idx + 1];
            const int64_t cur_len = s1 - s0;
            if (cur_len <= 0) continue;
            const int64_t g_len = std::min(m, std::max<int64_t>(32, static_cast<int64_t>(std::llround(stages[idx].second * beat_samples))));
            Audio chunk = tile_power_complementary(take_samples(src, 0, g_len), cur_len, fade);
            if (idx > 0 && s0 > 0) {
                const int64_t f_join = std::min({static_cast<int64_t>(std::llround(0.004 * sr)), cur_len / 4, s0 / 4});
                if (f_join > 1) {
                    crossfade_power_complementary_inplace(
                        out_roll.canal(0) + s0 - f_join, out_roll.canal(1) + s0 - f_join,
                        chunk.canal(0), chunk.canal(1), f_join);
                }
            }
            for (int32_t c = 0; c < 2; ++c) {
                std::memcpy(out_roll.canal(c) + s0, chunk.canal(c), static_cast<std::size_t>(cur_len) * sizeof(float));
            }
        }
        return effect_filter_sweep(out_roll, "hp", json_num(p, "hpf_start_hz", 120.0), json_num(p, "hpf_end_hz", 2200.0), 1.45);
    }

    const Audio out = tile_power_complementary(src, total, fade);
    if (spec.mode == "ramp_hpf") {
        return effect_filter_sweep(out, "hp", json_num(p, "start_hz", 60.0), json_num(p, "end_hz", 2600.0), json_num(p, "q", 1.4));
    }
    if (spec.mode == "ramp_lpf") {
        return effect_filter_sweep(out, "lp", json_num(p, "start_hz", 12000.0), json_num(p, "end_hz", 420.0), json_num(p, "q", 1.4));
    }
    if (spec.mode == "echo_fade") {
        return fit_length(
            effect_echo_out(out, bpm, json_num(p, "subdivision", 0.75), json_num(p, "feedback", 0.55),
                            json_num(p, "wet_mix", 0.70), json_num(p, "dry_fade_start", 0.45), 320.0, 5200.0, 0.0, false),
            total);
    }
    return out;
}

Audio apply_effect_clip(const Audio &audio, double bpm, const EffectSpec &spec, bool wet_only) {
    const auto &p = spec.params;
    const bool is_wet_only = json_bool(p, "wet_only", wet_only);
    const std::string &k = spec.kind;

    if (k == "filter_sweep") {
        return effect_filter_sweep(audio, json_str(p, "mode", "hp"),
                                   json_num(p, "start_hz", 80.0), json_num(p, "end_hz", 4200.0),
                                   json_num(p, "q", 1.4),
                                   json_opt_num(p, "knob_start", std::nullopt),
                                   json_opt_num(p, "knob_end", std::nullopt));
    }
    if (k == "echo_out") {
        return effect_echo_out(audio, bpm, json_num(p, "subdivision", 0.75),
                               json_num(p, "feedback", 0.55), json_num(p, "wet_mix", 0.75),
                               json_num(p, "dry_fade_start", 0.35),
                               json_num(p, "tone_low_hz", 320.0), json_num(p, "tone_high_hz", 5200.0),
                               json_num(p, "tail_beats", 0.0), is_wet_only);
    }
    if (k == "reverb_wash") {
        double tail_sec = json_num(p, "tail_seconds", 0.0);
        if (tail_sec <= 0.0 && p.contains("tail_beats") && p["tail_beats"].is_number()) {
            tail_sec = std::max(0.0, p["tail_beats"].get<double>() * (60.0 / std::max(20.0, bpm)));
        }
        return effect_reverb_wash(audio, json_num(p, "room_size", 0.85), json_num(p, "damping", 0.4),
                                  json_num(p, "wet_start", 0.05), json_num(p, "wet_end", 0.80),
                                  json_num(p, "dry_end", 0.25), json_num(p, "pre_hpf_hz", 220.0),
                                  tail_sec, is_wet_only);
    }
    if (k == "beat_repeat") {
        std::vector<double> divs = {0.5, 0.25, 0.125};
        if (p.contains("divisions") && p["divisions"].is_array() && !p["divisions"].empty()) {
            divs.clear();
            for (const auto &v : p["divisions"]) {
                if (v.is_number()) divs.push_back(v.get<double>());
            }
            if (divs.empty()) divs = {0.5, 0.25, 0.125};
        }
        return effect_beat_repeat(audio, bpm, divs,
                                  json_opt_num(p, "hpf_start_hz", 140.0),
                                  json_opt_num(p, "hpf_end_hz", 2600.0));
    }
    if (k == "vinyl_brake") {
        return effect_vinyl_brake(audio, json_num(p, "curve_power", 2.0), json_num(p, "end_fade_ratio", 0.12));
    }
    if (k == "flanger") {
        return effect_flanger(audio, bpm, json_num(p, "period_beats", 4.0),
                              json_num(p, "min_ms", 0.6), json_num(p, "max_ms", 5.5),
                              json_num(p, "feedback", 0.45), json_num(p, "mix", 0.5),
                              json_bool(p, "isolate_low", true), json_num(p, "low_hz", 220.0));
    }
    if (k == "eq_kill") {
        return effect_eq_kill(audio, json_str(p, "band", "low"), json_num(p, "gain", 0.0),
                              json_num(p, "low_hz", 250.0), json_num(p, "high_hz", 2500.0));
    }
    if (k == "backspin") {
        return effect_backspin(audio, json_num(p, "speed_end", 5.5),
                               json_num(p, "curve_power", 2.2), json_num(p, "end_fade_ratio", 0.18));
    }
    if (k == "trans_gate") {
        std::vector<int32_t> pat;
        if (p.contains("pattern") && p["pattern"].is_array()) {
            for (const auto &v : p["pattern"]) {
                if (v.is_number()) pat.push_back(v.get<int32_t>());
            }
        }
        return effect_trans_gate(audio, bpm, json_num(p, "subdivision", 0.25),
                                 json_num(p, "duty", 0.45), json_num(p, "depth", 0.90),
                                 json_num(p, "attack_ms", 4.0), json_num(p, "release_ms", 12.0),
                                 pat, json_bool(p, "isolate_low", true), json_num(p, "low_hz", 220.0));
    }
    if (k == "phaser") {
        return effect_phaser(audio, bpm, json_num(p, "period_beats", 8.0),
                             json_num(p, "min_hz", 260.0), json_num(p, "max_hz", 3400.0),
                             static_cast<int32_t>(json_num(p, "stages", 6.0)),
                             json_num(p, "feedback", 0.45), json_num(p, "mix", 0.55),
                             json_bool(p, "isolate_low", true), json_num(p, "low_hz", 220.0));
    }
    if (k == "noise_riser") {
        return effect_noise_riser(audio, json_str(p, "mode", "up"),
                                  json_num(p, "start_hz", 280.0), json_num(p, "end_hz", 8200.0),
                                  json_num(p, "q", 2.6), json_num(p, "level", 0.28),
                                  json_num(p, "mix_dry", 1.0),
                                  static_cast<uint64_t>(std::max(0.0, json_num(p, "seed", 42.0))));
    }
    if (k == "spiral_echo") {
        return effect_spiral_echo(audio, bpm, json_num(p, "subdivision", 0.5),
                                  json_num(p, "feedback", 0.62), json_num(p, "wet_mix", 0.72),
                                  json_num(p, "pitch_ratio", 1.06), json_num(p, "dry_fade_start", 0.50),
                                  json_num(p, "tail_beats", 2.0), is_wet_only);
    }
    if (k == "bitcrush") {
        return effect_bitcrush(audio, json_num(p, "bits", 6.0),
                               static_cast<int32_t>(json_num(p, "downsample", 6.0)),
                               json_num(p, "mix", 0.75), json_bool(p, "ramp", true),
                               json_bool(p, "isolate_low", true), json_num(p, "low_hz", 220.0));
    }
    if (k == "slip_roll") {
        return effect_slip_roll(audio, bpm, json_num(p, "loop_beats", 0.5),
                                json_opt_num(p, "hpf_start_hz", 120.0),
                                json_opt_num(p, "hpf_end_hz", 1800.0),
                                json_num(p, "stutter_fade_ms", 4.0),
                                json_opt_num(p, "roll_beats", std::nullopt));
    }
    if (k == "sub_drop") {
        return effect_sub_drop(audio, bpm, json_num(p, "start_hz", 92.0),
                               json_num(p, "end_hz", 34.0), json_num(p, "level", 0.42),
                               json_num(p, "decay_beats", 2.5), is_wet_only);
    }
    throw ErroDeEntrada("efeito DJ não suportado: '" + k + "'");
}

Audio apply_track_effects(const Audio &audio,
                          const BeatGrid &grid,
                          const std::vector<EffectSpec> &effects,
                          double offset_seconds) {
    Audio out = ensure_stereo(audio);
    const int64_t n = out.amostras;
    const double sr = out.taxa;
    const double bpm = grid.bpm();
    const int64_t crisp_in = std::max<int64_t>(16, static_cast<int64_t>(std::llround(0.005 * sr)));

    for (const auto &spec : effects) {
        const double t0 = grid.time(spec.at_beat) - offset_seconds;
        const double t1 = grid.time(spec.at_beat + spec.duration_beats) - offset_seconds;
        const auto i0 = std::max<int64_t>(0, static_cast<int64_t>(std::llround(t0 * sr)));
        const auto i1 = std::min<int64_t>(n, static_cast<int64_t>(std::llround(t1 * sr)));
        if (i1 - i0 < 64) continue;

        const Audio seg = take_samples(out, i0, i1 - i0);
        const Audio processed = apply_effect_clip(seg, bpm, spec);
        const int64_t proc_len = processed.amostras;
        const int64_t main_len = i1 - i0;
        Audio main_part = take_samples(processed, 0, main_len);

        int64_t f_in = musical_fade_samples(sr, bpm, 0.125, main_len / 4);
        int64_t f_out = musical_fade_samples(sr, bpm, 0.25, main_len / 4);
        if (spec.kind == "sub_drop") {
            f_in = std::min(crisp_in, main_len / 8);
            f_out = musical_fade_samples(sr, bpm, 0.125, main_len / 4);
        } else if (spec.kind == "noise_riser") {
            f_out = musical_fade_samples(sr, bpm, 0.125, main_len / 4);
        }

        if (f_in > 1) {
            const auto w_in = raised_cosine_ramp(f_in);
            for (int32_t c = 0; c < 2; ++c) {
                const float *sc = seg.canal(c);
                float *mc = main_part.canal(c);
                for (int64_t i = 0; i < f_in; ++i) {
                    const float w = w_in[static_cast<std::size_t>(i)];
                    mc[i] = sc[i] * (1.0f - w) + mc[i] * w;
                }
            }
        }
        if (proc_len == main_len && f_out > 1) {
            const auto w_out = raised_cosine_ramp(f_out);
            for (int32_t c = 0; c < 2; ++c) {
                const float *sc = seg.canal(c);
                float *mc = main_part.canal(c);
                for (int64_t i = 0; i < f_out; ++i) {
                    const float w = w_out[static_cast<std::size_t>(i)];
                    const int64_t p = main_len - f_out + i;
                    mc[p] = mc[p] * (1.0f - w) + sc[p] * w;
                }
            }
        }

        for (int32_t c = 0; c < 2; ++c) {
            std::memcpy(out.canal(c) + i0, main_part.canal(c), static_cast<std::size_t>(main_len) * sizeof(float));
        }
        if (proc_len > main_len && i1 < n) {
            const int64_t take = std::min(proc_len - main_len, n - i1);
            for (int32_t c = 0; c < 2; ++c) {
                const float *tail = processed.canal(c) + main_len;
                float *dst = out.canal(c) + i1;
                for (int64_t i = 0; i < take; ++i) dst[i] += tail[i];
            }
        }
    }
    return out;
}

WaveformRGB compute_waveform_rgb(const Audio &audio, int32_t n_bins) {
    const Audio st = ensure_stereo(audio);
    const int64_t n = st.amostras;
    if (n <= 0 || n_bins <= 0) {
        return {};
    }
    const auto bins = static_cast<std::size_t>(std::min<int64_t>(std::max<int32_t>(1, n_bins), n));

    Audio mono(1, n, st.taxa);
    const float *l = st.canal(0);
    const float *r = st.canal(1);
    float *m = mono.canal(0);
    for (int64_t i = 0; i < n; ++i) {
        m[i] = 0.5f * (l[i] + r[i]);
    }

    const auto bands = split_3band(mono, 250.0, 2500.0);
    const float *bl = bands.low.canal(0);
    const float *bm = bands.mid.canal(0);
    const float *bh = bands.high.canal(0);

    WaveformRGB out;
    out.amp.assign(bins, 0.0f);
    out.low.assign(bins, 0.0f);
    out.mid.assign(bins, 0.0f);
    out.high.assign(bins, 0.0f);
    out.rms.assign(bins, 0.0f);

    std::vector<float> seg_abs;
    for (std::size_t i = 0; i < bins; ++i) {
        const auto s0 = static_cast<int64_t>((static_cast<double>(i) * static_cast<double>(n)) / static_cast<double>(bins));
        const auto s1 = static_cast<int64_t>((static_cast<double>(i + 1) * static_cast<double>(n)) / static_cast<double>(bins));
        if (s1 <= s0) continue;
        const auto cnt = static_cast<std::size_t>(s1 - s0);
        seg_abs.resize(cnt);
        double sl = 0.0, sm = 0.0, sh = 0.0, sr_sq = 0.0;
        for (int64_t k = s0; k < s1; ++k) {
            const float mv = m[k];
            seg_abs[static_cast<std::size_t>(k - s0)] = std::abs(mv);
            sr_sq += static_cast<double>(mv) * static_cast<double>(mv);
            sl += static_cast<double>(bl[k]) * static_cast<double>(bl[k]);
            sm += static_cast<double>(bm[k]) * static_cast<double>(bm[k]);
            sh += static_cast<double>(bh[k]) * static_cast<double>(bh[k]);
        }
        const double inv = 1.0 / static_cast<double>(cnt);
        out.amp[i] = percentil(seg_abs, 94.0);
        out.rms[i] = static_cast<float>(std::sqrt(sr_sq * inv + 1e-12));
        out.low[i] = static_cast<float>(std::sqrt(sl * inv + 1e-12));
        out.mid[i] = static_cast<float>(std::sqrt(sm * inv + 1e-12));
        out.high[i] = static_cast<float>(std::sqrt(sh * inv + 1e-12));
    }

    const float amp_ref = percentil(out.amp, 99.0) + 1e-6f;
    const float rms_ref = percentil(out.rms, 99.0) + 1e-6f;
    const float l_ref = percentil(out.low, 96.0) + 1e-6f;
    const float m_ref = percentil(out.mid, 96.0) + 1e-6f;
    const float h_ref = percentil(out.high, 96.0) + 1e-6f;

    for (std::size_t i = 0; i < bins; ++i) {
        out.amp[i] = std::clamp(out.amp[i] / amp_ref, 0.0f, 1.0f);
        out.rms[i] = std::clamp(out.rms[i] / rms_ref, 0.0f, 1.0f);
        out.low[i] = std::clamp(out.low[i] / l_ref, 0.0f, 1.0f);
        out.mid[i] = std::clamp(out.mid[i] / m_ref, 0.0f, 1.0f);
        out.high[i] = std::clamp(out.high[i] / h_ref, 0.0f, 1.0f);
    }
    return out;
}

}  // namespace remix::automix
