#include "automix/set_render.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "automix/crossover.hpp"
#include "automix/curvas.hpp"
#include "automix/stretch.hpp"
#include "automix/svf.hpp"
#include "comum/erros.hpp"
#include "efeitos/efeitos.hpp"
#include "metricas/lufs.hpp"
#include "render/master.hpp"
#include "render/mix.hpp"
#include "metricas/v2/loudness.hpp"

namespace remix::automix {

using json = nlohmann::json;

namespace {

constexpr double kPi = 3.14159265358979323846;

void verificar(const Cancelamento *c) {
    if (c) c->verificar();
}

Audio slice_clamped(const Audio &audio, int64_t start, int64_t end) {
    const Audio x = ensure_stereo(audio);
    const int64_t s0 = std::clamp<int64_t>(start, 0, x.amostras);
    const int64_t s1 = std::max(s0, std::min<int64_t>(x.amostras, end));
    return take_samples(x, s0, s1 - s0);
}

Audio apply_gain(const Audio &audio, float gain) {
    if (std::fabs(gain - 1.0f) < 1e-6f) return audio;
    Audio out = ensure_stereo(audio);
    for (int32_t c = 0; c < 2; ++c) {
        float *p = out.canal(c);
        for (int64_t i = 0; i < out.amostras; ++i) p[i] *= gain;
    }
    return out;
}

std::vector<float> interpolate_curve(const std::vector<double> &curve, int64_t length) {
    if (length <= 0) return {};
    const auto env = reamostrar_curva(curve, static_cast<std::size_t>(length), 1.0);
    return std::vector<float>(env.begin(), env.end());
}

Audio apply_envelope(const Audio &audio, const std::vector<double> &curve) {
    if (curve.empty()) return audio;
    Audio out = ensure_stereo(audio);
    const auto env = interpolate_curve(curve, out.amostras);
    for (int32_t c = 0; c < 2; ++c) {
        float *p = out.canal(c);
        for (int64_t i = 0; i < out.amostras; ++i) p[i] *= env[static_cast<std::size_t>(i)];
    }
    return out;
}

bool any_off_unity(const std::vector<double> &v) {
    return std::any_of(v.begin(), v.end(), [](double x) { return std::fabs(x - 1.0) > 1e-3; });
}

Audio apply_deck_strip(const Audio &audio, const std::vector<double> &gain, const std::vector<double> &eq_low,
                       const std::vector<double> &eq_mid, const std::vector<double> &eq_high,
                       const std::vector<double> &filter_knob, double low_hz, double high_hz) {
    Audio cur = ensure_stereo(audio);
    if (any_off_unity(eq_low) || any_off_unity(eq_mid) || any_off_unity(eq_high)) {
        auto f = [](const std::vector<double> &v) { return std::vector<float>(v.begin(), v.end()); };
        cur = apply_3band_eq(cur, f(eq_low), f(eq_mid), f(eq_high), low_hz, high_hz);
    }
    if (std::any_of(filter_knob.begin(), filter_knob.end(), [](double x) { return std::fabs(x) > 1e-3; })) {
        cur = dj_color_filter(cur, filter_knob);
    }
    return apply_envelope(cur, gain);
}

void mix_into(std::vector<float> &dst_l, std::vector<float> &dst_r, const Audio &src, int64_t offset, int64_t crossfade) {
    const auto dst_n = static_cast<int64_t>(dst_l.size());
    if (src.amostras <= 0 || offset >= dst_n) return;
    const float *sl = src.canal(0);
    const float *sr = src.canais > 1 ? src.canal(1) : src.canal(0);
    const int64_t n = std::min<int64_t>(src.amostras, dst_n - std::max<int64_t>(0, offset));
    const int64_t start_i = offset < 0 ? -offset : 0;
    const int64_t fade = std::min<int64_t>(crossfade, n / 2);
    for (int64_t i = start_i; i < n; ++i) {
        const int64_t d = offset + i;
        if (d < 0 || d >= dst_n) continue;
        float w = 1.0f;
        if (fade > 1) {
            if (i < fade) w = static_cast<float>(i) / static_cast<float>(fade - 1);
            else if (i >= n - fade) w = static_cast<float>(n - 1 - i) / static_cast<float>(fade - 1);
        }
        dst_l[static_cast<std::size_t>(d)] += sl[i] * w;
        dst_r[static_cast<std::size_t>(d)] += sr[i] * w;
    }
}

// vocal_duck_a / vocal_bridge_a / vocal_mashup_a: recombina o deck a partir do vocal e do instrumental.
Audio blend_stems(const Audio &full, const DeckStems &stems, const std::string &mode, bool outgoing, double swap_fraction) {
    if (mode == "none" || !stems.vocals || !stems.instrumental) return full;
    const int64_t n = full.amostras;
    const Audio v = fit_length(*stems.vocals, n);
    const Audio inst = fit_length(*stems.instrumental, n);
    const int64_t swap_idx = std::max<int64_t>(1, std::min<int64_t>(n - 1, static_cast<int64_t>(static_cast<double>(n) * swap_fraction)));
    const int64_t fade = std::max<int64_t>(64, std::min<int64_t>(n / 8, static_cast<int64_t>(full.taxa * 0.15)));
    auto smooth = [&](int64_t x) {
        const double u = std::min(1.0, std::max(0.0, static_cast<double>(x - (swap_idx - fade / 2)) / static_cast<double>(fade)));
        return static_cast<float>(0.5 * (1.0 - std::cos(kPi * u)));
    };
    Audio out(2, n, full.taxa);
    for (int32_t c = 0; c < 2; ++c) {
        const float *vs = v.canal(c);
        const float *is = inst.canal(c);
        float *o = out.canal(c);
        for (int64_t i = 0; i < n; ++i) {
            const float s = smooth(i);
            if (mode == "vocal_duck_a") {
                const float vg = outgoing ? (1.0f - 0.85f * s) : s;
                o[i] = is[i] + vs[i] * vg;
            } else if (mode == "vocal_bridge_a") {
                o[i] = outgoing ? is[i] * (1.0f - s) + vs[i] * (1.0f - 0.35f * s) : is[i] + vs[i] * s;
            } else if (mode == "vocal_mashup_a") {
                o[i] = outgoing ? vs[i] : is[i];
            } else {
                o[i] = is[i] + vs[i];
            }
        }
    }
    return out;
}

float calibrate_gain(const TrackPlan &entry, double target_lufs) {
    const double delta = std::isfinite(entry.lufs) ? (target_lufs - entry.lufs) : 0.0;
    const double total_db = std::min(12.0, std::max(-18.0, delta + entry.gain_db));
    return static_cast<float>(std::pow(10.0, total_db / 20.0));
}

AutomationCurvesPlan equal_power_curves(int points) {
    AutomationCurvesPlan c;
    for (int i = 0; i < points; ++i) {
        const double u = static_cast<double>(i) / static_cast<double>(std::max(1, points - 1));
        c.gain_a.push_back(std::cos(0.5 * kPi * u));
        c.gain_b.push_back(std::sin(0.5 * kPi * u));
    }
    const std::vector<double> ones(static_cast<std::size_t>(points), 1.0), zeros(static_cast<std::size_t>(points), 0.0);
    c.eq_a_low = c.eq_a_mid = c.eq_a_high = ones;
    c.eq_b_low = c.eq_b_mid = c.eq_b_high = ones;
    c.filter_a_knob = c.filter_b_knob = zeros;
    return c;
}

struct WindowAudio {
    Audio audio;
    double kick_offset_ms = 0.0;
    double kick_confidence = 0.0;
};

WindowAudio render_window(const TransitionWindow &window, const TransitionPlan &spec, const TrackPlan &entry_a,
                          const TrackPlan &entry_b, const Audio &audio_a, const Audio &audio_b, const BeatGrid &grid_a,
                          const BeatGrid &grid_b, const DeckStems &stems_a, const DeckStems &stems_b, const MasterPlan &master,
                          bool high_quality, const Cancelamento *cancelamento, bool alinhar) {
    verificar(cancelamento);
    const double sr = audio_a.taxa;
    const int64_t target = std::max<int64_t>(1, std::llround(window.duration_s() * sr));

    // 1. Os dois decks seguem a mesma rampa de andamento.
    Audio deck_a = warp_to_tempo_ramp(audio_a, grid_a, window.a_start_beat, window.ramp, entry_a.pitch_shift_semitones,
                                      high_quality, 0, 0, cancelamento, alinhar);
    deck_a = apply_gain(fit_length(deck_a, target), calibrate_gain(entry_a, master.target_lufs));

    TempoRamp ramp_b;
    const double scale = std::max(1e-6, window.tempo_scale);
    ramp_b.bpm_start = window.ramp.bpm_start / scale;
    ramp_b.bpm_end = window.ramp.bpm_end / scale;
    ramp_b.beats = window.ramp.beats / scale;
    ramp_b.curve = window.ramp.curve;
    ramp_b.validate();
    Audio deck_b = warp_to_tempo_ramp(audio_b, grid_b, window.b_start_beat, ramp_b, entry_b.pitch_shift_semitones,
                                      high_quality, 0, 0, cancelamento, alinhar);
    deck_b = apply_gain(fit_length(deck_b, target), calibrate_gain(entry_b, master.target_lufs));

    // 2. Stems opcionais.
    const double swap_frac = static_cast<double>(spec.swap_beat.value_or(std::max(1, spec.beats / 2))) /
                             static_cast<double>(std::max(1, spec.beats));
    if (spec.use_stems && spec.stem_mode != "none") {
        if (stems_a.vocals && stems_a.instrumental) deck_a = blend_stems(deck_a, stems_a, spec.stem_mode, true, swap_frac);
        if (stems_b.vocals && stems_b.instrumental) deck_b = blend_stems(deck_b, stems_b, spec.stem_mode, false, swap_frac);
    }

    // 3. Alinhamento fino do kick (< 150 Hz).
    WindowAudio res;
    const auto [shift, conf] = refine_kick_phase(deck_a, deck_b, 30.0);
    res.kick_offset_ms = (static_cast<double>(shift) / deck_a.taxa) * 1000.0;
    res.kick_confidence = conf;
    if (conf >= 0.45 && shift != 0 && std::llabs(shift) < target / 4) deck_b = shift_audio(deck_b, shift);

    // 4. Efeitos de saída (A) e de entrada (B).
    const double avg_bpm = 0.5 * (window.ramp.bpm_start + window.ramp.bpm_end);
    if (spec.fx_out) deck_a = apply_effect_clip(deck_a, avg_bpm, *spec.fx_out, false);
    if (spec.fx_in) deck_b = apply_effect_clip(deck_b, avg_bpm, *spec.fx_in, false);

    // 5. Channel strip: EQ 3 bandas LR4, filtro de cor e faders.
    const AutomationCurvesPlan c = spec.curves ? *spec.curves : equal_power_curves(33);
    deck_a = apply_deck_strip(deck_a, c.gain_a, c.eq_a_low, c.eq_a_mid, c.eq_a_high, c.filter_a_knob, master.crossover_low_hz,
                              master.crossover_high_hz);
    deck_b = apply_deck_strip(deck_b, c.gain_b, c.eq_b_low, c.eq_b_mid, c.eq_b_high, c.filter_b_knob, master.crossover_low_hz,
                              master.crossover_high_hz);

    // 6. Soma estéreo.
    res.audio = Audio(2, target, sr);
    for (int32_t ch = 0; ch < 2; ++ch) {
        float *o = res.audio.canal(ch);
        const float *a = deck_a.canal(ch);
        const float *b = deck_b.canal(ch);
        for (int64_t i = 0; i < target; ++i) o[i] = a[i] + b[i];
    }
    return res;
}

// Os mesmos cortes do remix (render/renderizador.cpp): o loop não disputa o grave dos decks.
double layer_highpass_hz(const std::string &role) {
    if (role == "percussao") return 220.0;
    if (role == "bateria" || role == "baixo") return 30.0;
    if (role == "textura") return 180.0;
    return 200.0;
}

// O loop de uma camada na grade do set, do começo ao fim da camada, com ganho e fades. `inicio_s` sai na mesma régua da janela.
// Dentro da janela ele segue a rampa de andamento; fora, as batidas reais do deck que toca sozinho.
Audio render_layer(const LoopLayerPlan &layer, const LoopSource &fonte, const TransitionWindow &win, const BeatGrid &grid_a, const BeatGrid &grid_b,
                   double b_resume_s, double target_lufs, bool high_quality, const Cancelamento *cancelamento, double &inicio_s) {
    verificar(cancelamento);
    constexpr int32_t kPorBatida = 4;
    const double beats = win.ramp.beats;
    const double a0 = grid_a.time(win.a_start_beat);
    const double b_resume_beat = grid_b.beat(b_resume_s);
    auto tempo = [&](double b) {
        if (b < 0.0) return win.start_s + grid_a.time(win.a_start_beat + b) - a0;
        if (b > beats) return win.end_s + grid_b.time(b_resume_beat + (b - beats) / win.tempo_scale) - b_resume_s;
        return win.start_s + win.ramp.time(b);
    };
    std::vector<double> tempos;
    for (int32_t k = 0; k <= layer.beats * kPorBatida; ++k) {
        tempos.push_back(tempo(static_cast<double>(layer.start_beat) + static_cast<double>(k) / kPorBatida));
    }
    inicio_s = tempos.front();

    Audio out = warp_loop_to_beat_times(*fonte.audio, 4.0 * fonte.bars, tempos, kPorBatida, layer.semitones, high_quality, cancelamento);
    out = filtroPassaAltaDeQuartaOrdem(out, layer_highpass_hz(layer.role), static_cast<int>(std::llround(out.taxa)));
    // 8 dB abaixo do alvo dos decks; `gain_db` parte daí.
    const auto lufs = lufs_integrado(out);
    const double base_db = lufs.has_value() && std::isfinite(*lufs) ? std::clamp(target_lufs - 8.0 - *lufs, -24.0, 18.0) : -8.0;
    const float ganho = static_cast<float>(std::pow(10.0, (base_db + layer.gain_db) / 20.0));

    const int64_t n = out.amostras;
    auto amostras_ate = [&](int32_t batida) {
        return std::llround((tempos[static_cast<std::size_t>(std::clamp(batida, 0, layer.beats)) * kPorBatida] - inicio_s) * out.taxa);
    };
    const int64_t minimo = std::min<int64_t>(n / 2, std::llround(0.005 * out.taxa));
    const int64_t entra = std::max<int64_t>(minimo, amostras_ate(layer.fade_in_beats));
    const int64_t sai = std::max<int64_t>(minimo, n - amostras_ate(layer.beats - layer.fade_out_beats));
    for (int64_t i = 0; i < n; ++i) {
        double g = 1.0;
        if (i < entra) g = std::sin(0.5 * kPi * static_cast<double>(i) / static_cast<double>(std::max<int64_t>(1, entra)));
        if (n - 1 - i < sai) g *= std::sin(0.5 * kPi * static_cast<double>(n - 1 - i) / static_cast<double>(std::max<int64_t>(1, sai)));
        const float f = ganho * static_cast<float>(g);
        out.canal(0)[i] *= f;
        out.canal(1)[i] *= f;
    }
    return out;
}

const LoopSource *find_loop(const std::vector<LoopSource> &loops, const std::string &id) {
    for (const auto &l : loops) {
        if (l.id == id && l.audio && l.audio->amostras >= 2 && l.bars > 0) return &l;
    }
    return nullptr;
}

// A transição toca algum loop: aí os decks saem alinhados à grade, junto com ele.
bool has_layer(const MixPlanData &plan, const std::vector<LoopSource> &loops, int32_t index) {
    return std::any_of(plan.layers.begin(), plan.layers.end(),
                       [&](const LoopLayerPlan &l) { return l.transition == index && find_loop(loops, l.sound_id) != nullptr; });
}

void add_at(float *dst_l, float *dst_r, int64_t dst_n, const Audio &src, int64_t offset) {
    const int64_t i0 = std::max<int64_t>(0, -offset);
    const int64_t i1 = std::min<int64_t>(src.amostras, dst_n - offset);
    for (int64_t i = i0; i < i1; ++i) {
        dst_l[offset + i] += src.canal(0)[i];
        dst_r[offset + i] += src.canal(1)[i];
    }
}

}  // namespace

MasterResult master_set(const Audio &entrada, double target_lufs, double true_peak_db, double fade_in_s, double fade_out_s,
                        double max_gain_db) {
    Audio out = ensure_stereo(entrada);
    const int64_t n = out.amostras;
    const double sr = out.taxa;
    const int64_t fi = std::min<int64_t>(std::llround(std::max(0.0, fade_in_s) * sr), n / 8);
    const int64_t fo = std::min<int64_t>(std::llround(std::max(0.0, fade_out_s) * sr), n / 6);
    if (fi > 1) {
        for (int64_t i = 0; i < fi; ++i) {
            const float g = static_cast<float>(static_cast<double>(i) / static_cast<double>(fi - 1));
            out.canal(0)[i] *= g;
            out.canal(1)[i] *= g;
        }
    }
    if (fo > 1) {
        for (int64_t i = 0; i < fo; ++i) {
            const double u = static_cast<double>(i) / static_cast<double>(fo - 1);
            const float g = static_cast<float>(std::cos(0.5 * kPi * u));
            out.canal(0)[n - fo + i] *= g;
            out.canal(1)[n - fo + i] *= g;
        }
    }
    const auto lufs_in = lufs_integrado(out);
    if (lufs_in.has_value() && std::isfinite(*lufs_in) && *lufs_in > -65.0) {
        const double gain_db = std::clamp(target_lufs - *lufs_in, -std::max(0.0, max_gain_db), std::max(0.0, max_gain_db));
        if (std::fabs(gain_db) > 1e-4) {
            master::multiplicar(out, master::ganhoLinear(gain_db));
        }
    }
    if (n >= 16) {
        out = master::limitar(out, nullptr, static_cast<float>(true_peak_db));
        const double tp_check = v2::emDb(v2::truePeak(out, 0, n)).value_or(-120.0);
        if (std::isfinite(tp_check) && tp_check > true_peak_db + 0.05) {
            master::multiplicar(out, master::ganhoLinear(true_peak_db - tp_check));
        }
    }
    MasterResult res;
    const auto lufs_final = lufs_integrado(out);
    res.lufs = lufs_final.has_value() && std::isfinite(*lufs_final) ? *lufs_final : -70.0;
    double tp = n > 0 ? v2::emDb(v2::truePeak(out, 0, n)).value_or(-120.0) : -120.0;
    res.true_peak_db = std::isfinite(tp) ? tp : -120.0;
    res.audio = std::move(out);
    return res;
}

RenderResult render_transition(const MixPlanData &plan, int32_t index, const Audio &audio_a, const Audio &audio_b,
                               const BeatGrid &grid_a, const BeatGrid &grid_b, const DeckStems &stems_a,
                               const DeckStems &stems_b, bool high_quality, const Cancelamento *cancelamento,
                               const std::vector<LoopSource> &loops) {
    if (index < 0 || static_cast<std::size_t>(index) >= plan.transitions.size()) {
        throw ErroDeEntrada("índice de transição inválido: " + std::to_string(index));
    }
    const auto &ea = plan.tracks[static_cast<std::size_t>(index)];
    const auto &eb = plan.tracks[static_cast<std::size_t>(index) + 1];
    const auto &tr = plan.transitions[static_cast<std::size_t>(index)];
    const double a_start = static_cast<double>(ea.cue_out - tr.beats);
    const double b_start = static_cast<double>(eb.cue_in);
    double scale = tempo_scale_for(grid_a.local_bpm(a_start), grid_b.local_bpm(b_start));
    if (scale == 0.5 && (grid_b.size() < 4 || b_start + 2.0 * static_cast<double>(tr.beats) > static_cast<double>(eb.cue_out) + 1e-6)) {
        scale = 1.0;
    }
    TempoRamp ramp;
    ramp.bpm_start = grid_a.local_bpm(a_start);
    ramp.bpm_end = grid_b.local_bpm(b_start + std::max(0.0, static_cast<double>(tr.beats) / scale - 1e-6)) * scale;
    ramp.beats = static_cast<double>(tr.beats);
    ramp.curve = tr.tempo_ramp;
    ramp.validate();

    TransitionWindow win;
    win.index = index;
    win.start_s = 0.0;
    win.end_s = ramp.duration();
    win.ramp = ramp;
    win.a_start_beat = a_start;
    win.b_start_beat = b_start;
    win.tempo_scale = scale;
    if (tr.swap_beat) win.swap_s = ramp.time(static_cast<double>(*tr.swap_beat));

    auto raw = render_window(win, tr, ea, eb, audio_a, audio_b, grid_a, grid_b, stems_a, stems_b, plan.master, high_quality,
                             cancelamento, has_layer(plan, loops, index));
    for (const auto &layer : plan.layers) {
        const LoopSource *fonte = layer.transition == index ? find_loop(loops, layer.sound_id) : nullptr;
        if (!fonte) continue;
        double inicio_s = 0.0;
        const double b_resume_s = grid_b.time(b_start + static_cast<double>(tr.beats) / scale);
        const Audio camada = render_layer(layer, *fonte, win, grid_a, grid_b, b_resume_s, plan.master.target_lufs, high_quality, cancelamento, inicio_s);
        add_at(raw.audio.canal(0), raw.audio.canal(1), raw.audio.amostras, camada, std::llround(inicio_s * raw.audio.taxa));
    }
    auto mastered = master_set(raw.audio, plan.master.target_lufs, plan.master.true_peak_db, 0.01, 0.02);
    RenderResult res;
    res.waveform = compute_waveform_rgb(mastered.audio, 240);
    res.lufs = mastered.lufs;
    res.true_peak_db = mastered.true_peak_db;
    res.kick_offset_ms = raw.kick_offset_ms;
    res.kick_confidence = raw.kick_confidence;
    res.audio = std::move(mastered.audio);
    return res;
}

RenderResult render_set(const MixPlanData &plan, const std::vector<const Audio *> &audios, const std::vector<BeatGrid> &grids,
                        const std::vector<DeckStems> &stems, bool high_quality, const Cancelamento *cancelamento,
                        const ProgressFn &progresso, const std::vector<LoopSource> &loops) {
    if (audios.size() != plan.tracks.size() || grids.size() != plan.tracks.size()) {
        throw ErroDeEntrada("esperadas " + std::to_string(plan.tracks.size()) + " grades de batida, recebidas " +
                            std::to_string(std::min(audios.size(), grids.size())));
    }
    auto informar = [&](double f, const std::string &s) {
        if (progresso) progresso(f, s);
    };
    auto stems_de = [&](std::size_t i) { return i < stems.size() ? stems[i] : DeckStems{}; };

    const double sr = static_cast<double>(plan.master.sample_rate);
    RenderResult res;
    res.timeline = compile_timeline(plan, grids, plan.master.sample_rate);
    const auto total_samples = std::max<int64_t>(1, std::llround(res.timeline.duration_s * sr));
    std::vector<float> master_l(static_cast<std::size_t>(total_samples), 0.0f), master_r(static_cast<std::size_t>(total_samples), 0.0f);

    const double total_steps = static_cast<double>(std::max<std::size_t>(1, res.timeline.decks.size() + res.timeline.windows.size()));
    double done = 0.0;

    // 1. Trechos solo de cada deck.
    for (const auto &deck : res.timeline.decks) {
        verificar(cancelamento);
        const auto &entry = plan.tracks[static_cast<std::size_t>(deck.track_index)];
        const Audio &src = *audios[static_cast<std::size_t>(deck.track_index)];
        const float gain = calibrate_gain(entry, plan.master.target_lufs);
        for (const auto &seg : deck.segments) {
            if (seg.kind != SegmentKind::raw && seg.kind != SegmentKind::loop) continue;
            const int64_t s0 = std::max<int64_t>(0, std::llround(seg.src_start_s * sr));
            const int64_t s1 = std::max<int64_t>(s0, std::llround(seg.src_end_s * sr));
            Audio clip = slice_clamped(src, s0, s1);
            if (seg.kind == SegmentKind::loop && seg.loop) {
                const auto &grid = grids[static_cast<std::size_t>(deck.track_index)];
                clip = render_loop_clip(clip, grid.local_bpm(seg.loop->at_beat), *seg.loop);
            }
            clip = apply_gain(clip, gain);
            mix_into(master_l, master_r, clip, std::max<int64_t>(0, std::llround(seg.out_start_s * sr)), 256);
        }
        done += 1.0;
        informar(done / total_steps * 0.9, "Deck " + entry.id + " renderizado");
    }

    // 2. Janelas de transição.
    for (const auto &win : res.timeline.windows) {
        verificar(cancelamento);
        const auto i = static_cast<std::size_t>(win.index);
        auto tr = render_window(win, plan.transitions[i], plan.tracks[i], plan.tracks[i + 1], *audios[i], *audios[i + 1],
                                grids[i], grids[i + 1], stems_de(i), stems_de(i + 1), plan.master, high_quality, cancelamento,
                                has_layer(plan, loops, static_cast<int32_t>(i)));
        mix_into(master_l, master_r, tr.audio, std::max<int64_t>(0, std::llround(win.start_s * sr)), 128);
        done += 1.0;
        informar(done / total_steps * 0.9, "Transição #" + std::to_string(i + 1) + " renderizada");
    }

    // 3. Loops do Catálogo por cima das transições.
    for (const auto &layer : plan.layers) {
        const LoopSource *fonte = find_loop(loops, layer.sound_id);
        if (!fonte) continue;
        const auto i = static_cast<std::size_t>(layer.transition);
        const auto &win = res.timeline.windows[i];
        // onde a faixa que entra retoma depois da janela (antes do fim dela, se a transição repete um loop de B)
        const auto &segs = res.timeline.decks[i + 1].segments;
        const double b_resume_s = segs.front().src_end_s;
        double inicio_s = 0.0;
        const Audio camada = render_layer(layer, *fonte, win, grids[i], grids[i + 1], b_resume_s, plan.master.target_lufs, high_quality, cancelamento,
                                          inicio_s);
        add_at(master_l.data(), master_r.data(), total_samples, camada, std::llround(inicio_s * sr));
    }

    // 4. Master EBU R128 + limitador True-Peak.
    informar(0.92, "Masterizando set…");
    Audio mix(2, total_samples, sr);
    std::memcpy(mix.canal(0), master_l.data(), master_l.size() * sizeof(float));
    std::memcpy(mix.canal(1), master_r.data(), master_r.size() * sizeof(float));
    auto mastered = master_set(mix, plan.master.target_lufs, plan.master.true_peak_db, 0.03, 1.2);
    res.waveform = compute_waveform_rgb(mastered.audio, 420);
    res.lufs = mastered.lufs;
    res.true_peak_db = mastered.true_peak_db;
    res.audio = std::move(mastered.audio);
    informar(1.0, "Render concluído");
    return res;
}

json waveform_to_json(const WaveformRGB &wf) {
    return {{"amp", wf.amp}, {"low", wf.low}, {"mid", wf.mid}, {"high", wf.high}, {"rms", wf.rms}};
}

}  // namespace remix::automix
