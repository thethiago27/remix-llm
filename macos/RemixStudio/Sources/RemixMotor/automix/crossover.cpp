#include "automix/crossover.hpp"

#include <cmath>
#include <numbers>

#include "comum/erros.hpp"

namespace remix::automix {

namespace {

constexpr double kPi = std::numbers::pi_v<double>;

dsp::Secao butter2_allpass_sos(double fc, double sr) {
    const double k = std::tan(kPi * fc / sr);
    const double k2 = k * k;
    const double rt2_k = std::sqrt(2.0) * k;
    const double a0 = 1.0 + rt2_k + k2;
    const double b0 = (1.0 - rt2_k + k2) / a0;
    const double b1 = 2.0 * (k2 - 1.0) / a0;
    return {b0, b1, 1.0, 1.0, b1, b0};
}

dsp::Sos lr4_sos(double fc, double sr, const std::string &btype) {
    const dsp::Sos b2 = dsp::butter(2, {fc}, btype, sr);
    dsp::Sos lr4;
    lr4.reserve(b2.size() * 2);
    for (const auto &s : b2) lr4.push_back(s);
    for (const auto &s : b2) lr4.push_back(s);
    return lr4;
}

std::vector<double> resample_curve(const std::vector<float> &src, std::size_t n) {
    std::vector<double> out(n, 1.0);
    if (n == 0 || src.empty()) return out;
    if (src.size() == 1) {
        std::fill(out.begin(), out.end(), static_cast<double>(src[0]));
        return out;
    }
    if (src.size() == n) {
        for (std::size_t i = 0; i < n; ++i) out[i] = static_cast<double>(src[i]);
        return out;
    }
    const double scale = static_cast<double>(src.size() - 1) / static_cast<double>(std::max<std::size_t>(1, n - 1));
    for (std::size_t i = 0; i < n; ++i) {
        const double pos = static_cast<double>(i) * scale;
        const auto i0 = static_cast<std::size_t>(std::floor(pos));
        const auto i1 = std::min(i0 + 1, src.size() - 1);
        const double frac = pos - static_cast<double>(i0);
        out[i] = static_cast<double>(src[i0]) * (1.0 - frac) + static_cast<double>(src[i1]) * frac;
    }
    return out;
}

}  // namespace

LR4ThreeBandFilter design_lr4_3band(double sr, double low_hz, double high_hz) {
    if (!std::isfinite(sr) || sr < 100.0) {
        throw ErroDeEntrada("taxa de amostragem inválida para crossover LR4.");
    }
    if (!(10.0 < low_hz && low_hz < high_hz && high_hz < 0.48 * sr)) {
        throw ErroDeEntrada("frequências de crossover inválidas (low_hz < high_hz < 0.48 * sr).");
    }
    LR4ThreeBandFilter flt;
    flt.sr = sr;
    flt.low_hz = low_hz;
    flt.high_hz = high_hz;
    flt.sos_lp_low = lr4_sos(low_hz, sr, "lowpass");
    flt.sos_hp_low = lr4_sos(low_hz, sr, "highpass");
    flt.sos_lp_high = lr4_sos(high_hz, sr, "lowpass");
    flt.sos_hp_high = lr4_sos(high_hz, sr, "highpass");
    flt.sos_ap_high = {butter2_allpass_sos(high_hz, sr)};
    return flt;
}

ThreeBands split_3band(const Audio &audio, double low_hz, double high_hz,
                       const LR4ThreeBandFilter *crossover) {
    if (audio.canais < 1 || audio.amostras < 0) {
        throw ErroDeEntrada("split_3band: áudio de entrada inválido.");
    }
    LR4ThreeBandFilter local;
    const LR4ThreeBandFilter &flt = crossover ? *crossover : (local = design_lr4_3band(audio.taxa, low_hz, high_hz));
    const auto n = static_cast<std::size_t>(audio.amostras);

    ThreeBands out;
    out.low = Audio(audio.canais, audio.amostras, audio.taxa);
    out.mid = Audio(audio.canais, audio.amostras, audio.taxa);
    out.high = Audio(audio.canais, audio.amostras, audio.taxa);
    if (n == 0) return out;

    std::vector<double> x64(n);
    for (int32_t c = 0; c < audio.canais; ++c) {
        const float *src = audio.canal(c);
        for (std::size_t i = 0; i < n; ++i) x64[i] = static_cast<double>(src[i]);

        const auto low_raw = dsp::sosfilt(flt.sos_lp_low, x64.data(), n);
        const auto low = dsp::sosfilt(flt.sos_ap_high, low_raw.data(), n);

        const auto mid_high = dsp::sosfilt(flt.sos_hp_low, x64.data(), n);
        const auto mid = dsp::sosfilt(flt.sos_lp_high, mid_high.data(), n);
        const auto high = dsp::sosfilt(flt.sos_hp_high, mid_high.data(), n);

        float *dl = out.low.canal(c);
        float *dm = out.mid.canal(c);
        float *dh = out.high.canal(c);
        for (std::size_t i = 0; i < n; ++i) {
            dl[i] = static_cast<float>(low[i]);
            dm[i] = static_cast<float>(mid[i]);
            dh[i] = static_cast<float>(high[i]);
        }
    }
    return out;
}

Audio apply_3band_eq(const Audio &audio,
                     const std::vector<float> &g_low,
                     const std::vector<float> &g_mid,
                     const std::vector<float> &g_high,
                     double low_hz,
                     double high_hz,
                     const LR4ThreeBandFilter *crossover) {
    ThreeBands bands = split_3band(audio, low_hz, high_hz, crossover);
    const auto n = static_cast<std::size_t>(audio.amostras);
    Audio out(audio.canais, audio.amostras, audio.taxa);
    if (n == 0) return out;

    const auto gl = resample_curve(g_low, n);
    const auto gm = resample_curve(g_mid, n);
    const auto gh = resample_curve(g_high, n);

    for (int32_t c = 0; c < audio.canais; ++c) {
        const float *l = bands.low.canal(c);
        const float *m = bands.mid.canal(c);
        const float *h = bands.high.canal(c);
        float *dst = out.canal(c);
        for (std::size_t i = 0; i < n; ++i) {
            dst[i] = static_cast<float>(static_cast<double>(l[i]) * gl[i] +
                                        static_cast<double>(m[i]) * gm[i] +
                                        static_cast<double>(h[i]) * gh[i]);
        }
    }
    return out;
}

}  // namespace remix::automix
