#include <algorithm>
#include <cmath>
#include <vector>

#include "automix/crossover.hpp"
#include "automix/dj_effects.hpp"
#include "automix/perfil_batidas.hpp"
#include "automix/stretch.hpp"
#include "automix/svf.hpp"
#include "automix/tempo_ramp.hpp"
#include "comum/erros.hpp"
#include "efeitos/efeitos.hpp"
#include "metricas/lufs.hpp"
#include "metricas/v2/loudness.hpp"
#include "ponte/protecao.hpp"
#include "ponte/tipos.hpp"
#include "terceiros/nlohmann/json.hpp"

using json = nlohmann::json;

namespace {

json parse_opcoes(const char *opcoes_json) {
    if (!opcoes_json || !*opcoes_json) return json::object();
    try {
        json j = json::parse(opcoes_json);
        if (!j.is_object()) {
            throw remix::ErroDeEntrada("opcoes_json precisa ser um objeto JSON.");
        }
        return j;
    } catch (const remix::ErroDeEntrada &) {
        throw;
    } catch (const std::exception &e) {
        throw remix::ErroDeEntrada(std::string("opcoes_json inválido: ") + e.what());
    }
}

void validar_audio(const RMAudio *audio, const char *nome) {
    if (!audio || !audio->selado) {
        throw remix::ErroDeEntrada(std::string(nome) + " precisa ser um RMAudio selado.");
    }
    if (audio->audio.canais < 1 || audio->audio.amostras < 0 || !std::isfinite(audio->audio.taxa) || audio->audio.taxa < 100.0) {
        throw remix::ErroDeEntrada(std::string(nome) + " contém formato de áudio inválido.");
    }
}

std::vector<float> ler_curva_float(const json &j, const char *chave, float fallback) {
    auto it = j.find(chave);
    if (it == j.end() || it->is_null()) return {fallback};
    if (it->is_number()) return {it->get<float>()};
    if (it->is_array()) {
        std::vector<float> v;
        v.reserve(it->size());
        for (const auto &el : *it) {
            if (!el.is_number()) throw remix::ErroDeEntrada(std::string(chave) + " deve conter apenas números.");
            v.push_back(el.get<float>());
        }
        return v.empty() ? std::vector<float>{fallback} : v;
    }
    throw remix::ErroDeEntrada(std::string(chave) + " deve ser número ou lista de números.");
}

std::vector<double> ler_curva_double(const json &j, const char *chave, double fallback) {
    auto it = j.find(chave);
    if (it == j.end() || it->is_null()) return {fallback};
    if (it->is_number()) return {it->get<double>()};
    if (it->is_array()) {
        std::vector<double> v;
        v.reserve(it->size());
        for (const auto &el : *it) {
            if (!el.is_number()) throw remix::ErroDeEntrada(std::string(chave) + " deve conter apenas números.");
            v.push_back(el.get<double>());
        }
        return v.empty() ? std::vector<double>{fallback} : v;
    }
    throw remix::ErroDeEntrada(std::string(chave) + " deve ser número ou lista de números.");
}

RMAudio *selar_novo(remix::Audio &&audio) {
    auto *res = new RMAudio(std::move(audio));
    res->selado = true;
    return res;
}

}  // namespace

extern "C" RMStatus rm_automix_eq_3bandas(const RMAudio *entrada, const char *opcoes_json,
                                          RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        validar_audio(entrada, "entrada");
        const json j = parse_opcoes(opcoes_json);
        const double low_hz = j.value("low_hz", 250.0);
        const double high_hz = j.value("high_hz", 2500.0);
        const bool split_only = j.value("split_only", false);
        if (split_only) {
            auto bands = remix::automix::split_3band(entrada->audio, low_hz, high_hz);
            const std::string band = j.value("band", std::string("low"));
            if (band == "low") *saida = selar_novo(std::move(bands.low));
            else if (band == "mid") *saida = selar_novo(std::move(bands.mid));
            else if (band == "high") *saida = selar_novo(std::move(bands.high));
            else throw remix::ErroDeEntrada("banda desconhecida: '" + band + "'");
            return;
        }
        const auto gl = ler_curva_float(j, "g_low", 1.0f);
        const auto gm = ler_curva_float(j, "g_mid", 1.0f);
        const auto gh = ler_curva_float(j, "g_high", 1.0f);
        *saida = selar_novo(remix::automix::apply_3band_eq(entrada->audio, gl, gm, gh, low_hz, high_hz));
    });
}

