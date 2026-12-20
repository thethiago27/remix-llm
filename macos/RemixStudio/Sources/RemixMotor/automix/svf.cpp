#include "automix/svf.hpp"

#include <algorithm>
#include <cmath>
#include <numbers>

#include "comum/erros.hpp"

namespace remix::automix {

namespace {

constexpr double kPi = std::numbers::pi_v<double>;

std::vector<double> resample_double(const std::vector<double> &src, std::size_t n, double fallback) {
    std::vector<double> out(n, fallback);
    if (n == 0 || src.empty()) return out;
    if (src.size() == 1) {
        std::fill(out.begin(), out.end(), src[0]);
        return out;
    }
    if (src.size() == n) return src;
    const double scale = static_cast<double>(src.size() - 1) / static_cast<double>(std::max<std::size_t>(1, n - 1));
    for (std::size_t i = 0; i < n; ++i) {
        const double pos = static_cast<double>(i) * scale;
        const auto i0 = static_cast<std::size_t>(std::floor(pos));
        const auto i1 = std::min(i0 + 1, src.size() - 1);
        const double frac = pos - static_cast<double>(i0);
        out[i] = src[i0] * (1.0 - frac) + src[i1] * frac;
    }
    return out;
}

void svf_channel(const float *x, float *out, std::size_t n,
                 const double *cutoff_hz, const double *q_arr,
                 double sr, SVFMode mode) {
    double ic1eq = 0.0;
    double ic2eq = 0.0;
    const double max_fc = sr * 0.48;
    const double pi_over_sr = kPi / sr;

    for (std::size_t i = 0; i < n; ++i) {
        double fc = cutoff_hz[i];
        if (fc < 15.0) fc = 15.0;
        else if (fc > max_fc) fc = max_fc;

        double q = q_arr[i];
        if (q < 0.05) q = 0.05;

        const double g = std::tan(pi_over_sr * fc);
        const double k = 1.0 / q;
        const double a1 = 1.0 / (1.0 + g * (g + k));
        const double a2 = g * a1;
        const double a3 = g * a2;

        const double v0 = static_cast<double>(x[i]);
        const double v3 = v0 - ic2eq;
        const double v1 = a1 * ic1eq + a2 * v3;
        const double v2 = ic2eq + a2 * ic1eq + a3 * v3;

        ic1eq = 2.0 * v1 - ic1eq;
        ic2eq = 2.0 * v2 - ic2eq;

        double y = 0.0;
        switch (mode) {
            case SVFMode::lp:    y = v2; break;
            case SVFMode::hp:    y = v0 - k * v1 - v2; break;
            case SVFMode::bp:    y = v1; break;
            case SVFMode::notch: y = v0 - k * v1; break;
        }
        out[i] = static_cast<float>(y);
    }
}

}  // namespace

SVFMode parse_svf_mode(const std::string &mode) {
    if (mode == "lp" || mode == "lpf" || mode == "lowpass") return SVFMode::lp;
    if (mode == "hp" || mode == "hpf" || mode == "highpass") return SVFMode::hp;
    if (mode == "bp" || mode == "bpf" || mode == "bandpass") return SVFMode::bp;
    if (mode == "notch") return SVFMode::notch;
    throw ErroDeEntrada("modo SVF desconhecido: '" + mode + "'");
}

Audio svf_filter(const Audio &audio,
                 const std::vector<double> &cutoff_hz,
                 const std::vector<double> &q,
                 SVFMode mode) {
    if (audio.canais < 1 || audio.amostras < 0 || audio.taxa < 100.0) {
        throw ErroDeEntrada("svf_filter: áudio de entrada inválido.");
    }
    const auto n = static_cast<std::size_t>(audio.amostras);
    Audio out(audio.canais, audio.amostras, audio.taxa);
    if (n == 0) return out;

    const auto fc_arr = resample_double(cutoff_hz, n, 1000.0);
    const auto q_arr = resample_double(q, n, 0.7071);

    for (int32_t c = 0; c < audio.canais; ++c) {
        svf_channel(audio.canal(c), out.canal(c), n, fc_arr.data(), q_arr.data(), audio.taxa, mode);
    }
    return out;
}

Audio dj_color_filter(const Audio &audio,
                      const std::vector<double> &knob,
                      double resonance) {
    if (audio.canais < 1 || audio.amostras < 0 || audio.taxa < 100.0) {
        throw ErroDeEntrada("dj_color_filter: áudio de entrada inválido.");
    }
    const auto n = static_cast<std::size_t>(audio.amostras);
    if (n == 0) return Audio(audio.canais, 0, audio.taxa);

    auto k_arr = resample_double(knob, n, 0.0);
    double max_abs = 0.0;
    for (double &v : k_arr) {
        v = std::clamp(v, -1.0, 1.0);
        max_abs = std::max(max_abs, std::abs(v));
    }
    if (max_abs < 1e-3) {
        return audio;
    }

    std::vector<double> lp_amt(n), hp_amt(n), q_lp(n), q_hp(n), lp_fc(n), hp_fc(n);
    bool any_lp = false;
    bool any_hp = false;
    const double lp_ratio = 90.0 / 20000.0;
    const double hp_ratio = 9500.0 / 20.0;

    for (std::size_t i = 0; i < n; ++i) {
        const double la = std::clamp(-k_arr[i], 0.0, 1.0);
        const double ha = std::clamp(k_arr[i], 0.0, 1.0);
        lp_amt[i] = la;
        hp_amt[i] = ha;
        if (la > 1e-3) any_lp = true;
        if (ha > 1e-3) any_hp = true;
        q_lp[i] = 0.7071 + (resonance - 0.7071) * std::sin(kPi * std::clamp(la, 0.0, 0.95));
        q_hp[i] = 0.7071 + (resonance - 0.7071) * std::sin(kPi * std::clamp(ha, 0.0, 0.95));
        lp_fc[i] = 20000.0 * std::pow(lp_ratio, la);
        hp_fc[i] = 20.0 * std::pow(hp_ratio, ha);
    }

    Audio out = audio;
    if (any_lp) {
        Audio lp_sig = svf_filter(audio, lp_fc, q_lp, SVFMode::lp);
        for (int32_t c = 0; c < audio.canais; ++c) {
            float *dst = out.canal(c);
            const float *src = lp_sig.canal(c);
            for (std::size_t i = 0; i < n; ++i) {
                const float wet = static_cast<float>(std::clamp(lp_amt[i] / 0.04, 0.0, 1.0));
                dst[i] = dst[i] * (1.0f - wet) + src[i] * wet;
            }
        }
    }
    if (any_hp) {
        Audio hp_sig = svf_filter(out, hp_fc, q_hp, SVFMode::hp);
        for (int32_t c = 0; c < audio.canais; ++c) {
            float *dst = out.canal(c);
            const float *src = hp_sig.canal(c);
            for (std::size_t i = 0; i < n; ++i) {
                const float wet = static_cast<float>(std::clamp(hp_amt[i] / 0.04, 0.0, 1.0));
                dst[i] = dst[i] * (1.0f - wet) + src[i] * wet;
            }
        }
    }
    return out;
}

}  // namespace remix::automix
