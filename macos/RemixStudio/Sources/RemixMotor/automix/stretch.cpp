#include "automix/stretch.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <exception>
#include <memory>
#include <pthread.h>
#include <type_traits>

#include "RubberBandStretcher.h"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/fft.hpp"
#include "dsp/filtros.hpp"
#include "render/time_stretch.hpp"

namespace remix::automix {

namespace {

constexpr double kStretchGuardSeconds = 0.25;
constexpr std::size_t kPilhaR2 = 64u << 20;

using RB = RubberBand::RubberBandStretcher;

struct LoggerMudo final : RB::Logger {
    void log(const char *) override {}
    void log(const char *, double) override {}
    void log(const char *, double, double) override {}
};

std::shared_ptr<RB::Logger> loggerMudo() {
    static const std::shared_ptr<RB::Logger> logger = std::make_shared<LoggerMudo>();
    return logger;
}

template <typename F>
void rodarComPilhaGrande(F &&corpo) {
    struct Tarefa {
        std::remove_reference_t<F> *corpo;
        std::exception_ptr erro;
    } tarefa{&corpo, nullptr};
    pthread_attr_t atributos;
    pthread_attr_init(&atributos);
    pthread_attr_setstacksize(&atributos, kPilhaR2);
    pthread_t thread{};
    const int rc = pthread_create(&thread, &atributos, [](void *ptr) -> void * {
        auto *t = static_cast<Tarefa *>(ptr);
        try {
            (*t->corpo)();
        } catch (...) {
            t->erro = std::current_exception();
        }
        return nullptr;
    }, &tarefa);
    pthread_attr_destroy(&atributos);
    if (rc != 0) {
        corpo();
        return;
    }
    pthread_join(thread, nullptr);
    if (tarefa.erro) std::rethrow_exception(tarefa.erro);
}

// `alinhar`: enche o começo com getPreferredStartPad(), como a biblioteca pede no modo em tempo real. Sem isso a saída fica adiantada
// (46 ms no motor R3, 23 ms no R2); as transições sem camadas de loop ainda saem assim, para o áudio delas não mudar.
Audio rubberband_variable(const Audio &seg, const std::vector<double> &speed,
                          double pitch_semitones, bool high_quality,
                          const Cancelamento *cancelamento, bool alinhar = false) {
    const auto n_in = static_cast<std::size_t>(seg.amostras);
    if (n_in == 0) return Audio(2, 0, seg.taxa);

    RB::Options opts = RB::OptionProcessRealTime | RB::OptionThreadingNever |
                       RB::OptionChannelsTogether | RB::OptionPitchHighQuality |
                       RB::OptionTransientsCrisp | RB::OptionDetectorCompound |
                       RB::OptionFormantPreserved;
    opts |= high_quality ? RB::OptionEngineFiner : RB::OptionEngineFaster;

    Audio out(2, 0, seg.taxa);
    auto executar = [&]() {
        RB stretcher(static_cast<std::size_t>(seg.taxa), 2, loggerMudo(), opts, 1.0,
                     std::pow(2.0, pitch_semitones / 12.0));
        stretcher.setExpectedInputDuration(n_in);

        constexpr std::size_t kBlock = 256;
        stretcher.setMaxProcessSize(kBlock);

        if (alinhar) stretcher.setTimeRatio(1.0 / std::clamp(speed[0], 0.5, 2.0));
        const std::size_t latency = stretcher.getStartDelay();
        double expected_out = 0.0;
        for (std::size_t i = 0; i < n_in; ++i) {
            expected_out += 1.0 / std::clamp(speed[i], 0.5, 2.0);
        }
        const auto est_cap = static_cast<std::size_t>(std::ceil(expected_out)) + latency + 4096;
        out.dados[0].reserve(est_cap);
        out.dados[1].reserve(est_cap);

        std::vector<float> tmp_l(4096), tmp_r(4096);
        float *out_ptrs[2] = {tmp_l.data(), tmp_r.data()};

        auto drenar = [&](std::size_t max_take) {
            while (stretcher.available() > 0) {
                const auto avail = static_cast<std::size_t>(stretcher.available());
                const std::size_t chunk = std::min({avail, tmp_l.size(), max_take});
                if (chunk == 0) break;
                const std::size_t got = stretcher.retrieve(out_ptrs, chunk);
                if (got == 0) break;
                out.dados[0].insert(out.dados[0].end(), tmp_l.begin(), tmp_l.begin() + static_cast<std::ptrdiff_t>(got));
                out.dados[1].insert(out.dados[1].end(), tmp_r.begin(), tmp_r.begin() + static_cast<std::ptrdiff_t>(got));
            }
        };

        if (alinhar) {
            const std::vector<float> zeros(kBlock, 0.0f);
            const float *z[2] = {zeros.data(), zeros.data()};
            for (std::size_t falta = stretcher.getPreferredStartPad(); falta > 0;) {
                const std::size_t chunk = std::min(kBlock, falta);
                stretcher.process(z, chunk, false);
                falta -= chunk;
                drenar(tmp_l.size());
            }
        }

        std::size_t pos = 0;
        const float *in_l = seg.canal(0);
        const float *in_r = seg.canal(1);
        while (pos < n_in) {
            if (cancelamento) cancelamento->verificar();
            const std::size_t chunk = std::min(kBlock, n_in - pos);
            double sum_inv_speed = 0.0;
            for (std::size_t i = 0; i < chunk; ++i) {
                sum_inv_speed += 1.0 / std::clamp(speed[pos + i], 0.5, 2.0);
            }
            const double time_ratio = sum_inv_speed / static_cast<double>(chunk);
            stretcher.setTimeRatio(time_ratio);
            const float *in_ptrs[2] = {in_l + pos, in_r + pos};
            const bool is_final = (pos + chunk == n_in);
            stretcher.process(in_ptrs, chunk, is_final);
            pos += chunk;
            drenar(tmp_l.size());
        }
        drenar(tmp_l.size());

        // Remove o atraso inicial introduzido pelo modo em tempo real do Rubber Band.
        const std::size_t trim = std::min(latency, out.dados[0].size());
        if (trim > 0) {
            out.dados[0].erase(out.dados[0].begin(), out.dados[0].begin() + static_cast<std::ptrdiff_t>(trim));
            out.dados[1].erase(out.dados[1].begin(), out.dados[1].begin() + static_cast<std::ptrdiff_t>(trim));
        }
        out.amostras = static_cast<int64_t>(out.dados[0].size());
    };

    if (high_quality) {
        executar();
    } else {
        rodarComPilhaGrande(executar);
    }
    return out;
}

std::size_t next_pow2(std::size_t v) {
    std::size_t p = 1;
    while (p < v) p <<= 1;
    return p;
}

}  // namespace

std::vector<double> mono_mix(const Audio &audio) {
    const Audio st = ensure_stereo(audio);
    const auto n = static_cast<std::size_t>(st.amostras);
    std::vector<double> mono(n);
    const float *l = st.canal(0);
    const float *r = st.canal(1);
    for (std::size_t i = 0; i < n; ++i) {
        mono[i] = 0.5 * (static_cast<double>(l[i]) + static_cast<double>(r[i]));
    }
    return mono;
}

Audio ensure_stereo(const Audio &audio) {
    if (audio.canais < 1 || audio.amostras < 0) {
        throw ErroDeEntrada("ensure_stereo: áudio inválido.");
    }
    if (audio.canais == 2) return audio;
    Audio out(2, audio.amostras, audio.taxa);
    if (audio.amostras == 0) return out;
    const auto bytes = static_cast<std::size_t>(audio.amostras) * sizeof(float);
    if (audio.canais == 1) {
        std::memcpy(out.canal(0), audio.canal(0), bytes);
        std::memcpy(out.canal(1), audio.canal(0), bytes);
    } else {
        std::memcpy(out.canal(0), audio.canal(0), bytes);
        std::memcpy(out.canal(1), audio.canal(1), bytes);
    }
    return out;
}

Audio take_samples(const Audio &audio, int64_t start, int64_t length) {
    const Audio x = ensure_stereo(audio);
    const int64_t n = x.amostras;
    const int64_t len = std::max<int64_t>(0, length);
    Audio out(2, len, x.taxa);
    const int64_t src0 = std::max<int64_t>(0, start);
    const int64_t src1 = std::min<int64_t>(n, start + len);
    if (src1 > src0) {
        const auto count = static_cast<std::size_t>(src1 - src0) * sizeof(float);
        const int64_t dst0 = src0 - start;
        std::memcpy(out.canal(0) + dst0, x.canal(0) + src0, count);
        std::memcpy(out.canal(1) + dst0, x.canal(1) + src0, count);
    }
    return out;
}

Audio fit_length(const Audio &audio, int64_t target_samples) {
    const Audio x = ensure_stereo(audio);
    if (x.amostras == target_samples) return x;
    return take_samples(x, 0, target_samples);
}

Audio shift_audio(const Audio &audio, int64_t shift_samples) {
    const Audio x = ensure_stereo(audio);
    if (shift_samples == 0) return x;
    const int64_t n = x.amostras;
    Audio out(2, n, x.taxa);
    if (shift_samples > 0) {
        if (shift_samples < n) {
            const auto count = static_cast<std::size_t>(n - shift_samples) * sizeof(float);
            std::memcpy(out.canal(0) + shift_samples, x.canal(0), count);
            std::memcpy(out.canal(1) + shift_samples, x.canal(1), count);
        }
    } else {
        const int64_t s = -shift_samples;
        if (s < n) {
            const auto count = static_cast<std::size_t>(n - s) * sizeof(float);
            std::memcpy(out.canal(0), x.canal(0) + s, count);
            std::memcpy(out.canal(1), x.canal(1) + s, count);
        }
    }
    return out;
}

Audio time_stretch_constant(const Audio &audio,
                            double speed_ratio,
                            double pitch_shift_semitones,
                            bool high_quality) {
    const Audio x = ensure_stereo(audio);
    if (std::abs(speed_ratio - 1.0) < 1e-4 && std::abs(pitch_shift_semitones) < 1e-4) {
        return x;
    }
    if (!std::isfinite(speed_ratio) || speed_ratio <= 0.0) {
        throw ErroDeEntrada("speed_ratio precisa ser finito e > 0.");
    }
    const int64_t n = x.amostras;
    const auto guard = static_cast<int64_t>(std::llround(kStretchGuardSeconds * x.taxa));
    Audio padded(2, n + 2 * guard, x.taxa);
    if (n > 0) {
        const auto bytes = static_cast<std::size_t>(n) * sizeof(float);
        std::memcpy(padded.canal(0) + guard, x.canal(0), bytes);
        std::memcpy(padded.canal(1) + guard, x.canal(1), bytes);
    }
    OpcoesTimeStretch opts;
    opts.altaQualidade = high_quality;
    opts.transientes = Transientes::crisp;
    opts.detector = Detector::compound;
    opts.continuidadeDeFase = true;
    opts.preservarFormantes = true;
    const Audio stretched = timeStretch(padded, x.taxa, speed_ratio, pitch_shift_semitones, opts);
    const auto start = static_cast<int64_t>(std::llround(static_cast<double>(guard) / speed_ratio));
    const auto len = static_cast<int64_t>(std::llround(static_cast<double>(n) / speed_ratio));
    return take_samples(stretched, start, len);
}

std::vector<double> tempo_ramp_source_times(const BeatGrid &grid,
                                            double start_beat,
                                            const TempoRamp &ramp,
                                            const std::vector<double> &t_out) {
    const double dur = ramp.duration();
    std::vector<double> beats(t_out.size());
    for (std::size_t i = 0; i < t_out.size(); ++i) {
        const double t = t_out[i];
        double phi = 0.0;
        if (t < 0.0) {
            phi = t * (ramp.bpm_start / 60.0);
        } else if (t > dur) {
            phi = ramp.beats + (t - dur) * (ramp.bpm_end / 60.0);
        } else {
            phi = ramp.beat(t);
        }
        beats[i] = start_beat + phi;
    }
    return grid.times_array(beats);
}

std::vector<double> tempo_ramp_output_times(const BeatGrid &grid,
                                            double start_beat,
                                            const TempoRamp &ramp,
                                            const std::vector<double> &t_src) {
    const auto grid_beats = grid.beats_array(t_src);
    const double dur = ramp.duration();
    std::vector<double> out(t_src.size());
    for (std::size_t i = 0; i < t_src.size(); ++i) {
        const double phi = grid_beats[i] - start_beat;
        if (phi < 0.0) {
            out[i] = phi * (60.0 / ramp.bpm_start);
        } else if (phi > ramp.beats) {
            out[i] = dur + (phi - ramp.beats) * (60.0 / ramp.bpm_end);
        } else {
            out[i] = ramp.time(phi);
        }
    }
    return out;
}

Audio warp_to_tempo_ramp(const Audio &audio,
                         const BeatGrid &grid,
                         double start_beat,
                         const TempoRamp &ramp,
                         double pitch_shift_semitones,
                         bool high_quality,
                         int64_t pad_before,
                         int64_t pad_after,
                         const Cancelamento *cancelamento,
                         bool alinhar) {
    const Audio x = ensure_stereo(audio);
    grid.validate();
    ramp.validate();
    const double sr = x.taxa;
    const int64_t target = std::max<int64_t>(1, static_cast<int64_t>(std::llround(ramp.duration() * sr)));
    const int64_t pb = std::max<int64_t>(0, pad_before);
    const int64_t pa = std::max<int64_t>(0, pad_after);
    const int64_t total = pb + target + pa;
    const auto guard = static_cast<int64_t>(std::llround(kStretchGuardSeconds * sr));

    const auto t_edges = tempo_ramp_source_times(grid, start_beat, ramp, {
        -static_cast<double>(pb + guard) / sr,
        static_cast<double>(target + pa + guard) / sr,
    });
    const auto i_lo = static_cast<int64_t>(std::floor(t_edges[0] * sr));
    const auto i_hi = static_cast<int64_t>(std::ceil(t_edges[1] * sr)) + 1;
    const Audio seg = take_samples(x, i_lo, i_hi - i_lo);
    const auto n_seg = static_cast<std::size_t>(seg.amostras);
    if (n_seg < 2) return Audio(2, total, sr);

    std::vector<double> t_src(n_seg);
    for (std::size_t i = 0; i < n_seg; ++i) {
        t_src[i] = static_cast<double>(i_lo + static_cast<int64_t>(i)) / sr;
    }
    const auto t_out = tempo_ramp_output_times(grid, start_beat, ramp, t_src);
    const auto first = static_cast<int64_t>(std::llround(-static_cast<double>(pb) - t_out[0] * sr));

    // Derivada central como np.gradient(t_out)
    std::vector<double> speed(n_seg);
    double max_dev = 0.0;
    double s_min = 1e9;
    double s_max = -1e9;
    double s_sum = 0.0;
    const double inv_sr = 1.0 / sr;
    for (std::size_t i = 0; i < n_seg; ++i) {
        double grad = 0.0;
        if (i == 0) {
            grad = t_out[1] - t_out[0];
        } else if (i == n_seg - 1) {
            grad = t_out[n_seg - 1] - t_out[n_seg - 2];
        } else {
            grad = 0.5 * (t_out[i + 1] - t_out[i - 1]);
        }
        const double sp = std::clamp(inv_sr / std::max(grad, 1e-12), 0.5, 2.0);
        speed[i] = sp;
        max_dev = std::max(max_dev, std::abs(sp - 1.0));
        s_min = std::min(s_min, sp);
        s_max = std::max(s_max, sp);
        s_sum += sp;
    }

    if (max_dev < 1e-4 && std::abs(pitch_shift_semitones) < 1e-4) {
        return take_samples(seg, first, total);
    }

    if ((s_max - s_min) < 1e-7) {
        const double const_speed = s_sum / static_cast<double>(n_seg);
        OpcoesTimeStretch opts;
        opts.altaQualidade = high_quality;
        opts.transientes = Transientes::crisp;
        opts.detector = Detector::compound;
        opts.continuidadeDeFase = true;
        opts.preservarFormantes = true;
        const Audio warped = timeStretch(seg, sr, const_speed, pitch_shift_semitones, opts);
        return take_samples(warped, first, total);
    }

    const Audio warped = rubberband_variable(seg, speed, pitch_shift_semitones, high_quality, cancelamento, alinhar);
    return take_samples(warped, first, total);
}

Audio warp_loop_to_beat_times(const Audio &loop, double loop_beats, const std::vector<double> &tempos, int32_t por_batida,
                              double pitch_shift_semitones, bool high_quality, const Cancelamento *cancelamento) {
    const Audio x = ensure_stereo(loop);
    if (x.amostras < 2 || !(loop_beats > 0.0) || tempos.size() < 2 || por_batida < 1) {
        throw ErroDeEntrada("warp_loop_to_beat_times: loop ou batidas inválidos.");
    }
    const double sr = x.taxa;
    const double por_tique = static_cast<double>(x.amostras) / loop_beats / static_cast<double>(por_batida);  // amostras do loop por tique
    const auto tiques = static_cast<int64_t>(tempos.size()) - 1;
    const int64_t alvo = std::max<int64_t>(1, std::llround((tempos.back() - tempos.front()) * sr));
    const auto guarda = static_cast<int64_t>(std::llround(kStretchGuardSeconds * sr));
    const int64_t fonte = std::llround(por_tique * static_cast<double>(tiques));
    const int64_t n = fonte + 2 * guarda;

    // A guarda é o próprio loop dando a volta: o esticamento já chega assentado no primeiro ataque.
    Audio seg(2, n, sr);
    std::vector<double> speed(static_cast<std::size_t>(n));
    double saida_da_guarda = 0.0;
    for (int64_t i = 0; i < n; ++i) {
        const int64_t rel = i - guarda;
        const int64_t k = ((rel % x.amostras) + x.amostras) % x.amostras;
        seg.canal(0)[i] = x.canal(0)[k];
        seg.canal(1)[i] = x.canal(1)[k];
        const auto t = std::clamp<int64_t>(static_cast<int64_t>(std::floor(static_cast<double>(rel) / por_tique)), 0, tiques - 1);
        const double dur = (tempos[static_cast<std::size_t>(t) + 1] - tempos[static_cast<std::size_t>(t)]) * sr;
        speed[static_cast<std::size_t>(i)] = std::clamp(por_tique / std::max(dur, 1e-9), 0.5, 2.0);
        if (i < guarda) saida_da_guarda += 1.0 / speed[static_cast<std::size_t>(i)];
    }
    const Audio esticado = rubberband_variable(seg, speed, pitch_shift_semitones, high_quality, cancelamento, true);
    return take_samples(esticado, std::llround(saida_da_guarda), alvo);
}

std::pair<int64_t, double> estimate_alignment_lag(const Audio &reference,
                                                  const Audio &search,
                                                  int64_t max_lag,
                                                  double lowpass_hz) {
    if (max_lag <= 0) return {0, 0.0};
    auto r = mono_mix(reference);
    auto s = mono_mix(search);
    const auto m = static_cast<int64_t>(r.size());
    if (m < 32 || static_cast<int64_t>(s.size()) < m + 2 * max_lag) {
        return {0, 0.0};
    }
    s.resize(static_cast<std::size_t>(m + 2 * max_lag));

    const double sr = reference.taxa;
    const double lp = std::min(lowpass_hz, 0.45 * sr);
    const dsp::Sos sos = dsp::butter(4, {lp}, "lowpass", sr);
    r = dsp::sosfiltfilt(sos, r.data(), r.size());
    s = dsp::sosfiltfilt(sos, s.data(), s.size());

    // Correlação cruzada via FFT (equivalente a scipy.signal.correlate(s, r, mode="valid", method="fft"))
    const std::size_t fft_n = next_pow2(s.size() + r.size());
    dsp::FFTReal fft(fft_n);
    std::vector<float> s_pad(fft_n, 0.0f), r_pad(fft_n, 0.0f);
    for (std::size_t i = 0; i < s.size(); ++i) s_pad[i] = static_cast<float>(s[i]);
    for (std::size_t i = 0; i < r.size(); ++i) r_pad[i] = static_cast<float>(r[i]);

    std::vector<std::complex<float>> fs(fft_n / 2 + 1), fr(fft_n / 2 + 1), fp(fft_n / 2 + 1);
    fft.direta(s_pad.data(), fs.data());
    fft.direta(r_pad.data(), fr.data());
    for (std::size_t k = 0; k < fp.size(); ++k) {
        fp[k] = fs[k] * std::conj(fr[k]);
    }
    std::vector<float> corr(fft_n, 0.0f);
    fft.inversa(fp.data(), corr.data());

    std::vector<double> csum(s.size() + 1, 0.0);
    for (std::size_t i = 0; i < s.size(); ++i) csum[i + 1] = csum[i] + s[i] * s[i];
    double e_r = 0.0;
    for (double v : r) e_r += v * v;
    if (e_r <= 1e-12) return {0, 0.0};

    const int64_t n_valid = 2 * max_lag + 1;
    int64_t best_j = max_lag;
    double best_ncc = -1e9;
    for (int64_t j = 0; j < n_valid; ++j) {
        const double e_s = csum[static_cast<std::size_t>(j + m)] - csum[static_cast<std::size_t>(j)];
        const double ncc = static_cast<double>(corr[static_cast<std::size_t>(j)]) /
                           std::sqrt(std::max(e_s, 1e-12) * e_r);
        if (ncc > best_ncc) {
            best_ncc = ncc;
            best_j = j;
        }
    }
    return {best_j - max_lag, best_ncc};
}

std::pair<int64_t, double> refine_kick_phase(const Audio &audio_a,
                                             const Audio &audio_b,
                                             double max_shift_ms) {
    const double sr = audio_a.taxa;
    auto a = mono_mix(audio_a);
    auto b = mono_mix(audio_b);
    const std::size_t n = std::min(a.size(), b.size());
    if (n < static_cast<std::size_t>(sr * 0.5)) {
        return {0, 0.0};
    }
    a.resize(n);
    b.resize(n);

    const double lp_hz = std::min(150.0, 0.45 * sr);
    const dsp::Sos sos = dsp::butter(4, {lp_hz}, "lowpass", sr);
    const auto la = dsp::sosfilt(sos, a.data(), n);
    const auto lb = dsp::sosfilt(sos, b.data(), n);

    const auto hop = std::max<std::size_t>(1, static_cast<std::size_t>(std::llround(sr * 0.002)));
    const std::size_t n_frames = n / hop;
    if (n_frames < 20) return {0, 0.0};

    std::vector<double> ea(n_frames), eb(n_frames);
    for (std::size_t f = 0; f < n_frames; ++f) {
        double sa = 0.0, sb = 0.0;
        const std::size_t base = f * hop;
        for (std::size_t k = 0; k < hop; ++k) {
            sa += la[base + k] * la[base + k];
            sb += lb[base + k] * lb[base + k];
        }
        ea[f] = std::sqrt(sa / static_cast<double>(hop));
        eb[f] = std::sqrt(sb / static_cast<double>(hop));
    }

    std::vector<double> oa(n_frames, 0.0), ob(n_frames, 0.0);
    double na = 0.0, nb = 0.0;
    for (std::size_t f = 1; f < n_frames; ++f) {
        oa[f] = std::max(0.0, ea[f] - ea[f - 1]);
        ob[f] = std::max(0.0, eb[f] - eb[f - 1]);
        na += oa[f] * oa[f];
        nb += ob[f] * ob[f];
    }
    const double norm = std::sqrt(na) * std::sqrt(nb);
    if (norm < 1e-8) return {0, 0.0};

    const auto max_lag_frames = std::max<int64_t>(
        1, static_cast<int64_t>(std::llround((max_shift_ms * 1e-3 * sr) / static_cast<double>(hop))));
    std::vector<double> scores;
    scores.reserve(static_cast<std::size_t>(2 * max_lag_frames + 1));

    int64_t best_lag = 0;
    double best_score = -1.0;
    for (int64_t lag = -max_lag_frames; lag <= max_lag_frames; ++lag) {
        double dot = 0.0;
        if (lag >= 0) {
            const auto l = static_cast<std::size_t>(lag);
            if (l < n_frames) {
                for (std::size_t i = 0; i < n_frames - l; ++i) {
                    dot += oa[i + l] * ob[i];
                }
            }
        } else {
            const auto k = static_cast<std::size_t>(-lag);
            if (k < n_frames) {
                for (std::size_t i = 0; i < n_frames - k; ++i) {
                    dot += oa[i] * ob[i + k];
                }
            }
        }
        const double sc = dot / norm;
        scores.push_back(sc);
        if (sc > best_score) {
            best_score = sc;
            best_lag = lag;
        }
    }

    const double med_score = mediana(scores);
    const double confidence = std::clamp((best_score - med_score) / (best_score + 1e-8), 0.0, 1.0);
    if (best_score < 0.12 || confidence < 0.25) {
        return {0, confidence};
    }
    return {best_lag * static_cast<int64_t>(hop), confidence};
}

}  // namespace remix::automix