extern "C" RMStatus rm_automix_filtro_svf(const RMAudio *entrada, const char *opcoes_json,
                                          RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        validar_audio(entrada, "entrada");
        const json j = parse_opcoes(opcoes_json);
        const std::string mode = j.value("mode", std::string("lp"));
        if (mode == "color" || j.contains("knob")) {
            const auto knob = ler_curva_double(j, "knob", 0.0);
            const double res = j.value("resonance", 1.25);
            *saida = selar_novo(remix::automix::dj_color_filter(entrada->audio, knob, res));
            return;
        }
        const auto cutoff = ler_curva_double(j, "cutoff_hz", 1000.0);
        const auto q = ler_curva_double(j, "q", 0.7071);
        *saida = selar_novo(remix::automix::svf_filter(entrada->audio, cutoff, q, remix::automix::parse_svf_mode(mode)));
    });
}

extern "C" RMStatus rm_automix_efeito_dj(RMJob *job, const RMAudio *entrada, const char *opcoes_json,
                                         RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        validar_audio(entrada, "entrada");
        if (job) job->cancelamento.verificar();
        const json j = parse_opcoes(opcoes_json);
        const double bpm = j.value("bpm", 120.0);
        const bool wet_only = j.value("wet_only", false);

        remix::automix::EffectSpec spec;
        if (!j.contains("kind") || !j["kind"].is_string()) {
            throw remix::ErroDeEntrada("opcoes_json de efeito DJ exige o campo 'kind'.");
        }
        spec.kind = j["kind"].get<std::string>();
        spec.at_beat = j.value("at_beat", 0.0);
        spec.duration_beats = j.value("duration_beats", 4.0);
        spec.params = j.contains("params") && j["params"].is_object() ? j["params"] : json::object();

        *saida = selar_novo(remix::automix::apply_effect_clip(entrada->audio, bpm, spec, wet_only));
    });
}

extern "C" RMStatus rm_automix_warp_rampa(RMJob *job, const RMAudio *entrada, const char *opcoes_json,
                                          RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        validar_audio(entrada, "entrada");
        if (job) job->cancelamento.verificar();
        const json j = parse_opcoes(opcoes_json);

        remix::automix::BeatGrid grid;
        if (j.contains("grid") && j["grid"].is_object()) {
            const auto &gj = j["grid"];
            if (!gj.contains("times") || !gj["times"].is_array()) {
                throw remix::ErroDeEntrada("grid.times precisa ser uma lista de tempos em segundos.");
            }
            for (const auto &t : gj["times"]) grid.times.push_back(t.get<double>());
            if (gj.contains("downbeats") && gj["downbeats"].is_array()) {
                for (const auto &d : gj["downbeats"]) grid.downbeats.push_back(d.get<int32_t>());
            }
            grid.beats_per_bar = gj.value("beats_per_bar", 4);
        } else {
            const double bpm = j.value("source_bpm", 120.0);
            const auto count = std::max<int32_t>(4, static_cast<int32_t>(std::ceil(entrada->audio.amostras / entrada->audio.taxa * bpm / 60.0)) + 4);
            grid = remix::automix::BeatGrid::regular(bpm, count);
        }

        if (!j.contains("ramp") || !j["ramp"].is_object()) {
            throw remix::ErroDeEntrada("opcoes_json de warp exige o objeto 'ramp'.");
        }
        const auto &rj = j["ramp"];
        remix::automix::TempoRamp ramp;
        ramp.bpm_start = rj.value("bpm_start", 120.0);
        ramp.bpm_end = rj.value("bpm_end", ramp.bpm_start);
        ramp.beats = rj.value("beats", 8.0);
        ramp.curve = remix::automix::parse_ramp_curve(rj.value("curve", std::string("s_curve")));

        const double start_beat = j.value("start_beat", 0.0);
        const double pitch = j.value("pitch_shift_semitones", 0.0);
        const bool high_quality = j.value("high_quality", true);
        const int64_t pad_before = j.value("pad_before", int64_t{0});
        const int64_t pad_after = j.value("pad_after", int64_t{0});

        *saida = selar_novo(remix::automix::warp_to_tempo_ramp(
            entrada->audio, grid, start_beat, ramp, pitch, high_quality, pad_before, pad_after,
            job ? &job->cancelamento : nullptr));
    });
}

