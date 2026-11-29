#include "analise/analise.hpp"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <cstring>
#include <map>

#include "analise/grade.hpp"
#include "analise/harmonia.hpp"
#include "analise/secoes.hpp"
#include "comum/erros.hpp"
#include "dsp/reamostragem.hpp"
#include "librosa/espectral.hpp"

namespace remix::analise {
namespace {

constexpr double MARGEM_DO_HPSS = 3.0;
constexpr double PESO_DA_ETAPA = 1.0 / 12.0;

std::vector<float> para_22050_mono(const Audio &a) {
    const Audio r = dsp::converter(a, SR_ANALISE, 1);
    return std::vector<float>(r.canal(0), r.canal(0) + r.amostras);
}

bool mesmo_audio(const Audio *a, const Audio *b) {
    if (a == b) return true;
    if (!a || !b || a->canais != b->canais || a->amostras != b->amostras || a->taxa != b->taxa) return false;
    for (int32_t c = 0; c < a->canais; ++c) {
        if (std::memcmp(a->canal(c), b->canal(c), static_cast<std::size_t>(a->amostras) * sizeof(float)) != 0) return false;
    }
    return true;
}

// repr() do Python para float: o menor texto que volta ao mesmo double, em notação fixa entre 1e-4 e 1e16.
std::string repr_float(double x) {
    if (std::isnan(x) || std::isinf(x)) return std::isnan(x) ? "NaN" : (x > 0 ? "Infinity" : "-Infinity");
    if (x == 0.0) return std::signbit(x) ? "-0.0" : "0.0";
    char buf[64];
    const auto r = std::to_chars(buf, buf + sizeof buf, std::abs(x), std::chars_format::scientific);
    std::string cient(buf, r.ptr);  // d[.ddd]e[+-]XX
    const auto e = cient.find('e');
    std::string digitos;
    for (std::size_t i = 0; i < e; ++i) if (cient[i] != '.') digitos.push_back(cient[i]);
    const int expoente = std::stoi(cient.substr(e + 1));
    const int decpt = expoente + 1;
    std::string saida = x < 0 ? "-" : "";
    const auto nd = static_cast<int>(digitos.size());
    if (decpt <= -4 || decpt > 16) {
        saida += digitos.substr(0, 1);
        if (nd > 1) saida += "." + digitos.substr(1);
        char exp[16];
        std::snprintf(exp, sizeof exp, "e%c%02d", expoente < 0 ? '-' : '+', std::abs(expoente));
        saida += exp;
    } else if (decpt <= 0) {
        saida += "0." + std::string(static_cast<std::size_t>(-decpt), '0') + digitos;
    } else if (decpt >= nd) {
        saida += digitos + std::string(static_cast<std::size_t>(decpt - nd), '0') + ".0";
    } else {
        saida += digitos.substr(0, static_cast<std::size_t>(decpt)) + "." + digitos.substr(static_cast<std::size_t>(decpt));
    }
    return saida;
}

std::string texto_json(const std::string &s) {  // json.dumps(ensure_ascii=False) de um texto
    std::string r = "\"";
    for (unsigned char c : s) {
        switch (c) {
            case '"': r += "\\\""; break;
            case '\\': r += "\\\\"; break;
            case '\n': r += "\\n"; break;
            case '\r': r += "\\r"; break;
            case '\t': r += "\\t"; break;
            case '\b': r += "\\b"; break;
            case '\f': r += "\\f"; break;
            default:
                if (c < 0x20) {
                    char u[8];
                    std::snprintf(u, sizeof u, "\\u%04x", c);
                    r += u;
                } else {
                    r.push_back(static_cast<char>(c));
                }
        }
    }
    return r + "\"";
}

const char *nome_da_qualidade(QualidadeDoAcorde q) {
    switch (q) {
        case QualidadeDoAcorde::maior: return "maior";
        case QualidadeDoAcorde::menor: return "menor";
        case QualidadeDoAcorde::cinco: return "5";
        case QualidadeDoAcorde::indefinida: return "";
    }
    return "";
}

}  // namespace

Analise analisar(const EntradaDeAnalise &entrada, const ContextoDaAnalise &ctx, Rastro *rastro) {
    if (!entrada.mix) throw ErroDeEntrada("rm_analisar: falta o mix.");
    const std::vector<float> y = para_22050_mono(*entrada.mix);
    const double duracao = static_cast<double>(y.size()) / SR_ANALISE;
    float pico = 0.0f;
    for (float v : y) pico = std::max(pico, std::abs(v));
    if (duracao < 1.0 || static_cast<double>(pico) < 1e-6) throw ErroDeAnalise("Áudio silencioso ou curto demais para analisar.");

    double progresso = 0.0;
    auto etapa = [&](const char *nome, auto &&f) {
        if (ctx.cancelamento) ctx.cancelamento->verificar();
        auto r = f();
        progresso += PESO_DA_ETAPA;
        if (ctx.progresso) ctx.progresso->informar(std::min(progresso, 1.0), nome);
        return r;
    };

    if (rastro) {
        rastro->escalares["sinal"] = {{"taxa", SR_ANALISE}, {"amostras", y.size()}, {"duracao_s", duracao}};
        rastro->gravar("sinal_22050_inicio_10s", std::vector<float>(y.begin(), y.begin() + static_cast<long>(std::min<std::size_t>(y.size(), 10 * SR_ANALISE))));
    }
    const auto bat = etapa("batidas", [&] { return batidas(y, rastro); });
    const auto grade = etapa("grade", [&] { return grade_de_compassos(y, bat.batidas, duracao, bat.bpm_compasso, rastro); });
    const auto features = etapa("features", [&] { return features_por_compasso(y, grade.inicios, rastro); });
    const auto energia_db = etapa("energia", [&] { return rms_db_por_compasso(y, grade.inicios); });
    const auto vocal = etapa("vocal", [&] {
        return entrada.vocal ? presenca_vocal(para_22050_mono(*entrada.vocal), grade.inicios) : std::vector<double>(grade.inicios.size() - 1, 0.0);
    });
    if (rastro) {
        rastro->gravar("energia_db", energia_db);
        rastro->gravar("presenca_vocal", vocal);
    }
    const auto segm = etapa("segmentacao", [&] { return segmentar(features, energia_db, vocal, rastro); });

    // HPSS reaproveitado quando duas entradas são o mesmo áudio (o `_harmonico` do Python, no UVR em que base == harmonia)
    struct Guardado {
        const Audio *origem;
        std::vector<float> harmonico;
    };
    std::vector<Guardado> cache;
    auto harmonico = [&](const Audio *a) -> const std::vector<float> & {
        for (const auto &g : cache) if (mesmo_audio(g.origem, a)) return g.harmonico;
        const std::vector<float> sinal = a ? para_22050_mono(*a) : y;
        cache.push_back({a, librosa::harmonic(sinal.data(), sinal.size(), MARGEM_DO_HPSS)});
        return cache.back().harmonico;
    };
    const std::vector<float> harm_base = etapa("hpss_base", [&] { return harmonico(entrada.base); });
    const Audio *fonte_acordes = entrada.harmonia ? entrada.harmonia : entrada.base;
    const std::vector<float> harm_acordes = etapa("hpss_acordes", [&] { return harmonico(fonte_acordes); });
    std::vector<float> sinal_tom = harm_acordes;
    if (entrada.harmonia && entrada.base && !mesmo_audio(entrada.harmonia, entrada.base)) {
        const std::size_t n_min = std::min(harm_acordes.size(), harm_base.size());
        sinal_tom.resize(n_min);
        for (std::size_t i = 0; i < n_min; ++i) sinal_tom[i] = harm_acordes[i] + harm_base[i];
    }
    if (rastro) {
        float pico_cauda = 0.0f, pico_total = 0.0f;
        for (std::size_t i = 0; i < harm_acordes.size(); ++i) {
            pico_total = std::max(pico_total, std::abs(harm_acordes[i]));
            if (i >= 4633 * 512) pico_cauda = std::max(pico_cauda, std::abs(harm_acordes[i]));
        }
        rastro->escalares["pico_do_hpss_acordes"] = {{"total", pico_total}, {"depois_do_quadro_4633", pico_cauda}};
        for (const auto &[nome, sinal] : {std::pair<const char *, const std::vector<float> *>{"rms_db_hpss_base", &harm_base},
                                          std::pair<const char *, const std::vector<float> *>{"rms_db_hpss_acordes", &harm_acordes}}) {
            rastro->gravar(nome, rms_db_por_compasso(*sinal, grade.inicios));
        }
    }

    const auto notas = etapa("notas_baixo", [&] { return notas_do_baixo(harm_base, grade.inicios, rastro); });
    const auto acordes_ = etapa("acordes", [&] { return acordes(harm_acordes, grade.inicios, notas, rastro); });
    const auto tom = etapa("tonalidade", [&] { return estimar_tonalidade(sinal_tom, rastro); });

    Analise a;
    a.bpm = grade.bpm;
    a.tonalidade = tom;
    a.iniciosCompasso = grade.inicios;
    a.secoes = montar_secoes(segm, energia_db, vocal);
    a.duracao = duracao;
    a.notasBaixo = notas;
    a.acordes = acordes_;
    if (ctx.progresso) ctx.progresso->informar(1.0, "analise");
    return a;
}

std::string analiseParaTextoPython(const Analise &a) {
    std::string s = "{\"bpm\": " + repr_float(a.bpm) + ", \"tonalidade\": {\"tonica\": " + std::to_string(a.tonalidade.tonica) +
                    ", \"modo\": " + texto_json(a.tonalidade.modo == Modo::maior ? "maior" : "menor") + "}, \"inicios_compasso\": [";
    for (std::size_t i = 0; i < a.iniciosCompasso.size(); ++i) s += (i ? ", " : "") + repr_float(a.iniciosCompasso[i]);
    s += "], \"secoes\": [";
    for (std::size_t i = 0; i < a.secoes.size(); ++i) {
        const auto &x = a.secoes[i];
        s += (i ? ", " : "");
        s += "{\"id\": " + texto_json(x.id) + ", \"rotulo\": " + texto_json(x.rotulo) + ", \"compasso_inicio\": " + std::to_string(x.compassoInicio) +
             ", \"compassos\": " + std::to_string(x.compassos) + ", \"energia\": " + repr_float(x.energia) + ", \"vocal\": " + repr_float(x.vocal) + "}";
    }
    s += "], \"duracao\": " + repr_float(a.duracao) + ", \"notas_baixo\": [";
    for (std::size_t i = 0; i < a.notasBaixo.size(); ++i) s += (i ? ", " : "") + std::to_string(a.notasBaixo[i]);
    s += "], \"acordes\": [";
    for (std::size_t i = 0; i < a.acordes.size(); ++i) {
        s += (i ? ", [" : "[") + std::to_string(a.acordes[i].tonica) + ", " + texto_json(nome_da_qualidade(a.acordes[i].qualidade)) + "]";
    }
    return s + "]}";
}

Audio harmonia_do_instrumental(const Audio &instrumental, const ContextoDaAnalise &ctx) {
    if (instrumental.canais < 1 || instrumental.amostras < 1) throw ErroDeEntrada("rm_harmonia_do_instrumental: instrumental vazio.");
    Audio saida(instrumental.canais, instrumental.amostras, instrumental.taxa);
    for (int32_t c = 0; c < instrumental.canais; ++c) {
        if (ctx.cancelamento) ctx.cancelamento->verificar();
        const auto h = librosa::harmonic(instrumental.canal(c), static_cast<std::size_t>(instrumental.amostras), 4.0);
        std::copy(h.begin(), h.end(), saida.canal(c));
        if (ctx.progresso) ctx.progresso->informar(static_cast<double>(c + 1) / instrumental.canais, "harmonia");
    }
    return saida;
}

}  // namespace remix::analise
