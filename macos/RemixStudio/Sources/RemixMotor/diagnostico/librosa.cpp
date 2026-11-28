#include "diagnostico/registro.hpp"

#include <cmath>
#include <cstdint>
#include <limits>
#include <optional>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/mel.hpp"
#include "librosa/onset.hpp"
#include "librosa/pyin.hpp"

namespace remix::diagnostico {
namespace {

using nlohmann::json;

std::vector<float> sinal_float(const Contexto &c, const char *chave = "y") {
    if (c.entrada != nullptr && c.entrada->canais > 0) {
        const float *p = c.entrada->canal(0);
        return std::vector<float>(p, p + c.entrada->amostras);
    }
    std::vector<float> v;
    const auto &arr = c.parametros.at(chave);
    v.reserve(arr.size());
    for (const auto &x : arr) v.push_back(static_cast<float>(x.get<double>()));
    return v;
}

std::vector<std::int64_t> ints(const json &j) {
    std::vector<std::int64_t> v;
    v.reserve(j.size());
    for (const auto &x : j) v.push_back(x.get<std::int64_t>());
    return v;
}

std::vector<double> doubles(const json &j) {
    std::vector<double> v;
    v.reserve(j.size());
    for (const auto &x : j) v.push_back(x.get<double>());
    return v;
}

}  // namespace

void registrar_librosa(Registro &r) {
    r["librosa_conversoes"] = [](Contexto &c) {
        const auto op = c.parametros.at("op").get<std::string>();
        const int hop = c.parametros.value("hop_length", 512);
        const double sr = c.parametros.value("sr", 22050.0);
        std::optional<int> n_fft;
        if (c.parametros.contains("n_fft") && !c.parametros["n_fft"].is_null()) {
            n_fft = c.parametros["n_fft"].get<int>();
        }
        if (op == "frames_to_samples") {
            c.saida["valores"] = librosa::frames_to_samples(ints(c.parametros.at("valores")), hop, n_fft);
        } else if (op == "samples_to_frames") {
            c.saida["valores"] = librosa::samples_to_frames(ints(c.parametros.at("valores")), hop, n_fft);
        } else if (op == "frames_to_time") {
            c.saida["valores"] = librosa::frames_to_time(ints(c.parametros.at("valores")), sr, hop, n_fft);
        } else if (op == "time_to_frames") {
            c.saida["valores"] = librosa::time_to_frames(doubles(c.parametros.at("valores")), sr, hop, n_fft);
        } else if (op == "hz_to_midi") {
            std::vector<double> out;
            for (double v : doubles(c.parametros.at("valores"))) out.push_back(librosa::hz_to_midi(v));
            c.saida["valores"] = out;
        } else if (op == "midi_to_hz") {
            std::vector<double> out;
            for (double v : doubles(c.parametros.at("valores"))) out.push_back(librosa::midi_to_hz(v));
            c.saida["valores"] = out;
        } else if (op == "note_to_hz") {
            const bool arredondar = c.parametros.value("round_midi", true);
            std::vector<double> out;
            for (const auto &s : c.parametros.at("notas")) out.push_back(librosa::note_to_hz(s.get<std::string>(), arredondar));
            c.saida["valores"] = out;
        } else if (op == "fft_frequencies") {
            c.saida["valores"] = librosa::fft_frequencies(sr, n_fft.value_or(2048));
        } else if (op == "mel_frequencies") {
            const int n_mels = c.parametros.value("n_mels", 128);
            const double fmin = c.parametros.value("fmin", 0.0);
            const double fmax = c.parametros.value("fmax", 11025.0);
            const bool htk = c.parametros.value("htk", false);
            c.saida["valores"] = librosa::mel_frequencies(n_mels, fmin, fmax, htk);
        } else {
            throw ErroDeEntrada("librosa_conversoes: operação desconhecida '" + op + "'.");
        }
    };

    r["mel_filterbank"] = [](Contexto &c) {
        const double sr = c.parametros.value("sr", 22050.0);
        const int n_fft = c.parametros.value("n_fft", 2048);
        const int n_mels = c.parametros.value("n_mels", 128);
        const double fmin = c.parametros.value("fmin", 0.0);
        std::optional<double> fmax;
        if (c.parametros.contains("fmax") && !c.parametros["fmax"].is_null()) fmax = c.parametros["fmax"].get<double>();
        const bool htk = c.parametros.value("htk", false);
        const bool slaney = c.parametros.value("norm_slaney", true);
        const auto fb = librosa::mel_filterbank(sr, n_fft, n_mels, fmin, fmax, htk, slaney);
        c.saida = {{"linhas", fb.linhas}, {"colunas", fb.colunas}, {"dados", fb.dados}};
    };

    r["melspectrogram"] = [](Contexto &c) {
        const auto y = sinal_float(c);
        librosa::OpcoesMel op;
        op.sr = c.parametros.value("sr", c.entrada ? c.entrada->taxa : 22050.0);
        op.n_fft = c.parametros.value("n_fft", 2048);
        op.hop_length = c.parametros.value("hop_length", 512);
        op.n_mels = c.parametros.value("n_mels", 128);
        op.fmin = c.parametros.value("fmin", 0.0);
        if (c.parametros.contains("fmax") && !c.parametros["fmax"].is_null()) op.fmax = c.parametros["fmax"].get<double>();
        op.power = c.parametros.value("power", 2.0);
        op.htk = c.parametros.value("htk", false);
        const auto M = librosa::melspectrogram(y.data(), y.size(), op);
        c.saida = {{"linhas", M.linhas}, {"colunas", M.colunas}, {"dados", M.dados}};
    };

    r["power_to_db"] = [](Contexto &c) {
        librosa::MatrizFloat S;
        S.linhas = c.parametros.at("linhas").get<std::size_t>();
        S.colunas = c.parametros.at("colunas").get<std::size_t>();
        S.dados = sinal_float(c, "dados");
        librosa::OpcoesPowerToDb op;
        op.ref_max = c.parametros.value("ref_max", false);
        op.ref = c.parametros.value("ref", 1.0);
        op.amin = c.parametros.value("amin", 1e-10);
        if (c.parametros.contains("top_db")) {
            if (c.parametros["top_db"].is_null()) op.top_db = std::nullopt;
            else op.top_db = c.parametros["top_db"].get<double>();
        }
        const auto out = librosa::power_to_db(S, op);
        c.saida = {{"linhas", out.linhas}, {"colunas", out.colunas}, {"dados", out.dados}};
    };

    r["onset_strength"] = [](Contexto &c) {
        const auto y = sinal_float(c);
        librosa::OpcoesOnsetStrength op;
        op.sr = c.parametros.value("sr", c.entrada ? c.entrada->taxa : 22050.0);
        op.n_fft = c.parametros.value("n_fft", 2048);
        op.hop_length = c.parametros.value("hop_length", 512);
        op.lag = c.parametros.value("lag", 1);
        op.max_size = c.parametros.value("max_size", 1);
        op.detrend = c.parametros.value("detrend", false);
        op.center = c.parametros.value("center", true);
        op.n_mels = c.parametros.value("n_mels", 128);
        op.fmin = c.parametros.value("fmin", 0.0);
        if (c.parametros.contains("fmax") && !c.parametros["fmax"].is_null()) op.fmax = c.parametros["fmax"].get<double>();
        if (c.parametros.value("aggregate", std::string("mean")) == "median") {
            op.agregacao = librosa::AgregacaoOnset::mediana;
        }
        const auto env = librosa::onset_strength(y.data(), y.size(), op);
        c.saida["valores"] = env;
    };

    r["peak_pick"] = [](Contexto &c) {
        const auto x = sinal_float(c, "x");
        const auto picos = librosa::peak_pick(
            x.data(), x.size(),
            c.parametros.at("pre_max").get<int>(), c.parametros.at("post_max").get<int>(),
            c.parametros.at("pre_avg").get<int>(), c.parametros.at("post_avg").get<int>(),
            c.parametros.at("delta").get<float>(), c.parametros.at("wait").get<int>());
        c.saida["picos"] = picos;
    };

    r["onset_detect"] = [](Contexto &c) {
        const auto env = sinal_float(c, "envelope");
        librosa::OpcoesOnsetDetect op;
        op.sr = c.parametros.value("sr", 22050.0);
        op.hop_length = c.parametros.value("hop_length", 512);
        op.backtrack = c.parametros.value("backtrack", false);
        op.normalize = c.parametros.value("normalize", true);
        if (c.parametros.contains("pre_max")) op.pre_max = c.parametros["pre_max"].get<int>();
        if (c.parametros.contains("post_max")) op.post_max = c.parametros["post_max"].get<int>();
        if (c.parametros.contains("pre_avg")) op.pre_avg = c.parametros["pre_avg"].get<int>();
        if (c.parametros.contains("post_avg")) op.post_avg = c.parametros["post_avg"].get<int>();
        if (c.parametros.contains("delta")) op.delta = c.parametros["delta"].get<float>();
        if (c.parametros.contains("wait")) op.wait = c.parametros["wait"].get<int>();
        c.saida["picos"] = librosa::onset_detect(env, op);
    };

    r["onset_backtrack"] = [](Contexto &c) {
        const auto events = ints(c.parametros.at("events"));
        const auto energy = sinal_float(c, "energy");
        c.saida["eventos"] = librosa::onset_backtrack(events, energy);
    };

    r["match_events"] = [](Contexto &c) {
        const auto from = ints(c.parametros.at("events_from"));
        const auto to = ints(c.parametros.at("events_to"));
        const bool left = c.parametros.value("left", true);
        const bool right = c.parametros.value("right", true);
        c.saida["indices"] = librosa::match_events(from, to, left, right);
    };

    r["pyin"] = [](Contexto &c) {
        const auto y = sinal_float(c);
        librosa::OpcoesPyin op;
        op.fmin = c.parametros.value("fmin", 70.0);
        op.fmax = c.parametros.value("fmax", 900.0);
        op.sr = c.parametros.value("sr", c.entrada ? c.entrada->taxa : 22050.0);
        op.frame_length = c.parametros.value("frame_length", 1024);
        op.hop_length = c.parametros.value("hop_length", 0);
        op.n_thresholds = c.parametros.value("n_thresholds", 100);
        op.beta_a = c.parametros.value("beta_a", 2.0);
        op.beta_b = c.parametros.value("beta_b", 18.0);
        op.boltzmann_parameter = c.parametros.value("boltzmann_parameter", 2.0);
        op.resolution = c.parametros.value("resolution", 0.1);
        op.max_transition_rate = c.parametros.value("max_transition_rate", 35.92);
        op.switch_prob = c.parametros.value("switch_prob", 0.01);
        op.no_trough_prob = c.parametros.value("no_trough_prob", 0.01);
        op.center = c.parametros.value("center", true);
        const auto res = librosa::pyin(y.data(), y.size(), op);

        json f0_json = json::array();
        for (double v : res.f0) {
            if (std::isnan(v)) f0_json.push_back(nullptr);
            else f0_json.push_back(v);
        }
        c.saida = {
            {"f0", f0_json},
            {"voiced_flag", res.voiced_flag},
            {"voiced_probs", res.voiced_probs},
        };
    };
}

}  // namespace remix::diagnostico
