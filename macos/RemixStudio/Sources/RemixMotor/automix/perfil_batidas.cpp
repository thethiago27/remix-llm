#include "automix/perfil_batidas.hpp"

#include <algorithm>
#include <cmath>
#include <vector>

#include "automix/crossover.hpp"
#include "automix/stretch.hpp"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/reamostragem.hpp"
#include "dsp/stft.hpp"
#include "librosa/cqt.hpp"
#include "librosa/espectral.hpp"
#include "metricas/lufs.hpp"
#include "metricas/v2/loudness.hpp"

namespace remix::automix {

namespace {

std::vector<float> to_mono_float(const Audio &st) {
    const auto n = static_cast<std::size_t>(st.amostras);
    std::vector<float> mono(n);
    const float *l = st.canal(0);
    const float *r = st.canal(1);
    for (std::size_t i = 0; i < n; ++i) mono[i] = 0.5f * (l[i] + r[i]);
    return mono;
}

float db_from_rms(double rms) {
    return static_cast<float>(std::max(-80.0, 20.0 * std::log10(std::max(rms, 1e-8))));
}

std::vector<float> estimate_vocal_frames(const Audio &st, const Audio *vocal_stem, std::size_t hop) {
    const auto n = static_cast<std::size_t>(st.amostras);
    const std::size_t n_frames = std::max<std::size_t>(1, (n > 0 ? (n - 1) / hop + 1 : 1));
    const float *l = st.canal(0);
    const float *r = st.canal(1);

    auto frame_rms = [&](const float *x, std::size_t len) {
        std::vector<float> out(n_frames, 0.0f);
        for (std::size_t f = 0; f < n_frames; ++f) {
            const std::size_t s0 = f * hop;
            const std::size_t s1 = std::min(len, s0 + hop);
            if (s1 <= s0) continue;
            double sq = 0.0;
            for (std::size_t i = s0; i < s1; ++i) sq += static_cast<double>(x[i]) * static_cast<double>(x[i]);
            out[f] = static_cast<float>(std::sqrt(sq / static_cast<double>(hop)));
        }
        return out;
    };

    const auto mono = to_mono_float(st);
    const auto tot = frame_rms(mono.data(), n);

    if (vocal_stem && vocal_stem->amostras > 0) {
        const Audio vst = ensure_stereo(*vocal_stem);
        const auto vm = to_mono_float(vst);
        const auto vr = frame_rms(vm.data(), vm.size());
        const float p90 = percentil(vr, 90.0) + 1e-6f;
        std::vector<float> act(n_frames);
        for (std::size_t f = 0; f < n_frames; ++f) {
            const float ratio = vr[f] / (tot[f] + 1e-6f);
            const float abs_a = std::clamp(vr[f] / p90, 0.0f, 1.0f);
            act[f] = std::clamp(0.6f * ratio * 1.8f + 0.4f * abs_a, 0.0f, 1.0f);
        }
        return act;
    }

    // Heurística estéreo + faixa média (centro M/(M+S) nas bandas de voz)
    const auto co = design_lr4_3band(st.taxa, 300.0, 3400.0);
    const auto bands = split_3band(st, 300.0, 3400.0, &co);
    const float *ml = bands.mid.canal(0);
    const float *mr = bands.mid.canal(1);

    std::vector<float> raw(n_frames, 0.0f);
    for (std::size_t f = 0; f < n_frames; ++f) {
        const std::size_t s0 = f * hop;
        const std::size_t s1 = std::min(n, s0 + hop);
        if (s1 <= s0) continue;
        double e_mid_ch = 0.0, e_side_ch = 0.0;
        for (std::size_t i = s0; i < s1; ++i) {
            const double m = 0.5 * (static_cast<double>(ml[i]) + static_cast<double>(mr[i]));
            const double s = 0.5 * (static_cast<double>(ml[i]) - static_cast<double>(mr[i]));
            e_mid_ch += m * m;
            e_side_ch += s * s;
        }
        const double tot_band = e_mid_ch + e_side_ch + 1e-12;
        const double center_ratio = e_mid_ch / tot_band;
        const double band_rms = std::sqrt(e_mid_ch / static_cast<double>(hop));
        const double tot_ratio = band_rms / (static_cast<double>(tot[f]) + 1e-6);
        raw[f] = static_cast<float>(std::clamp(center_ratio * tot_ratio * 1.35, 0.0, 1.0));
    }
    const float p95 = std::max(0.25f, percentil(raw, 95.0));
    for (float &v : raw) v = std::clamp(v / p95, 0.0f, 1.0f);
    return raw;
}

std::vector<double> compute_embedding(const BeatSpectralProfileData &p) {
    std::vector<double> emb;
    emb.reserve(32);
    // Média e desvio dos MFCCs (26 dimensões se 13 coefs)
    for (const auto &row : p.mfcc) {
        if (row.empty()) { emb.push_back(0.0); emb.push_back(0.0); continue; }
        double sum = 0.0;
        for (float v : row) sum += static_cast<double>(v);
        const double mean = sum / static_cast<double>(row.size());
        double var = 0.0;
        for (float v : row) { const double d = static_cast<double>(v) - mean; var += d * d; }
        emb.push_back(mean / 100.0);
        emb.push_back(std::sqrt(var / static_cast<double>(row.size())) / 50.0);
    }
    auto avg = [](const std::vector<float> &v) {
        if (v.empty()) return 0.0;
        double s = 0.0;
        for (float x : v) s += static_cast<double>(x);
        return s / static_cast<double>(v.size());
    };
    emb.push_back(avg(p.centroid) / 8000.0);
    emb.push_back(avg(p.flatness));
    emb.push_back(avg(p.percussive_ratio));
    emb.push_back((avg(p.low_db) + 60.0) / 60.0);
    emb.push_back((avg(p.mid_db) + 60.0) / 60.0);
    emb.push_back((avg(p.high_db) + 60.0) / 60.0);
    double norm_sq = 0.0;
    for (double x : emb) norm_sq += x * x;
    const double norm = std::sqrt(norm_sq);
    if (norm > 1e-8) {
        for (double &x : emb) x /= norm;
    }
    return emb;
}

}  // namespace

PerfilDeBatidasResultado extrair_perfil_batidas(const Audio &audio,
                                                const Audio *vocal_stem,
                                                const BeatGrid &grid,
                                                const Cancelamento *cancelamento) {
    if (audio.canais < 1 || audio.amostras < 2 || !std::isfinite(audio.taxa) || audio.taxa < 100.0) {
        throw ErroDeEntrada("extrair_perfil_batidas: áudio inválido.");
    }
    grid.validate();
    if (cancelamento) cancelamento->verificar();

    const Audio st = ensure_stereo(audio);
    const double sr = st.taxa;
    const int64_t n = st.amostras;
    const auto n_beats = static_cast<std::size_t>(grid.size());

    // 1. Crossover LR4 3 bandas para low/mid/high dB e RMS por batida
    const auto bands = split_3band(st, 250.0, 2500.0);
    const auto mono = to_mono_float(st);
    const auto mono_low = to_mono_float(bands.low);
    const auto mono_mid = to_mono_float(bands.mid);
    const auto mono_high = to_mono_float(bands.high);

    if (cancelamento) cancelamento->verificar();

    // 2. Análise espectral em 22050 Hz (STFT, MFCC, chroma CQT)
    constexpr double kSrFeat = 22050.0;
    constexpr std::size_t kNFft = 2048;
    constexpr std::size_t kHop = 512;
    const Audio feat_audio = dsp::converter(st, kSrFeat, 1, cancelamento);
    const float *y_feat_ptr = feat_audio.canal(0);
    const auto y_feat_len = static_cast<std::size_t>(feat_audio.amostras);

    const auto S = dsp::stft(y_feat_ptr, y_feat_len, kNFft, kHop);
    const std::size_t n_frames = S.quadros;
    const std::size_t n_freq = S.frequencias;

    std::vector<float> centroid_f(n_frames, 0.0f);
    std::vector<float> flatness_f(n_frames, 0.0f);
    std::vector<float> onset_f(n_frames, 0.0f);
    std::vector<float> perc_f(n_frames, 0.5f);
    std::vector<float> prev_mag(n_freq, 0.0f);

    for (std::size_t t = 0; t < n_frames; ++t) {
        double num_c = 0.0, den_c = 0.0, sum_log = 0.0, sum_pow = 0.0;
        double flux = 0.0, hi_e = 0.0, tot_e = 0.0;
        for (std::size_t f = 0; f < n_freq; ++f) {
            const auto &c = S.em(f, t);
            const double mag = std::sqrt(static_cast<double>(c.real()) * c.real() +
                                         static_cast<double>(c.imag()) * c.imag());
            const double pwr = mag * mag;
            const double hz = static_cast<double>(f) * kSrFeat / static_cast<double>(kNFft);
            num_c += hz * mag;
            den_c += mag;
            sum_log += std::log(pwr + 1e-12);
            sum_pow += pwr;
            const double diff = mag - static_cast<double>(prev_mag[f]);
            if (diff > 0.0) flux += diff;
            prev_mag[f] = static_cast<float>(mag);
            tot_e += pwr;
            if (hz >= 1500.0) hi_e += pwr;
        }
        centroid_f[t] = den_c > 1e-9 ? static_cast<float>(num_c / den_c) : 0.0f;
        const double geom = std::exp(sum_log / static_cast<double>(std::max<std::size_t>(1, n_freq)));
        const double arith = sum_pow / static_cast<double>(std::max<std::size_t>(1, n_freq)) + 1e-12;
        flatness_f[t] = static_cast<float>(std::clamp(geom / arith, 0.0, 1.0));
        onset_f[t] = static_cast<float>(flux / static_cast<double>(std::max<std::size_t>(1, n_freq)));
        // Proxy rápido e estável de percussividade combinando fluxo espectral + energia de agudos
        perc_f[t] = static_cast<float>(std::clamp(0.55 * (hi_e / (tot_e + 1e-12)) + 0.45 * std::tanh(onset_f[t] * 12.0), 0.0, 1.0));
    }

    if (cancelamento) cancelamento->verificar();

    librosa::OpcoesChromaCqt op_chroma;
    op_chroma.sr = kSrFeat;
    op_chroma.hop_length = static_cast<int>(kHop);
    op_chroma.normalizar = true;
    const auto chroma_f = librosa::chroma_cqt(y_feat_ptr, y_feat_len, op_chroma);

    const auto mfcc_f = librosa::mfcc(y_feat_ptr, y_feat_len, kSrFeat, 13);

    const auto vocal_f = estimate_vocal_frames(st, vocal_stem, kHop);

    // 3. Agrega por batida [t_i, t_{i+1})
    BeatSpectralProfileData p;
    p.rms.assign(n_beats, 0.0f);
    p.low_db.assign(n_beats, -80.0f);
    p.mid_db.assign(n_beats, -80.0f);
    p.high_db.assign(n_beats, -80.0f);
    p.peak.assign(n_beats, 0.0f);
    p.centroid.assign(n_beats, 0.0f);
    p.flatness.assign(n_beats, 0.0f);
    p.percussive_ratio.assign(n_beats, 0.0f);
    p.vocal_activity.assign(n_beats, 0.0f);
    p.chroma.assign(12, std::vector<float>(n_beats, 0.0f));
    p.mfcc.assign(13, std::vector<float>(n_beats, 0.0f));

    const double period = grid.period();
    const double frames_per_sec_feat = kSrFeat / static_cast<double>(kHop);
    const double frames_per_sec_voc = sr / static_cast<double>(kHop);

    for (std::size_t b = 0; b < n_beats; ++b) {
        const double t0 = grid.times[b];
        const double t1 = (b + 1 < n_beats) ? grid.times[b + 1] : (t0 + period);
        const int64_t s0 = std::clamp<int64_t>(static_cast<int64_t>(std::llround(t0 * sr)), 0, n);
        const int64_t s1 = std::clamp<int64_t>(static_cast<int64_t>(std::llround(t1 * sr)), s0, n);

        if (s1 > s0) {
            double sr_sq = 0.0, sl_sq = 0.0, sm_sq = 0.0, sh_sq = 0.0;
            for (int64_t i = s0; i < s1; ++i) {
                sr_sq += static_cast<double>(mono[i]) * mono[i];
                sl_sq += static_cast<double>(mono_low[i]) * mono_low[i];
                sm_sq += static_cast<double>(mono_mid[i]) * mono_mid[i];
                sh_sq += static_cast<double>(mono_high[i]) * mono_high[i];
            }
            const double inv = 1.0 / static_cast<double>(s1 - s0);
            p.rms[b] = static_cast<float>(std::sqrt(sr_sq * inv));
            p.low_db[b] = db_from_rms(std::sqrt(sl_sq * inv));
            p.mid_db[b] = db_from_rms(std::sqrt(sm_sq * inv));
            p.high_db[b] = db_from_rms(std::sqrt(sh_sq * inv));
        }

        const std::size_t f0 = std::min(n_frames - 1, static_cast<std::size_t>(std::max<int64_t>(0, static_cast<int64_t>(std::floor(t0 * frames_per_sec_feat)))));
        const std::size_t f1 = std::clamp<std::size_t>(static_cast<std::size_t>(std::ceil(t1 * frames_per_sec_feat)), f0 + 1, n_frames);
        double c_sum = 0.0, fl_sum = 0.0, pr_sum = 0.0;
        float pk = 0.0f;
        for (std::size_t f = f0; f < f1; ++f) {
            c_sum += centroid_f[f];
            fl_sum += flatness_f[f];
            pr_sum += perc_f[f];
            pk = std::max(pk, onset_f[f]);
        }
        const double inv_f = 1.0 / static_cast<double>(f1 - f0);
        p.centroid[b] = static_cast<float>(c_sum * inv_f);
        p.flatness[b] = static_cast<float>(fl_sum * inv_f);
        p.percussive_ratio[b] = static_cast<float>(pr_sum * inv_f);
        p.peak[b] = pk;

        if (chroma_f.linhas == 12 && chroma_f.colunas > 0) {
            const std::size_t cf0 = std::min(f0, chroma_f.colunas - 1);
            const std::size_t cf1 = std::clamp<std::size_t>(f1, cf0 + 1, chroma_f.colunas);
            const double inv_cf = 1.0 / static_cast<double>(cf1 - cf0);
            for (std::size_t r = 0; r < 12; ++r) {
                double s = 0.0;
                for (std::size_t f = cf0; f < cf1; ++f) s += chroma_f.em(r, f);
                p.chroma[r][b] = static_cast<float>(s * inv_cf);
            }
        }
        if (mfcc_f.linhas >= 13 && mfcc_f.colunas > 0) {
            const std::size_t mf0 = std::min(f0, mfcc_f.colunas - 1);
            const std::size_t mf1 = std::clamp<std::size_t>(f1, mf0 + 1, mfcc_f.colunas);
            const double inv_mf = 1.0 / static_cast<double>(mf1 - mf0);
            for (std::size_t r = 0; r < 13; ++r) {
                double s = 0.0;
                for (std::size_t f = mf0; f < mf1; ++f) s += mfcc_f.em(r, f);
                p.mfcc[r][b] = static_cast<float>(s * inv_mf);
            }
        }

        const std::size_t vf0 = std::min(vocal_f.size() - 1, static_cast<std::size_t>(std::max<int64_t>(0, static_cast<int64_t>(std::floor(t0 * frames_per_sec_voc)))));
        const std::size_t vf1 = std::clamp<std::size_t>(static_cast<std::size_t>(std::ceil(t1 * frames_per_sec_voc)), vf0 + 1, vocal_f.size());
        double v_sum = 0.0;
        for (std::size_t f = vf0; f < vf1; ++f) v_sum += vocal_f[f];
        p.vocal_activity[b] = static_cast<float>(v_sum / static_cast<double>(vf1 - vf0));
    }

    // 4. LUFS integrado, True Peak 4× e embedding
    PerfilDeBatidasResultado out;
    out.profile = std::move(p);
    if (static_cast<double>(n) >= 0.4 * sr) {
        if (auto lufs = lufs_integrado(st)) out.lufs = *lufs;
        else out.lufs = -70.0;
    } else {
        double sum_sq = 0.0;
        for (float v : mono) sum_sq += static_cast<double>(v) * v;
        out.lufs = std::max(-70.0, static_cast<double>(db_from_rms(std::sqrt(sum_sq / static_cast<double>(n)))));
    }
    const double tp_lin = v2::truePeak(st, 0, n, cancelamento);
    out.true_peak_db = v2::emDb(tp_lin).value_or(-70.0);
    out.embedding = compute_embedding(out.profile);
    return out;
}

}  // namespace remix::automix
