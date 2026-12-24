#include "automix/timeline.hpp"

#include <algorithm>
#include <cmath>

#include "comum/erros.hpp"

namespace remix::automix {

using json = nlohmann::json;

namespace {

constexpr double kEps = 1e-6;

std::vector<double> curva(const json &j, const char *chave) {
    auto it = j.find(chave);
    if (it == j.end() || !it->is_array()) throw ErroDeEntrada(std::string("curvas: falta a lista '") + chave + "'.");
    return it->get<std::vector<double>>();
}

LoopSpec parse_loop(const json &j) {
    LoopSpec l;
    l.at_beat = j.at("at_beat").get<double>();
    l.length_beats = j.at("length_beats").get<double>();
    l.repeats = j.value("repeats", 2);
    if (l.at_beat < 0.0 || !(l.length_beats > 0.0) || l.repeats < 2) {
        throw ErroDeEntrada("loop inválido: confira a batida inicial, a duração e o número de repetições.");
    }
    l.mode = j.value("mode", std::string("repeat"));
    l.role = j.value("role", std::string("solo_hook"));
    l.params = j.contains("params") && j["params"].is_object() ? j["params"] : json::object();
    return l;
}

json loop_to_json(const LoopSpec &l) {
    return {{"at_beat", l.at_beat}, {"length_beats", l.length_beats}, {"repeats", l.repeats},
            {"mode", l.mode},       {"role", l.role},                 {"params", l.params}};
}

EffectSpec parse_effect(const json &j) {
    EffectSpec e;
    e.kind = j.at("kind").get<std::string>();
    e.at_beat = j.value("at_beat", 0.0);
    e.duration_beats = j.value("duration_beats", 4.0);
    e.params = j.contains("params") && j["params"].is_object() ? j["params"] : json::object();
    return e;
}

double loop_b_extra(const TransitionPlan &tr, double scale) {
    if (!tr.loop_b) return 0.0;
    const double extra = static_cast<double>(tr.loop_b->repeats - 1) * tr.loop_b->length_beats;
    const double span_b = static_cast<double>(tr.beats) / scale;
    const double max_extra = std::max(0.0, span_b - tr.loop_b->length_beats);
    return std::min(extra, max_extra);
}

std::vector<BeatCut> active_cuts(std::vector<BeatCut> cuts, double lo, double hi) {
    std::stable_sort(cuts.begin(), cuts.end(), [](const BeatCut &a, const BeatCut &b) { return a.start_beat < b.start_beat; });
    std::vector<BeatCut> out;
    for (const auto &c : cuts) {
        if (static_cast<double>(c.start_beat) > lo + 0.5 && static_cast<double>(c.end_beat) < hi - 0.5) out.push_back(c);
    }
    return out;
}

double span_with_loops(const BeatGrid &grid, double b0, double b1, const std::vector<LoopSpec> &loops, double out_t,
                       std::vector<DeckSegment> &segs) {
    double cur_b = b0;
    double cur_t = out_t;
    std::vector<LoopSpec> valid;
    for (const auto &l : loops) {
        if (l.at_beat >= b0 - kEps && l.at_beat + l.length_beats <= b1 + kEps) valid.push_back(l);
    }
    std::stable_sort(valid.begin(), valid.end(), [](const LoopSpec &a, const LoopSpec &b) { return a.at_beat < b.at_beat; });
    for (const auto &lp : valid) {
        if (lp.at_beat < cur_b - kEps) continue;
        if (lp.at_beat > cur_b + kEps) {
            const double s0 = grid.time(cur_b);
            const double s1 = grid.time(lp.at_beat);
            const double dur = std::max(0.0, s1 - s0);
            segs.push_back({SegmentKind::raw, s0, s1, cur_t, cur_t + dur, std::nullopt, std::nullopt});
            cur_t += dur;
        }
        const double ls0 = grid.time(lp.at_beat);
        const double ls1 = grid.time(lp.at_beat + lp.length_beats);
        const double ldur = std::max(0.0, ls1 - ls0) * static_cast<double>(lp.repeats);
        segs.push_back({SegmentKind::loop, ls0, ls1, cur_t, cur_t + ldur, std::nullopt, lp});
        cur_t += ldur;
        cur_b = lp.at_beat + lp.length_beats;
    }
    if (b1 > cur_b + kEps) {
        const double s0 = grid.time(cur_b);
        const double s1 = grid.time(b1);
        const double dur = std::max(0.0, s1 - s0);
        segs.push_back({SegmentKind::raw, s0, s1, cur_t, cur_t + dur, std::nullopt, std::nullopt});
        cur_t += dur;
    }
    return cur_t;
}

std::vector<DeckSegment> solo_segments(const TrackPlan &entry, const BeatGrid &grid, double solo_start, double solo_end,
                                       double out_start) {
    std::vector<DeckSegment> out;
    if (!(solo_end > solo_start + 1e-9)) return out;
    std::vector<std::pair<double, double>> spans;
    double cur_b = solo_start;
    for (const auto &c : active_cuts(entry.cuts, solo_start, solo_end)) {
        if (static_cast<double>(c.start_beat) > cur_b + kEps) spans.emplace_back(cur_b, static_cast<double>(c.start_beat));
        cur_b = std::max(cur_b, static_cast<double>(c.end_beat));
    }
    if (solo_end > cur_b + kEps) spans.emplace_back(cur_b, solo_end);

    double cur_t = out_start;
    for (std::size_t idx = 0; idx < spans.size(); ++idx) {
        const auto [b0, b1] = spans[idx];
        if (idx > 0 && !out.empty()) {
            out.push_back({SegmentKind::cut, out.back().src_end_s, grid.time(b0), cur_t, cur_t, std::nullopt, std::nullopt});
        }
        cur_t = span_with_loops(grid, b0, b1, entry.loops, cur_t, out);
    }
    return out;
}

}  // namespace

double tempo_scale_for(double bpm_a, double bpm_b) {
    if (!(bpm_a > 0.0) || !(bpm_b > 0.0)) return 1.0;
    const double ratio = bpm_b / bpm_a;
    if (ratio > 1.45) return 0.5;
    if (ratio < 0.68) return 2.0;
    return 1.0;
}

MixPlanData parse_mix_plan(const json &j) {
    MixPlanData plan;
    if (!j.is_object() || !j.contains("tracks") || !j["tracks"].is_array()) throw ErroDeEntrada("plano: falta 'tracks'.");
    for (const auto &tj : j["tracks"]) {
        TrackPlan t;
        t.id = tj.at("id").get<std::string>();
        t.lufs = tj.value("lufs", -14.0);
        t.gain_db = tj.value("gain_db", 0.0);
        t.cue_in = tj.at("cue_in").get<int32_t>();
        t.cue_out = tj.at("cue_out").get<int32_t>();
        t.pitch_shift_semitones = tj.value("pitch_shift_semitones", 0);
        if (tj.contains("fx") && tj["fx"].is_array()) {
            for (const auto &fx : tj["fx"]) t.fx.push_back(parse_effect(fx));
        }
        if (tj.contains("loops") && tj["loops"].is_array()) {
            for (const auto &lj : tj["loops"]) t.loops.push_back(parse_loop(lj));
        }
        if (tj.contains("cuts") && tj["cuts"].is_array()) {
            for (const auto &cj : tj["cuts"]) t.cuts.push_back({cj.at("start_beat").get<int32_t>(), cj.at("end_beat").get<int32_t>()});
        }
        plan.tracks.push_back(std::move(t));
    }
    if (j.contains("transitions") && j["transitions"].is_array()) {
        for (const auto &rj : j["transitions"]) {
            TransitionPlan t;
            t.beats = rj.at("beats").get<int32_t>();
            t.tempo_ramp = parse_ramp_curve(rj.value("tempo_ramp", std::string("s_curve")));
            t.use_stems = rj.value("use_stems", false);
            t.stem_mode = rj.value("stem_mode", std::string("none"));
            if (rj.contains("fx_out") && rj["fx_out"].is_object()) t.fx_out = parse_effect(rj["fx_out"]);
            if (rj.contains("fx_in") && rj["fx_in"].is_object()) t.fx_in = parse_effect(rj["fx_in"]);
            if (rj.contains("loop_a") && rj["loop_a"].is_object()) t.loop_a = parse_loop(rj["loop_a"]);
            if (rj.contains("loop_b") && rj["loop_b"].is_object()) t.loop_b = parse_loop(rj["loop_b"]);
            if (rj.contains("swap_beat") && rj["swap_beat"].is_number()) t.swap_beat = rj["swap_beat"].get<int32_t>();
            if (rj.contains("curves") && rj["curves"].is_object()) {
                const auto &cj = rj["curves"];
                AutomationCurvesPlan c;
                c.gain_a = curva(cj, "gain_a");
                c.gain_b = curva(cj, "gain_b");
                c.eq_a_low = curva(cj, "eq_a_low");
                c.eq_a_mid = curva(cj, "eq_a_mid");
                c.eq_a_high = curva(cj, "eq_a_high");
                c.eq_b_low = curva(cj, "eq_b_low");
                c.eq_b_mid = curva(cj, "eq_b_mid");
                c.eq_b_high = curva(cj, "eq_b_high");
                c.filter_a_knob = curva(cj, "filter_a_knob");
                c.filter_b_knob = curva(cj, "filter_b_knob");
                t.curves = std::move(c);
            }
            plan.transitions.push_back(std::move(t));
        }
    }
    if (j.contains("layers") && j["layers"].is_array()) {
        for (const auto &lj : j["layers"]) {
            LoopLayerPlan l;
            l.sound_id = lj.at("sound_id").get<std::string>();
            l.role = lj.value("role", std::string("percussao"));
            l.transition = lj.at("transition").get<int32_t>();
            l.start_beat = lj.at("start_beat").get<int32_t>();
            l.beats = lj.at("beats").get<int32_t>();
            l.gain_db = lj.value("gain_db", 0.0);
            l.semitones = lj.value("semitones", 0);
            l.fade_in_beats = lj.value("fade_in_beats", 0);
            l.fade_out_beats = lj.value("fade_out_beats", 0);
            if (l.transition < 0 || static_cast<std::size_t>(l.transition) >= plan.transitions.size() || l.beats <= 0 || l.beats > 512 ||
                std::abs(l.start_beat) > 512 || l.fade_in_beats < 0 || l.fade_out_beats < 0 || !std::isfinite(l.gain_db)) {
                throw ErroDeEntrada("camada de loop inválida: " + l.sound_id);
            }
            plan.layers.push_back(std::move(l));
        }
    }
    if (j.contains("master") && j["master"].is_object()) {
        const auto &m = j["master"];
        plan.master.sample_rate = m.value("sample_rate", 44100);
        plan.master.target_lufs = m.value("target_lufs", -14.0);
        plan.master.true_peak_db = m.value("true_peak_db", -1.0);
        plan.master.crossover_low_hz = m.value("crossover_low_hz", 250.0);
        plan.master.crossover_high_hz = m.value("crossover_high_hz", 2500.0);
    }
    if (plan.tracks.empty()) throw ErroDeEntrada("o plano de mixagem não contém faixas.");
    if (plan.transitions.size() + 1 != plan.tracks.size()) {
        throw ErroDeEntrada("esperadas " + std::to_string(plan.tracks.size() - 1) + " transições para " +
                            std::to_string(plan.tracks.size()) + " faixas, recebidas " + std::to_string(plan.transitions.size()) + ".");
    }
    return plan;
}

std::vector<BeatGrid> parse_grids(const json &j) {
    if (!j.is_array()) throw ErroDeEntrada("grades: esperada uma lista de grades.");
    std::vector<BeatGrid> out;
    for (const auto &gj : j) {
        BeatGrid g;
        g.times = gj.at("times").get<std::vector<double>>();
        if (gj.contains("downbeats") && gj["downbeats"].is_array()) g.downbeats = gj["downbeats"].get<std::vector<int32_t>>();
        g.beats_per_bar = gj.value("beats_per_bar", 4);
        g.validate();
        out.push_back(std::move(g));
    }
    return out;
}

TransitionWindow make_window(const MixPlanData &plan, const BeatGrid &ga, const BeatGrid &gb, int32_t index, double start_s) {
    const auto &ea = plan.tracks[static_cast<std::size_t>(index)];
    const auto &eb = plan.tracks[static_cast<std::size_t>(index) + 1];
    const auto &tr = plan.transitions[static_cast<std::size_t>(index)];
    const double a_start = static_cast<double>(ea.cue_out - tr.beats);
    const double b_start = static_cast<double>(eb.cue_in);
    const double beats = static_cast<double>(tr.beats);

    double scale = tempo_scale_for(ga.local_bpm(a_start), gb.local_bpm(b_start));
    if (scale == 0.5 && (gb.size() < 4 || b_start + 2.0 * beats > static_cast<double>(eb.cue_out) + kEps)) scale = 1.0;
    const double bpm_start = ga.local_bpm(a_start);
    const double b_consumed = beats / scale - loop_b_extra(tr, scale);
    const double b_last = b_start + std::max(0.0, b_consumed - kEps);
    const double bpm_end = gb.local_bpm(b_last) * scale;
    TempoRamp ramp;
    ramp.bpm_start = bpm_start;
    ramp.bpm_end = bpm_end;
    ramp.beats = beats;
    ramp.curve = tr.tempo_ramp;
    ramp.validate();

    TransitionWindow w;
    w.index = index;
    w.start_s = start_s;
    w.end_s = start_s + ramp.duration();
    w.ramp = ramp;
    w.a_start_beat = a_start;
    w.b_start_beat = b_start;
    w.b_resume_beat = b_start + b_consumed;
    w.tempo_scale = scale;
    if (tr.swap_beat) w.swap_s = start_s + ramp.time(static_cast<double>(*tr.swap_beat));
    return w;
}

SetTimeline compile_timeline(const MixPlanData &plan, const std::vector<BeatGrid> &grids, int32_t sample_rate) {
    if (grids.size() != plan.tracks.size()) {
        throw ErroDeEntrada("esperadas " + std::to_string(plan.tracks.size()) + " grades de batida, recebidas " +
                            std::to_string(grids.size()));
    }
    if (sample_rate <= 0) throw ErroDeEntrada("sample_rate inválido: " + std::to_string(sample_rate));

    SetTimeline out;
    out.sample_rate = sample_rate;
    double t = 0.0;
    std::vector<double> resume;
    for (const auto &tr : plan.tracks) resume.push_back(static_cast<double>(tr.cue_in));

    for (std::size_t i = 0; i < plan.tracks.size(); ++i) {
        const auto &entry = plan.tracks[i];
        const auto &grid = grids[i];
        const TransitionPlan *tr_out = i + 1 < plan.tracks.size() ? &plan.transitions[i] : nullptr;
        const double solo_end = static_cast<double>(entry.cue_out - (tr_out ? tr_out->beats : 0));
        if (solo_end < resume[i] - 1e-9) {
            const auto missing = std::max<int64_t>(1, static_cast<int64_t>(std::ceil(resume[i] - solo_end)));
            throw ErroDeEntrada("A música " + entry.id + " não tem tempo sozinha entre as transições (faltam " +
                                std::to_string(missing) + " batidas).");
        }
        auto solo = solo_segments(entry, grid, resume[i], solo_end, t);
        if (!solo.empty()) t = solo.back().out_end_s;
        const TransitionWindow *w_out = nullptr;
        if (tr_out) {
            out.windows.push_back(make_window(plan, grid, grids[i + 1], static_cast<int32_t>(i), t));
            w_out = &out.windows.back();
            resume[i + 1] = w_out->b_resume_beat;
            t = w_out->end_s;
        }
        // O push acima pode realocar `out.windows`: só agora o ponteiro da janela de entrada é estável.
        const TransitionWindow *w_in = i > 0 ? &out.windows[i - 1] : nullptr;
        std::vector<DeckSegment> segs;
        if (w_in) {
            segs.push_back({SegmentKind::warp, grid.time(w_in->b_start_beat), grid.time(resume[i]), w_in->start_s, w_in->end_s,
                            w_in->index, std::nullopt});
        }
        segs.insert(segs.end(), solo.begin(), solo.end());
        if (w_out) {
            segs.push_back({SegmentKind::warp, grid.time(w_out->a_start_beat), grid.time(static_cast<double>(entry.cue_out)),
                            w_out->start_s, w_out->end_s, w_out->index, std::nullopt});
        }
        DeckProgram d;
        d.track_index = static_cast<int32_t>(i);
        d.entry_s = segs.empty() ? 0.0 : segs.front().out_start_s;
        d.exit_s = segs.empty() ? d.entry_s : segs.back().out_end_s;
        d.segments = std::move(segs);
        d.pitch_semitones = entry.pitch_shift_semitones;
        out.decks.push_back(std::move(d));
    }
    out.duration_s = t;
    out.track_offsets_s.push_back(0.0);
    for (const auto &w : out.windows) out.track_offsets_s.push_back(w.start_s);
    return out;
}

json timeline_to_json(const SetTimeline &t) {
    static const char *nomes[] = {"raw", "warp", "loop", "cut"};
    json decks = json::array();
    for (const auto &d : t.decks) {
        json segs = json::array();
        for (const auto &s : d.segments) {
            json sj = {{"kind", nomes[static_cast<int>(s.kind)]},
                       {"src_start_s", s.src_start_s},
                       {"src_end_s", s.src_end_s},
                       {"out_start_s", s.out_start_s},
                       {"out_end_s", s.out_end_s}};
            if (s.window) sj["window"] = *s.window;
            if (s.loop) sj["loop"] = loop_to_json(*s.loop);
            segs.push_back(std::move(sj));
        }
        decks.push_back({{"track_index", d.track_index},
                         {"entry_s", d.entry_s},
                         {"exit_s", d.exit_s},
                         {"segments", std::move(segs)},
                         {"pitch_semitones", d.pitch_semitones}});
    }
    json windows = json::array();
    for (const auto &w : t.windows) {
        json wj = {{"index", w.index},
                   {"start_s", w.start_s},
                   {"end_s", w.end_s},
                   {"ramp", {{"bpm_start", w.ramp.bpm_start}, {"bpm_end", w.ramp.bpm_end}, {"beats", w.ramp.beats}, {"curve", to_string(w.ramp.curve)}}},
                   {"a_start_beat", w.a_start_beat},
                   {"b_start_beat", w.b_start_beat},
                   {"tempo_scale", w.tempo_scale}};
        if (w.swap_s) wj["swap_s"] = *w.swap_s;
        windows.push_back(std::move(wj));
    }
    return {{"sample_rate", t.sample_rate},
            {"duration_s", t.duration_s},
            {"decks", std::move(decks)},
            {"windows", std::move(windows)},
            {"track_offsets_s", t.track_offsets_s}};
}

}  // namespace remix::automix
