#include "automix/set_audit.hpp"

#include <algorithm>
#include <cmath>
#include <functional>
#include <numbers>
#include <optional>

#include "comum/erros.hpp"
#include "metricas/v2/loudness.hpp"

namespace remix::automix {
namespace {

using json = nlohmann::json;

constexpr double kFrameS = 0.002;
constexpr double kSilence = 2e-5;       // abaixo do último bit de 16 bits: silêncio digital
constexpr double kLagExcerptS = 8.0;
constexpr double kMinExcerptS = 3.0;

double db(double power) { return 10.0 * std::log10(power + 1e-14); }

double median(std::vector<double> v) {
    if (v.empty()) return 0.0;
    const auto mid = v.begin() + static_cast<std::ptrdiff_t>(v.size() / 2);
    std::nth_element(v.begin(), mid, v.end());
    return *mid;
}

// Biquad RBJ com Q de Butterworth, em float64.
struct Biquad {
    double b0, b1, b2, a1, a2, z1 = 0.0, z2 = 0.0;
    Biquad(double hz, double rate, bool high) {
        const double w = 2.0 * std::numbers::pi * std::min(hz, 0.45 * rate) / rate, c = std::cos(w), alpha = std::sin(w) / std::numbers::sqrt2;
        const double a0 = 1.0 + alpha, k = high ? 1.0 + c : 1.0 - c;
        b0 = b2 = 0.5 * k / a0;
        b1 = (high ? -k : k) / a0;
        a1 = -2.0 * c / a0;
        a2 = (1.0 - alpha) / a0;
    }
    double operator()(double x) {
        const double y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
};

// O áudio resumido em quadros de 2 ms: a potência K e a do grave (30 a 150 Hz), somadas do começo até cada quadro, e a força dos ataques.
struct Frames {
    double step_s = kFrameS;
    std::vector<double> k_sum, low_sum;
    std::vector<float> onset;