extern "C" RMStatus rm_automix_alinhar_kick(const RMAudio *audio_a, const RMAudio *audio_b, const char *opcoes_json,
                                            RMTexto **resultado_json, RMTexto **erro) noexcept {
    if (resultado_json) *resultado_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!resultado_json) throw remix::ErroDeEntrada("ponteiro resultado_json nulo.");
        validar_audio(audio_a, "audio_a");
        validar_audio(audio_b, "audio_b");
        const json j = parse_opcoes(opcoes_json);
        const double max_shift_ms = j.value("max_shift_ms", 35.0);
        const auto [shift_samples, confidence] = remix::automix::refine_kick_phase(
            audio_a->audio, audio_b->audio, max_shift_ms);
        const double offset_ms = (static_cast<double>(shift_samples) / audio_a->audio.taxa) * 1000.0;
        const json out = {
            {"shift_samples", shift_samples},
            {"confidence", confidence},
            {"offset_ms", offset_ms},
        };
        *resultado_json = new RMTexto(out.dump());
    });
}

extern "C" RMStatus rm_automix_waveform_rgb(const RMAudio *entrada, int32_t bins,
                                            RMTexto **resultado_json, RMTexto **erro) noexcept {
    if (resultado_json) *resultado_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!resultado_json) throw remix::ErroDeEntrada("ponteiro resultado_json nulo.");
        validar_audio(entrada, "entrada");
        if (bins <= 0) throw remix::ErroDeEntrada("bins precisa ser > 0.");
        const auto wf = remix::automix::compute_waveform_rgb(entrada->audio, bins);
        const json out = {
            {"amp", wf.amp},
            {"low", wf.low},
            {"mid", wf.mid},
            {"high", wf.high},
            {"rms", wf.rms},
        };
        *resultado_json = new RMTexto(out.dump());
    });
}

extern "C" RMStatus rm_automix_extrair_perfil_batidas(RMJob *job, const RMAudio *audio, const RMAudio *vocal_opcional,
                                                      const char *opcoes_json, RMTexto **saida_json,
                                                      RMTexto **erro) noexcept {
    if (saida_json) *saida_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida_json) throw remix::ErroDeEntrada("ponteiro saida_json nulo.");
        validar_audio(audio, "audio");
        if (vocal_opcional) validar_audio(vocal_opcional, "vocal_opcional");
        const json j = parse_opcoes(opcoes_json);
        remix::automix::BeatGrid grid;
        if (j.contains("grid") && j["grid"].is_object()) {
            const auto &gj = j["grid"];
            grid.times = gj.at("times").get<std::vector<double>>();
            if (gj.contains("downbeats") && gj["downbeats"].is_array()) {
                grid.downbeats = gj["downbeats"].get<std::vector<int32_t>>();
            }
            grid.beats_per_bar = gj.value("beats_per_bar", 4);
        } else {
            const double bpm = j.value("bpm", 120.0);
            const auto count = std::max<int32_t>(4, static_cast<int32_t>(std::floor(audio->audio.amostras / audio->audio.taxa * bpm / 60.0)));
            grid = remix::automix::BeatGrid::regular(bpm, count);
        }
        const auto res = remix::automix::extrair_perfil_batidas(
            audio->audio,
            vocal_opcional ? &vocal_opcional->audio : nullptr,
            grid,
            job ? &job->cancelamento : nullptr);
        const auto &p = res.profile;
        json out = {
            {"profile", {
                {"rms", p.rms},
                {"low_db", p.low_db},
                {"mid_db", p.mid_db},
                {"high_db", p.high_db},
                {"peak", p.peak},
                {"centroid", p.centroid},
                {"flatness", p.flatness},
                {"percussive_ratio", p.percussive_ratio},
                {"vocal_activity", p.vocal_activity},
                {"chroma", p.chroma},
                {"mfcc", p.mfcc},
            }},
            {"lufs", res.lufs},
            {"true_peak_db", res.true_peak_db},
            {"embedding", res.embedding},
        };
        *saida_json = new RMTexto(out.dump());
    });
}

