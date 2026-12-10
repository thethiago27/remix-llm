// Primitivas de diagnóstico da Fase 4 (portas do librosa de beat, CQT, MFCC e HPSS, e as etapas da análise).
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "diagnostico/registro.hpp"
#include "analise/analise.hpp"
#include "analise/key_accumulator.hpp"
#include "analise/smart_tempo.hpp"
#include "analise/viterbi_harmonia.hpp"
#include "librosa/beat.hpp"
#include "ponte/dominio.hpp"
#include "librosa/cqt.hpp"
#include "librosa/espectral.hpp"

namespace remix::diagnostico {
namespace {

std::vector<float> sinal(const Contexto &c, const char *chave = "y") {
    if (c.entrada != nullptr && c.entrada->canais > 0) {
        const float *p = c.entrada->canal(0);
        return std::vector<float>(p, p + c.entrada->amostras);
    }
    std::vector<float> v;
    for (const auto &x : c.parametros.at(chave)) v.push_back(x.get<float>());
    return v;
}

void matriz(Contexto &c, const librosa::MatrizFloat &m) {
    c.saida["linhas"] = m.linhas;
    c.saida["colunas"] = m.colunas;
    c.saida["dados"] = m.dados;
}

}  // namespace

void registrar_analise(Registro &r) {
    r["autocorrelate"] = [](Contexto &c) {
        const auto y = sinal(c);
        std::optional<std::size_t> max_size;
        if (c.parametros.contains("max_size") && !c.parametros["max_size"].is_null()) max_size = c.parametros["max_size"].get<std::size_t>();
        c.saida["valores"] = librosa::autocorrelate(y, max_size);
    };
    r["tempo"] = [](Contexto &c) {
        const auto env = sinal(c, "envelope");
        c.saida["valor"] = librosa::tempo(env, c.parametros.value("sr", 22050.0), c.parametros.value("hop_length", 512),
                                          c.parametros.value("start_bpm", 120.0));
    };
    r["cqt"] = [](Contexto &c) {
        const auto y = sinal(c);
        librosa::OpcoesCqt op;
        op.sr = c.parametros.value("sr", 22050.0);
        op.hop_length = c.parametros.value("hop_length", 512);
        if (c.parametros.contains("fmin")) op.fmin = c.parametros["fmin"].get<double>();
        op.n_bins = c.parametros.value("n_bins", 84);
        op.bins_per_octave = c.parametros.value("bins_per_octave", 12);
        if (c.parametros.contains("tuning") && c.parametros["tuning"].is_null()) op.tuning = std::nullopt;
        else op.tuning = c.parametros.value("tuning", 0.0);
        matriz(c, librosa::cqt_magnitude(y.data(), y.size(), op));
    };
    r["chroma_cqt"] = [](Contexto &c) {
        const auto y = sinal(c);
        librosa::OpcoesChromaCqt op;
        op.sr = c.parametros.value("sr", 22050.0);
        op.hop_length = c.parametros.value("hop_length", 512);
        if (c.parametros.contains("fmin")) op.fmin = c.parametros["fmin"].get<double>();
        op.normalizar = c.parametros.value("normalizar", true);
        op.n_octaves = c.parametros.value("n_octaves", 7);
        op.bins_per_octave = c.parametros.value("bins_per_octave", 36);
        if (c.parametros.contains("tuning")) op.tuning = c.parametros["tuning"].get<double>();
        double usado = 0.0;
        matriz(c, librosa::chroma_cqt(y.data(), y.size(), op, &usado));
        c.saida["tuning"] = usado;
    };
    r["estimate_tuning"] = [](Contexto &c) {
        const auto y = sinal(c);
        c.saida["valor"] = librosa::estimate_tuning(y.data(), y.size(), c.parametros.value("sr", 22050.0), c.parametros.value("bins_per_octave", 12));
    };
    r["pitch_tuning"] = [](Contexto &c) {
        std::vector<float> f;
        for (const auto &x : c.parametros.at("frequencias")) f.push_back(x.get<float>());
        c.saida["valor"] = librosa::pitch_tuning(f, c.parametros.value("resolution", 0.01), c.parametros.value("bins_per_octave", 12));
    };
    r["piptrack"] = [](Contexto &c) {
        const auto y = sinal(c);
        const auto p = librosa::piptrack(y.data(), y.size(), c.parametros.value("sr", 22050.0), c.parametros.value("n_fft", 2048));
        c.saida["linhas"] = p.pitches.linhas;
        c.saida["colunas"] = p.pitches.colunas;
        c.saida["pitch"] = p.pitches.dados;
        c.saida["mag"] = p.mags.dados;
    };
    r["mfcc"] = [](Contexto &c) {
        const auto y = sinal(c);
        matriz(c, librosa::mfcc(y.data(), y.size(), c.parametros.value("sr", 22050.0), c.parametros.value("n_mfcc", 20)));
    };
    r["harmonic"] = [](Contexto &c) {
        const auto y = sinal(c);
        c.saida["valores"] = librosa::harmonic(y.data(), y.size(), c.parametros.value("margin", 1.0));
    };
    // F-HARMONIA-VITERBI (tarefa 47.3). {"croma": [[12 valores] por metade de compasso], "notas_baixo"?, "tonica", "modo"} -> {"estados"}
    r["harmonia_viterbi_decodificar"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto &colunas = p.at("croma");
        analise::CromaDeMeioCompasso croma(colunas.size());
        for (std::size_t w = 0; w < colunas.size(); ++w) {
            for (std::size_t r = 0; r < 12; ++r) croma[w][r] = colunas.at(w).at(r).get<double>();
        }
        const Tonalidade tom{p.at("tonica").get<int>(), p.at("modo").get<std::string>() == "menor" ? Modo::menor : Modo::maior};
        c.saida["estados"] = analise::decodificar_harmonia(croma, p.value("notas_baixo", std::vector<int>{}), tom);
    };
    // {"de", "para", "no_meio", "tonica", "modo"} -> {"custo"}
    r["harmonia_viterbi_transicao"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const Tonalidade tom{p.at("tonica").get<int>(), p.at("modo").get<std::string>() == "menor" ? Modo::menor : Modo::maior};
        c.saida["custo"] = analise::transicao_harmonica(p.at("de").get<int>(), p.at("para").get<int>(), p.at("no_meio").get<bool>(), tom);
    };
    // {"estados", "analise"} -> {"tonica", "modo", "confianca"}
    r["harmonia_viterbi_tom"] = [](Contexto &c) {
        const auto analise = lerAnalise(c.parametros.at("analise"));
        const auto [tom, confianca] = analise::desempatar_relativo(c.parametros.at("estados").get<std::vector<int>>(), analise);
        c.saida = {{"tonica", tom.tonica}, {"modo", std::string(nome(tom.modo))}, {"confianca", confianca}};
    };

    r["analise_para_texto"] = [](Contexto &c) {
        const auto analise = lerAnalise(c.parametros.at("analise"));
        c.saida["texto"] = analise::analiseParaTextoPython(analise);
    };
    r["beat_track"] = [](Contexto &c) {
        const auto y = sinal(c);
        std::optional<double> bpm;
        if (c.parametros.contains("bpm") && !c.parametros["bpm"].is_null()) bpm = c.parametros["bpm"].get<double>();
        const auto res = librosa::beat_track(y.data(), y.size(), c.parametros.value("sr", 22050.0), c.parametros.value("hop_length", 512), bpm);
        c.saida["tempo"] = res.tempo;
        c.saida["batidas"] = res.batidas;
    };

    // Smart Tempo (pós-processamento sobre ativações em cache, com suporte a hints interativos):
    // {"analise", "grave": [4], "agudo": [4], "harmonia"?: [4], "hints"?: {"deslocamento"?, "dobrar"?, "metade"?, "snap"?, "dejitter"?}}
    r["smart_tempo_pos_processar"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto analise = lerAnalise(p.at("analise"));
        analise::AtivacoesDeGrade act;
        const auto ler4 = [](const nlohmann::json &v) {
            std::array<double, 4> a{};
            for (std::size_t i = 0; i < 4 && i < v.size(); ++i) a[i] = v.at(i).get<double>();
            return a;
        };
        act.energiaGravePorTempo = ler4(p.at("grave"));
        act.energiaAgudaPorTempo = ler4(p.at("agudo"));
        if (p.contains("harmonia")) act.novidadeHarmonicaPorTempo = ler4(p.at("harmonia"));
        analise::HintsDeGrade hints;
        if (p.contains("hints") && p.at("hints").is_object()) {
            const auto &h = p.at("hints");
            if (h.contains("deslocamento") && !h.at("deslocamento").is_null()) {
                hints.deslocamentoDownbeatForcado = h.at("deslocamento").get<int>();
            }
            hints.dobrarTempo = h.value("dobrar", false);
            hints.metadeDoTempo = h.value("metade", false);
            hints.snapBpmInteiro = h.value("snap", true);
            hints.toleranciaSnapBpm = h.value("tolerancia_snap", 0.35);
            hints.dejitter = h.value("dejitter", true);
        }
        c.saida = analise::para_json(analise::pos_processar_grade(analise, act, hints));
    };

    // KeyAccumulator multi-janela com 35 classes enarmônicas:
    // {"croma": [[12 valores] por quadro], "janela"?, "hop"?}
    r["key_accumulator"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto &colunas = p.at("croma");
        librosa::MatrizFloat mat;
        mat.linhas = 12;
        mat.colunas = colunas.size();
        mat.dados.assign(12 * mat.colunas, 0.0f);
        for (std::size_t col = 0; col < mat.colunas; ++col) {
            for (std::size_t rIdx = 0; rIdx < 12; ++rIdx) {
                mat.em(rIdx, col) = colunas.at(col).at(rIdx).get<float>();
            }
        }
        const int janela = p.value("janela", 689);
        const int hop = p.value("hop", 344);
        c.saida = analise::para_json(analise::acumular_tonalidade(mat, janela, hop));
    };
}

}  // namespace remix::diagnostico