    std::size_t size() const { return onset.size(); }
    double mean(const std::vector<double> &sum, double t0, double t1) const {
        const auto last = static_cast<int64_t>(sum.size()) - 1;
        const auto a = std::clamp<int64_t>(std::llround(t0 / step_s), 0, last), b = std::clamp<int64_t>(std::llround(t1 / step_s), 0, last);
        return b > a ? (sum[static_cast<std::size_t>(b)] - sum[static_cast<std::size_t>(a)]) / static_cast<double>(b - a) : 0.0;
    }
    double lufs(double t0, double t1) const { return -0.691 + db(mean(k_sum, t0, t1)); }
    double low_db(double t0, double t1) const { return db(mean(low_sum, t0, t1)); }
    double onset_at(double t) const {
        const double x = t / step_s;
        if (x < 0.0 || x + 1.0 >= static_cast<double>(onset.size())) return 0.0;
        const auto i = static_cast<std::size_t>(x);
        const double f = x - static_cast<double>(i);
        return (1.0 - f) * onset[i] + f * onset[i + 1];
    }
};

std::vector<double> cumulative(const std::vector<double> &frames) {
    std::vector<double> sum(frames.size() + 1, 0.0);
    for (std::size_t i = 0; i < frames.size(); ++i) sum[i + 1] = sum[i] + frames[i];
    return sum;
}

Frames summarize(const Audio &audio, bool with_loudness) {
    const auto hop = std::max<int64_t>(1, std::llround(audio.taxa * kFrameS));
    const auto n = static_cast<std::size_t>(audio.amostras / hop);
    Frames out;
    out.step_s = static_cast<double>(hop) / audio.taxa;
    out.onset.assign(n, 0.0f);

    struct Band { double lo, hi; int64_t smooth; };
    // o grave precisa de uma média mais longa: em 2 ms não cabe um ciclo dele
    for (const Band band : {Band{30.0, 150.0, 8}, Band{150.0, 2500.0, 4}, Band{2500.0, 8000.0, 4}}) {
        Biquad hp(band.lo, audio.taxa, true), lp(band.hi, audio.taxa, false);
        std::vector<double> power(n, 0.0);
        for (std::size_t f = 0; f < n; ++f) {
            double e = 0.0;
            for (int64_t i = static_cast<int64_t>(f) * hop; i < static_cast<int64_t>(f + 1) * hop; ++i) {
                double x = 0.0;
                for (int32_t c = 0; c < audio.canais; ++c) x += audio.canal(c)[i];
                const double y = lp(hp(x / audio.canais));
                e += y * y;
            }
            power[f] = e / static_cast<double>(hop);
        }
        const auto sum = cumulative(power);
        std::vector<double> level(n, 0.0);
        for (std::size_t f = 0; f < n; ++f) {
            const std::size_t a = f + 1 > static_cast<std::size_t>(band.smooth) ? f + 1 - static_cast<std::size_t>(band.smooth) : 0;
            level[f] = std::log10(1e-4 + std::sqrt((sum[f + 1] - sum[a]) / static_cast<double>(f + 1 - a)));
        }
        for (std::size_t f = 4; f < n; ++f) out.onset[f] += static_cast<float>(std::max(0.0, level[f] - level[f - 4]));
        if (band.lo < 100.0) out.low_sum = sum;
    }
    if (with_loudness) {
        const auto power = v2::potenciaPonderadaK(audio, 0, audio.amostras);
        std::vector<double> k(n, 0.0);
        for (std::size_t f = 0; f < n; ++f) {
            for (int64_t i = 0; i < hop; ++i) k[f] += power[f * static_cast<std::size_t>(hop) + static_cast<std::size_t>(i)];
            k[f] /= static_cast<double>(hop);
        }
        out.k_sum = cumulative(k);
    }
    return out;
}

// A força dos ataques no pente de `phase` (em batidas por quadro), em blocos de 16 s: a fase pode deslizar entre eles.
double comb_strength(const std::vector<float> &e, std::size_t block, const std::function<double(std::size_t)> &phase) {
    double total = 0.0;
    std::size_t blocks = 0;
    for (std::size_t k = 0; k + block <= e.size(); k += block, ++blocks) {
        double mean = 0.0, energy = 0.0;
        for (std::size_t i = k; i < k + block; ++i) mean += e[i];
        mean /= static_cast<double>(block);
        double re[3] = {}, im[3] = {};
        for (std::size_t i = k; i < k + block; ++i) {
            const double x = e[i] - mean, w = 2.0 * std::numbers::pi * phase(i);
            energy += x * x;
            double c = std::cos(w), s = std::sin(w);
            for (int h = 0; h < 3; ++h) {  // 1, 2 e 4 vezes a batida, pelo ângulo dobrado
                re[h] += x * c;
                im[h] += x * s;
                const double c2 = c * c - s * s;
                s = 2.0 * c * s;
                c = c2;
            }
        }
        const double norm = std::sqrt(energy * static_cast<double>(block)) + 1e-12;
        for (int h = 0; h < 3; ++h) total += std::hypot(re[h], im[h]) / norm;
    }
    return blocks ? total / static_cast<double>(blocks) : 0.0;
}

GridCheck check_grid(const Frames &frames, const BeatGrid &grid) {
    // 6 ms por quadro bastam para o pente e deixam a busca três vezes mais rápida
    const double step = 3.0 * frames.step_s;
    std::vector<float> e(frames.onset.size() / 3);
    for (std::size_t i = 0; i < e.size(); ++i) e[i] = frames.onset[3 * i] + frames.onset[3 * i + 1] + frames.onset[3 * i + 2];
    GridCheck out;
    out.bpm = grid.bpm();
    std::size_t block = static_cast<std::size_t>(16.0 / step);
    if (e.size() < block) block = e.size();
    if (static_cast<double>(block) * step < 4.0) return {out.bpm, out.bpm, 1.0};  // curto demais para medir
    std::vector<double> beats(e.size());
    for (std::size_t i = 0; i < beats.size(); ++i) beats[i] = grid.beat((static_cast<double>(i) + 0.5) * step);
    const double own = comb_strength(e, block, [&](std::size_t i) { return beats[i]; });
    double best = own;
    out.measured_bpm = out.bpm;
    for (double bpm = 80.0; bpm <= 180.0; bpm += 0.25) {
        const double per_frame = bpm * step / 60.0;
        const double s = comb_strength(e, block, [&](std::size_t i) { return static_cast<double>(i) * per_frame; });
        if (s > best) {
            best = s;
            out.measured_bpm = bpm;
        }
    }
    out.fit = best > 1e-9 ? own / best : 1.0;
    return out;
}

// O atraso do render contra a música, em ms (positivo: o render atrasa), com `source_time` do plano, e a correlação no melhor atraso.
struct Lag { double ms = 0.0, confidence = 0.0; };
Lag measure_lag(const Frames &render, const Frames &source, double t0, double t1, const std::function<double(double)> &source_time) {
    const double step = render.step_s;
    const auto a = static_cast<int64_t>(t0 / step), b = std::min(static_cast<int64_t>(t1 / step), static_cast<int64_t>(render.size()));
    constexpr int64_t reach = 50;  // ±100 ms: menos que uma semicolcheia a 140 BPM
    if (b - a < 2 * reach + 100) return {};
    std::vector<double> s;
    for (int64_t i = a; i < b; ++i) s.push_back(source.onset_at(source_time(static_cast<double>(i) * step)));
    double ms = 0.0, es = 0.0;
    for (double v : s) ms += v;
    ms /= static_cast<double>(s.size());
    for (double &v : s) { v -= ms; es += v * v; }
    std::vector<double> c(static_cast<std::size_t>(2 * reach + 1), 0.0);
    for (int64_t lag = -reach; lag <= reach; ++lag) {
        double dot = 0.0, m = 0.0, q = 0.0;
        int64_t count = 0;
        for (int64_t i = 0; i < b - a; ++i) {
            const int64_t j = a + i + lag;
            if (j < 0 || j >= static_cast<int64_t>(render.size())) continue;
            const double r = render.onset[static_cast<std::size_t>(j)];
            dot += r * s[static_cast<std::size_t>(i)];
            m += r;
            q += r * r;
            ++count;
        }
        const double var = q - m * m / static_cast<double>(std::max<int64_t>(1, count));
        c[static_cast<std::size_t>(lag + reach)] = dot / (std::sqrt(std::max(var, 0.0) * es) + 1e-12);
    }
    const auto best = static_cast<std::size_t>(std::max_element(c.begin(), c.end()) - c.begin());
    double fine = static_cast<double>(best);
    if (best > 0 && best + 1 < c.size()) {
        const double curve = c[best - 1] - 2.0 * c[best] + c[best + 1];
        if (curve < 0.0) fine += 0.5 * (c[best - 1] - c[best + 1]) / curve;
    }
    return {(fine - static_cast<double>(reach)) * step * 1000.0, c[best]};
}

// O buraco em volta de `t`: quantos dB os 3 ms mais fracos (a até 20 ms) ficam abaixo do volume em volta, e o maior silêncio digital.
struct Hole { double depth_db = 0.0, silence_ms = 0.0; };
Hole measure_hole(const Audio &audio, double t) {
    const double rate = audio.taxa;
    const auto at = static_cast<int64_t>(std::llround(t * rate));
    auto power = [&](int64_t from, int64_t to) {
        from = std::clamp<int64_t>(from, 0, audio.amostras);
        to = std::clamp<int64_t>(to, 0, audio.amostras);
        double e = 0.0;
        for (int32_t c = 0; c < audio.canais; ++c) for (int64_t i = from; i < to; ++i) e += static_cast<double>(audio.canal(c)[i]) * audio.canal(c)[i];
        return to > from ? e / static_cast<double>((to - from) * audio.canais) : 0.0;
    };
    const auto w = static_cast<int64_t>(0.003 * rate), reach = static_cast<int64_t>(0.020 * rate), wide = static_cast<int64_t>(0.120 * rate);
    if (at - reach < 0 || at + reach > audio.amostras) return {};
    double lowest = 1e9;
    for (int64_t i = at - reach; i + w <= at + reach; i += std::max<int64_t>(1, w / 6)) lowest = std::min(lowest, power(i, i + w));
    Hole out;
    const double around = power(at - wide, at + wide);
    out.depth_db = around > 1e-9 ? db(around) - db(lowest) : 0.0;
    int64_t run = 0, longest = 0;
    for (int64_t i = at - reach; i < at + reach; ++i) {
        bool quiet = true;
        for (int32_t c = 0; c < audio.canais; ++c) quiet = quiet && std::abs(audio.canal(c)[i]) < kSilence;
        run = quiet ? run + 1 : 0;
        longest = std::max(longest, run);
    }
    out.silence_ms = around > 1e-9 ? 1000.0 * static_cast<double>(longest) / rate : 0.0;
    return out;
}

}  // namespace

GridCheck check_grid(const Audio &audio, const BeatGrid &grid) {
    grid.validate();
    return check_grid(summarize(audio, false), grid);
}

nlohmann::json audit_render(const MixPlanData &plan, const std::vector<const Audio *> &sources, const std::vector<BeatGrid> &grids,
                            const Audio &render, const Cancelamento *cancelamento, const ProgressFn &progresso) {
    if (sources.size() != plan.tracks.size()) throw ErroDeEntrada("a auditoria do render precisa de uma música por faixa do plano.");
    for (const Audio *a : sources) {
        if (std::abs(a->taxa - render.taxa) > 0.5) throw ErroDeEntrada("a auditoria do render precisa das músicas na taxa do render.");
    }
    const SetTimeline tl = compile_timeline(plan, grids, static_cast<int32_t>(std::llround(render.taxa)));
    auto step = [&](double fraction, const std::string &text) {
        if (cancelamento) cancelamento->verificar();
        if (progresso) progresso(fraction, text);
    };
    step(0.0, "medindo o render");
    const Frames r = summarize(render, true);
    std::vector<Frames> src;
    for (std::size_t i = 0; i < sources.size(); ++i) {
        step(0.2 + 0.4 * static_cast<double>(i) / static_cast<double>(sources.size()), "medindo a faixa " + std::to_string(i + 1));
        src.push_back(summarize(*sources[i], true));
    }

    json out{{"duration_s", static_cast<double>(render.amostras) / render.taxa}};
    out["grids"] = json::array();
    out["solos"] = json::array();
    out["windows"] = json::array();
    out["joins"] = json::array();

    for (std::size_t i = 0; i < sources.size(); ++i) {
        step(0.6 + 0.2 * static_cast<double>(i) / static_cast<double>(sources.size()), "conferindo as grades");
        const GridCheck g = check_grid(src[i], grids[i]);
        out["grids"].push_back({{"track", i}, {"bpm", g.bpm}, {"measured_bpm", g.measured_bpm}, {"fit", g.fit}});
    }

    // cada emenda, com os pontos das músicas que tocam ali: um buraco que já existe na música não é do render
    struct Join { double t; std::vector<std::pair<std::size_t, double>> origin; };
    std::vector<Join> joins;
    auto add_join = [&](double t, std::size_t track, double source_s) {
        for (Join &j : joins) {
            if (std::abs(j.t - t) < 0.001) { j.origin.emplace_back(track, source_s); return; }
        }
        joins.push_back({t, {{track, source_s}}});
    };

    std::vector<std::vector<double>> gains(sources.size());
    for (std::size_t d = 0; d < tl.decks.size(); ++d) {
        step(0.8 + 0.1 * static_cast<double>(d) / static_cast<double>(tl.decks.size()), "conferindo os solos");
        const auto track = static_cast<std::size_t>(tl.decks[d].track_index);
        for (const DeckSegment &seg : tl.decks[d].segments) {
            add_join(seg.out_start_s, track, seg.src_start_s);
            add_join(seg.out_end_s, track, seg.src_end_s);
            const double length = seg.out_end_s - seg.out_start_s;
            if (seg.window || seg.kind != SegmentKind::raw || length < 0.5) continue;
            const auto at_source = [&seg](double t) { return seg.src_start_s + (t - seg.out_start_s); };
            json solo{{"track", track}, {"start_s", seg.out_start_s}, {"end_s", seg.out_end_s}, {"holes", json::array()}};
            if (length >= kMinExcerptS) {
                const double span = std::min(kLagExcerptS, length - 0.1);
                const Lag first = measure_lag(r, src[track], seg.out_start_s + 0.05, seg.out_start_s + 0.05 + span, at_source);
                const Lag last = measure_lag(r, src[track], seg.out_end_s - 0.05 - span, seg.out_end_s - 0.05, at_source);
                solo["lag_start_ms"] = first.ms;
                solo["lag_start_confidence"] = first.confidence;
                solo["lag_end_ms"] = last.ms;
                solo["lag_end_confidence"] = last.confidence;
            }
            // o volume contra a música, em blocos de 400 ms: a mediana da diferença é o ganho do deck
            std::vector<std::pair<double, double>> diff;
            for (double t = seg.out_start_s; t + 0.4 <= seg.out_end_s; t += 0.1) {
                const double s = src[track].lufs(at_source(t), at_source(t) + 0.4);
                if (s > -45.0) diff.emplace_back(t, r.lufs(t, t + 0.4) - s);
            }
            if (!diff.empty()) {
                std::vector<double> only;
                for (const auto &[t, x] : diff) only.push_back(x);
                const double gain = median(std::move(only));
                gains[track].push_back(gain);
                std::optional<json> hole;
                for (const auto &[t, x] : diff) {
                    const double drop = gain - x;
                    if (drop < 6.0) {
                        if (hole) solo["holes"].push_back(*hole);
                        hole.reset();
                    } else if (!hole || drop > (*hole)["drop_db"].get<double>()) {
                        hole = json{{"time_s", t}, {"drop_db", drop}, {"beat", grids[track].beat(at_source(t + 0.2))}};
                    }
                }
                if (hole) solo["holes"].push_back(*hole);
            }
            out["solos"].push_back(std::move(solo));
        }
    }

    for (const TransitionWindow &w : tl.windows) {
        step(0.9, "conferindo as transições");
        const auto a = static_cast<std::size_t>(w.index), b = a + 1;
        const TransitionPlan &tr = plan.transitions[a];
        const auto beat_at = [&w](double t) { return w.ramp.beat(std::clamp(t - w.start_s, 0.0, w.duration_s())); };
        const auto time_a = [&](double t) { return grids[a].time(w.a_start_beat + beat_at(t)); };
        const auto time_b = [&](double t) { return grids[b].time(w.b_start_beat + beat_at(t) / w.tempo_scale); };
        json win{{"index", w.index}, {"start_s", w.start_s}, {"end_s", w.end_s}, {"bpm_start", w.ramp.bpm_start}, {"bpm_end", w.ramp.bpm_end}};
        // cada deck do lado em que ele domina: o A no começo da janela, o B no fim
        const double side = std::min(w.duration_s(), std::max(1.5, 0.6 * w.duration_s()));
        if (!tr.loop_a) {
            const Lag lag = measure_lag(r, src[a], w.start_s + 0.02, w.start_s + side - 0.02, time_a);
            win["lag_a_ms"] = lag.ms;
            win["lag_a_confidence"] = lag.confidence;
        }
        if (!tr.loop_b) {
            const Lag lag = measure_lag(r, src[b], w.end_s - side + 0.02, w.end_s - 0.02, time_b);
            win["lag_b_ms"] = lag.ms;
            win["lag_b_confidence"] = lag.confidence;
        }
        const double gain_a = median(gains[a]), gain_b = median(gains[b]), quarter = w.duration_s() / 4.0;
        const double context = 8.0, end = static_cast<double>(render.amostras) / render.taxa;
        win["before_lufs"] = r.lufs(std::max(0.0, w.start_s - context), w.start_s);
        win["after_lufs"] = r.lufs(w.end_s, std::min(end, w.end_s + context));
        json level = json::array(), offered = json::array();
        double low = -1e9;
        for (int q = 0; q < 4; ++q) {
            const double t0 = w.start_s + quarter * q, t1 = t0 + quarter;
            level.push_back(r.lufs(t0, t1));
            offered.push_back(std::max(src[a].lufs(time_a(t0), time_a(t1)) + gain_a, src[b].lufs(time_b(t0), time_b(t1)) + gain_b));
            low = std::max(low, r.low_db(t0, t1));
        }
        win["quarters_lufs"] = std::move(level);
        win["offered_lufs"] = std::move(offered);
        win["bass_excess_db"] = low - std::max(r.low_db(std::max(0.0, w.start_s - context), w.start_s), r.low_db(w.end_s, std::min(end, w.end_s + context)));
        double quietest = 1e9, when = w.start_s;
        for (double t = w.start_s; t + 0.4 <= w.end_s; t += 0.1) {
            const double l = r.lufs(t, t + 0.4);
            if (l < quietest) { quietest = l; when = t; }
        }
        win["momentary_min_lufs"] = quietest < 1e8 ? json(quietest) : json(nullptr);
        win["momentary_min_s"] = when;
        out["windows"].push_back(std::move(win));
    }

    step(0.95, "conferindo as emendas e o pico");
    std::sort(joins.begin(), joins.end(), [](const Join &x, const Join &y) { return x.t < y.t; });
    const double end = static_cast<double>(render.amostras) / render.taxa;
    for (const Join &j : joins) {
        if (j.t < 0.05 || j.t > end - 0.05) continue;
        const Hole h = measure_hole(render, j.t);
        Hole natural;
        for (const auto &[track, s] : j.origin) {
            const Hole o = measure_hole(*sources[track], s);
            natural.depth_db = std::max(natural.depth_db, o.depth_db);
            natural.silence_ms = std::max(natural.silence_ms, o.silence_ms);
        }
        out["joins"].push_back({{"time_s", j.t}, {"depth_db", h.depth_db}, {"source_depth_db", natural.depth_db},
                                {"silence_ms", h.silence_ms}, {"source_silence_ms", natural.silence_ms}});
    }
    int64_t clipped = 0;
    for (int32_t c = 0; c < render.canais; ++c) for (int64_t i = 0; i < render.amostras; ++i) clipped += std::abs(render.canal(c)[i]) >= 0.9999f;
    out["clipped_samples"] = clipped;
    out["true_peak_db"] = v2::emDb(v2::truePeak(render, 0, render.amostras, cancelamento)).value_or(-120.0);
    step(1.0, "auditoria do render pronta");
    return out;
}

}  // namespace remix::automix