extern "C" RMStatus rm_automix_masterizar(const RMAudio *entrada, const char *opcoes_json,
                                          RMAudio **saida, RMTexto **relatorio_json,
                                          RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    if (relatorio_json) *relatorio_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        validar_audio(entrada, "entrada");
        const json j = parse_opcoes(opcoes_json);
        const double target_lufs = j.value("target_lufs", -14.0);
        const double true_peak_db = j.value("true_peak_db", -1.0);
        const double fade_in_s = std::max(0.0, j.value("fade_in_s", 0.03));
        const double fade_out_s = std::max(0.0, j.value("fade_out_s", 1.2));
        const double max_gain_db = std::max(0.0, j.value("max_gain_db", 6.0));

        remix::Audio out = remix::automix::ensure_stereo(entrada->audio);
        const std::int64_t n = out.amostras;
        const double sr = out.taxa;

        const std::int64_t fi = std::min(static_cast<std::int64_t>(std::llround(fade_in_s * sr)), n / 8);
        const std::int64_t fo = std::min(static_cast<std::int64_t>(std::llround(fade_out_s * sr)), n / 6);
        if (fi > 1) {
            for (std::int64_t i = 0; i < fi; ++i) {
                const float g = static_cast<float>(static_cast<double>(i) / static_cast<double>(fi - 1));
                out.canal(0)[i] *= g;
                out.canal(1)[i] *= g;
            }
        }
        if (fo > 1) {
            for (std::int64_t i = 0; i < fo; ++i) {
                const double u = static_cast<double>(i) / static_cast<double>(fo - 1);
                const float g = static_cast<float>(std::cos(0.5 * M_PI * u));
                const std::int64_t idx = n - fo + i;
                out.canal(0)[idx] *= g;
                out.canal(1)[idx] *= g;
            }
        }

        const auto lufs_in = remix::lufs_integrado(out);
        if (lufs_in.has_value() && std::isfinite(*lufs_in) && *lufs_in > -65.0) {
            const double gain_db = std::clamp(target_lufs - *lufs_in, -max_gain_db, max_gain_db);
            if (std::abs(gain_db) > 1e-4) {
                const float gain = static_cast<float>(std::pow(10.0, gain_db / 20.0));
                for (std::int32_t c = 0; c < out.canais; ++c) {
                    float *p = out.canal(c);
                    for (std::int64_t i = 0; i < n; ++i) p[i] *= gain;
                }
            }
        }

        if (n >= 16) {
            remix::efeitos::BrickwallLimiter lim(static_cast<float>(true_peak_db), 75.0f, 3.0f, true);
            out = remix::efeitos::processar_efeito(out, lim);
            const double tp_check = remix::v2::emDb(remix::v2::truePeak(out, 0, n)).value_or(-120.0);
            if (std::isfinite(tp_check) && tp_check > true_peak_db + 0.05) {
                const float trim = static_cast<float>(std::pow(10.0, (true_peak_db - tp_check) / 20.0));
                for (std::int32_t c = 0; c < out.canais; ++c) {
                    float *p = out.canal(c);
                    for (std::int64_t i = 0; i < n; ++i) p[i] *= trim;
                }
            }
        }

        const auto lufs_final_opt = remix::lufs_integrado(out);
        double lufs_final = lufs_final_opt.has_value() && std::isfinite(*lufs_final_opt) ? *lufs_final_opt : -70.0;
        double tp_final = n > 0 ? remix::v2::emDb(remix::v2::truePeak(out, 0, n)).value_or(-120.0) : -120.0;
        if (!std::isfinite(tp_final)) tp_final = -120.0;

        *saida = selar_novo(std::move(out));
        if (relatorio_json) {
            *relatorio_json = new RMTexto(json{{"lufs", lufs_final}, {"true_peak_db", tp_final}}.dump());
        }
    });
}
