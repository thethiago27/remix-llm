#include "analise/grade.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <limits>
#include <numbers>

#include "analise/numerico.hpp"
#include "comum/erros.hpp"
#include "librosa/beat.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/cqt.hpp"
#include "librosa/onset.hpp"

namespace remix::analise {
namespace {

// scipy.signal.find_peaks(x) sem restrições: máximos locais estritos, com platôs reduzidos ao ponto do meio.
std::vector<std::size_t> find_peaks(const std::vector<double> &x) {
    std::vector<std::size_t> picos;
    const std::size_t i_max = x.size() - 1;
    std::size_t i = 1;
    while (i < i_max) {
        if (x[i - 1] < x[i]) {
            std::size_t adiante = i + 1;
            while (adiante < i_max && x[adiante] == x[i]) ++adiante;
            if (x[adiante] < x[i]) {
                picos.push_back((i + adiante - 1) / 2);
                i = adiante;
            }
        }
        ++i;
    }
    return picos;
}

// np.polyfit(arange(n), y, 1)[0]: a inclinação da reta de mínimos quadrados
double inclinacao(const std::vector<double> &y) {
    const auto n = static_cast<double>(y.size());
    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (std::size_t i = 0; i < y.size(); ++i) {
        const auto x = static_cast<double>(i);
        sx += x;
        sy += y[i];
        sxx += x * x;
        sxy += x * y[i];
    }
    return (n * sxy - sx * sy) / (n * sxx - sx * sx);
}

double zscore_nan_media(const std::vector<double> &x, double &desvio_pop) {
    double s = 0.0;
    std::size_t n = 0;
    for (double v : x) if (!std::isnan(v)) { s += v; ++n; }
    const double m = s / static_cast<double>(n);
    double q = 0.0;
    for (double v : x) if (!std::isnan(v)) q += (v - m) * (v - m);
    desvio_pop = std::sqrt(q / static_cast<double>(n));
    return m;
}

std::vector<double> zscore_nan(const std::vector<double> &x) {
    double d = 0.0;
    const double m = zscore_nan_media(x, d);
    std::vector<double> r(x.size());
    for (std::size_t i = 0; i < x.size(); ++i) r[i] = (x[i] - m) / (d + 1e-9);
    return r;
}

std::optional<double> bpm_pelo_compasso(const std::vector<float> &y, Rastro *rastro) {
    constexpr int HOP = 256;
    librosa::OpcoesOnsetStrength op;
    op.hop_length = HOP;
    const auto env = librosa::onset_strength(y.data(), y.size(), op);
    double soma = 0.0;
    for (float v : env) soma += v;
    const float m = static_cast<float>(soma / static_cast<double>(env.size()));
    std::vector<float> centrado(env.size());
    for (std::size_t i = 0; i < env.size(); ++i) centrado[i] = env[i] - m;
    auto ac = librosa::autocorrelate(centrado);
    if (ac.empty() || ac[0] <= 1e-12) return std::nullopt;
    const double zero = ac[0];
    for (auto &v : ac) v = static_cast<double>(static_cast<float>(v / zero));
    if (rastro) rastro->gravar("autocorrelacao", ac);

    std::vector<std::size_t> faixa;
    for (std::size_t i = 0; i < ac.size(); ++i) {
        const double atraso = static_cast<double>(i) * HOP / SR_ANALISE;
        if (atraso >= 1.3 && atraso <= 3.2) faixa.push_back(i);
    }
    if (faixa.size() < 3) return std::nullopt;
    std::vector<double> valores_faixa;
    for (auto i : faixa) valores_faixa.push_back(ac[i]);
    const auto picos = find_peaks(valores_faixa);
    if (picos.empty()) return std::nullopt;
    std::size_t melhor = picos[0];
    for (auto p : picos) if (valores_faixa[p] > valores_faixa[melhor]) melhor = p;
    const std::size_t j = faixa[melhor];
    const double pico_principal = ac[j];
    const double a = ac[j - 1], b = ac[j], c = ac[j + 1];
    const double denom = a - 2 * b + c;
    const double delta = std::abs(denom) > 1e-12 ? std::clamp(0.5 * (a - c) / denom, -0.5, 0.5) : 0.0;
    double atraso = (static_cast<double>(j) + delta) * HOP / SR_ANALISE;
    if (atraso <= 0) return std::nullopt;
    double bpm = 240.0 / atraso;
    const double bruto = bpm;
    std::optional<double> fator_aplicado;
    if (!(92.0 <= bpm && bpm <= 152.0)) {
        for (double fator : {0.5, 2.0}) {
            const double cand = atraso * fator;
            if (1.3 <= cand && cand <= 3.2 && 92.0 <= 240.0 / cand && 240.0 / cand <= 152.0) {
                const auto idx = static_cast<long>(std::nearbyint(cand * SR_ANALISE / HOP));
                const long de = std::max(idx - 2, 0L), ate = std::min(idx + 3, static_cast<long>(ac.size()));
                if (ate > de && *std::max_element(ac.begin() + de, ac.begin() + ate) >= 0.85 * pico_principal) {
                    atraso = cand;
                    fator_aplicado = fator;
                    break;
                }
            }
        }
    }
    if (rastro) {
        rastro->escalares["autocorrelacao_e_pico"] = {{"indice_do_pico", j}, {"valor_do_pico", pico_principal}, {"delta_parabolico", delta},
                                                      {"bpm_bruto", bruto}, {"fator_de_oitava_aplicado", fator_aplicado ? nlohmann::json(*fator_aplicado) : nlohmann::json(nullptr)},
                                                      {"bpm", 240.0 / atraso}};
    }
    return 240.0 / atraso;
}

bool andamento_estavel(const std::vector<double> &batidas, double janela_s = 20.0) {
    if (batidas.size() < 2) return true;
    std::vector<double> locais;
    const double ini = batidas.front(), fim = batidas.back();
    const auto n_passos = static_cast<long>(std::ceil((fim - ini) / janela_s));
    for (long k = 0; k < n_passos; ++k) {
        const double inicio = ini + static_cast<double>(k) * janela_s;
        std::vector<double> trecho;
        for (double b : batidas) if (b >= inicio && b < inicio + janela_s) trecho.push_back(b);
        if (trecho.size() >= 8) locais.push_back(inclinacao(trecho));
    }
    if (locais.size() < 3) return true;
    const double med = mediana(locais);
    if (med <= 0) return true;
    std::vector<double> desvios;
    for (double v : locais) desvios.push_back(std::abs(v - med));
    return mediana(desvios) / med < VARIACAO_MAXIMA_ANDAMENTO;
}

struct Ataques {
    std::vector<double> t, forca;
};

Ataques ataques(const std::vector<float> &y) {
    constexpr int HOP = 64;
    librosa::OpcoesOnsetStrength op;
    op.hop_length = HOP;
    const auto env = librosa::onset_strength(y.data(), y.size(), op);
    librosa::OpcoesOnsetDetect od;
    od.hop_length = HOP;
    const auto picos = librosa::onset_detect(env, od);
    Ataques a;
    if (picos.empty()) return a;
    const auto inicios = librosa::onset_backtrack(picos, env);
    a.t = librosa::frames_to_time(inicios, SR_ANALISE, HOP);
    for (auto p : picos) a.forca.push_back(env[static_cast<std::size_t>(p)]);
    return a;
}

double modulo_pos(double a, double b) { return modulo(a, b); }

std::complex<double> soma_fasores(const Ataques &a, double p) {
    std::complex<double> s(0, 0);
    for (std::size_t i = 0; i < a.t.size(); ++i) s += a.forca[i] * std::polar(1.0, 2.0 * std::numbers::pi * a.t[i] / p);
    return s;
}

std::pair<double, std::vector<double>> grade_de_semicolcheias(const std::vector<float> &y, double periodo, double duracao, Rastro *rastro) {
    const Ataques a = ataques(y);
    if (rastro) {
        rastro->gravar("ataques_t", a.t);
        rastro->gravar("ataques_forca", a.forca);
    }
    double semi = periodo / 4;
    double soma_forca = 0.0;
    for (double f : a.forca) soma_forca += f;
    if (a.t.empty() || soma_forca <= 0) {
        std::vector<double> g(static_cast<std::size_t>(std::max(1, static_cast<int>(duracao / semi))));
        for (std::size_t i = 0; i < g.size(); ++i) g[i] = semi * static_cast<double>(i);
        return {periodo, g};
    }
    double melhor_valor = -1.0, melhor_periodo = periodo;
    const double passo = 0.03 / 600.0;
    for (int i = 0; i <= 600; ++i) {
        const double fator = i == 600 ? 0.015 : -0.015 + static_cast<double>(i) * passo;
        const double p = periodo * (1 + fator);
        const double v = std::abs(soma_fasores(a, p));
        if (v > melhor_valor) {
            melhor_valor = v;
            melhor_periodo = p;
        }
    }
    periodo = melhor_periodo;
    semi = periodo / 4;
    double fase = modulo_pos(std::arg(soma_fasores(a, semi)) / (2 * std::numbers::pi) * semi, semi);
    std::vector<double> proximos;
    for (double t : a.t) {
        const double desvio = t - (fase + std::nearbyint((t - fase) / semi) * semi);
        if (std::abs(desvio) < semi / 3) proximos.push_back(desvio);
    }
    if (!proximos.empty()) fase = modulo_pos(fase + mediana(proximos), semi);
    const auto n_passos = std::max(1, static_cast<int>((duracao - fase) / semi));
    std::vector<double> g(static_cast<std::size_t>(n_passos));
    for (std::size_t i = 0; i < g.size(); ++i) g[i] = fase + semi * static_cast<double>(i);
    if (rastro) {
        rastro->escalares["periodo_s"] = periodo;
        rastro->escalares["fase_s"] = fase;
        rastro->escalares["n_ataques"] = a.t.size();
        rastro->escalares["n_semicolcheias"] = g.size();
    }
    return {periodo, g};
}

std::size_t semicolcheia_do_um(const std::vector<float> &y, const std::vector<double> &semi, double periodo, Rastro *rastro) {
    constexpr int HOP = 128;
    librosa::OpcoesOnsetStrength op;
    op.hop_length = HOP;
    op.fmax = 200.0;
    op.n_mels = 32;
    const auto graves = librosa::onset_strength(y.data(), y.size(), op);
    librosa::OpcoesChromaCqt oc;
    oc.hop_length = HOP;
    const auto croma = librosa::chroma_cqt(y.data(), y.size(), oc);
    auto frames = librosa::time_to_frames(semi, SR_ANALISE, HOP);
    std::vector<std::int64_t> uteis;
    for (auto f : frames) if (f >= 0 && f < static_cast<std::int64_t>(graves.size())) uteis.push_back(f);
    if (uteis.empty()) return 0;

    const auto janela = static_cast<std::size_t>(std::max(1, static_cast<int>(0.06 * SR_ANALISE / HOP)));
    const auto largura = static_cast<std::int64_t>(std::max(1, static_cast<int>(periodo * SR_ANALISE / HOP)));
    std::vector<double> forca_grave, mudanca;
    bool todos_nan = true;
    for (auto f : uteis) {
        float mx = -std::numeric_limits<float>::infinity();
        for (std::size_t k = static_cast<std::size_t>(f); k < std::min(static_cast<std::size_t>(f) + janela, graves.size()); ++k) mx = std::max(mx, graves[k]);
        forca_grave.push_back(mx);
        if (largura <= f && f < static_cast<std::int64_t>(croma.colunas) - largura) {
            double q = 0.0;
            for (std::size_t c = 0; c < croma.linhas; ++c) {
                double depois = 0.0, antes = 0.0;
                for (std::int64_t t = f; t < f + largura; ++t) depois += croma.em(c, static_cast<std::size_t>(t));
                for (std::int64_t t = f - largura; t < f; ++t) antes += croma.em(c, static_cast<std::size_t>(t));
                const double d = depois / static_cast<double>(largura) - antes / static_cast<double>(largura);
                q += d * d;
            }
            mudanca.push_back(std::sqrt(q));
            todos_nan = false;
        } else {
            mudanca.push_back(std::numeric_limits<double>::quiet_NaN());
        }
    }
    auto pontuacao = zscore_nan(forca_grave);
    if (!todos_nan) {
        const auto zm = zscore_nan(mudanca);
        for (std::size_t i = 0; i < pontuacao.size(); ++i) pontuacao[i] += zm[i];
    }
    std::vector<double> medias(16, -std::numeric_limits<double>::infinity());
    for (std::size_t k = 0; k < 16; ++k) {
        double s = 0.0;
        std::size_t n = 0;
        for (std::size_t i = k; i < pontuacao.size(); i += 16) if (!std::isnan(pontuacao[i])) { s += pontuacao[i]; ++n; }
        if (n) medias[k] = s / static_cast<double>(n);
    }
    if (rastro) {
        rastro->gravar("pontuacao_das_16_semicolcheias", medias);
        rastro->escalares["janela_frames"] = janela;
        rastro->escalares["largura_frames"] = largura;
        rastro->escalares["n_semicolcheias_usadas"] = uteis.size();
    }
    const bool algum_finito = std::any_of(medias.begin(), medias.end(), [](double m) { return std::isfinite(m); });
    if (!algum_finito) return 0;
    return static_cast<std::size_t>(std::max_element(medias.begin(), medias.end()) - medias.begin());
}

std::size_t fase_do_downbeat(const std::vector<float> &y, const std::vector<double> &batidas) {
    if (batidas.size() < 4) return 0;
    librosa::OpcoesOnsetStrength op;
    op.fmax = 200.0;
    op.n_mels = 32;
    const auto graves = librosa::onset_strength(y.data(), y.size(), op);
    auto frames = librosa::time_to_frames(batidas, SR_ANALISE);
    const auto ng = static_cast<std::int64_t>(graves.size());
    for (auto &f : frames) f = std::clamp<std::int64_t>(f, 0, std::max<std::int64_t>(ng - 1, 0));
    std::vector<double> forca;
    for (auto f : frames) {
        float mx = -std::numeric_limits<float>::infinity();
        for (std::int64_t k = std::max<std::int64_t>(f - 2, 0); k < std::min<std::int64_t>(f + 3, ng); ++k) mx = std::max(mx, graves[static_cast<std::size_t>(k)]);
        forca.push_back(mx);
    }
    const auto croma = librosa::chroma_cqt(y.data(), y.size());
    std::vector<std::int64_t> limites{0};
    limites.insert(limites.end(), frames.begin(), frames.end());
    limites.push_back(static_cast<std::int64_t>(croma.colunas));
    const Matriz por_batida = agregar_por_compasso(croma, limites);
    std::vector<double> mudanca(por_batida.colunas - 1);
    for (std::size_t k = 0; k + 1 < por_batida.colunas; ++k) {
        double q = 0.0;
        for (std::size_t c = 0; c < por_batida.linhas; ++c) {
            const double d = por_batida.em(c, k + 1) - por_batida.em(c, k);
            q += d * d;
        }
        mudanca[k] = std::sqrt(q);
    }
    const auto zf = zscore(forca);
    const auto zm = zscore(mudanca);
    std::vector<double> pont(zf.size());
    for (std::size_t i = 0; i < pont.size(); ++i) pont[i] = zf[i] + zm[i];
    std::size_t melhor = 0;
    double melhor_media = -std::numeric_limits<double>::infinity();
    for (std::size_t p = 0; p < 4; ++p) {
        double s = 0.0;
        std::size_t n = 0;
        for (std::size_t i = p; i < pont.size(); i += 4) { s += pont[i]; ++n; }
        const double m = n ? s / static_cast<double>(n) : std::numeric_limits<double>::quiet_NaN();
        if (m > melhor_media) { melhor_media = m; melhor = p; }
    }
    return melhor;
}

}  // namespace

Batidas batidas(const std::vector<float> &y, Rastro *rastro) {
    Batidas r;
    auto tr = librosa::beat_track(y.data(), y.size(), SR_ANALISE);
    r.bpm_compasso = bpm_pelo_compasso(y, rastro);
    const double bpm_tracker = tr.tempo;
    r.batidas = tr.batidas;
    if (r.bpm_compasso && (bpm_tracker <= 0 || std::abs(std::log(bpm_tracker / *r.bpm_compasso)) > 0.03)) {
        r.batidas = librosa::beat_track(y.data(), y.size(), SR_ANALISE, 512, r.bpm_compasso).batidas;
    }
    if (rastro) {
        rastro->escalares["tempo_do_tracker"] = bpm_tracker;
        rastro->escalares["bpm_pelo_compasso"] = r.bpm_compasso ? nlohmann::json(*r.bpm_compasso) : nlohmann::json(nullptr);
        rastro->gravar("batidas_finais", r.batidas);
    }
    return r;
}

Grade grade_de_compassos(const std::vector<float> &y, const std::vector<double> &batidas, double duracao,
                         std::optional<double> bpm_compasso, Rastro *rastro) {
    double periodo = 0.0;
    if (bpm_compasso && *bpm_compasso > 0) {
        periodo = 60.0 / *bpm_compasso;
    } else if (batidas.size() >= 2) {
        periodo = inclinacao(batidas);
    } else {
        throw ErroDeAnalise("Não foi possível detectar batidas suficientes para estimar o andamento.");
    }
    if (!std::isfinite(periodo) || periodo <= 0) throw ErroDeAnalise("Andamento detectado é inválido.");

    std::vector<double> downbeats;
    const bool estavel = andamento_estavel(batidas) || batidas.size() < 8;
    if (rastro) {
        rastro->escalares["andamento_estavel"] = andamento_estavel(batidas);
        rastro->escalares["caminho"] = estavel ? "rigido" : "batidas";
    }
    if (estavel) {
        auto [p, semi] = grade_de_semicolcheias(y, periodo, duracao, rastro);
        periodo = p;
        if (rastro) rastro->gravar("semicolcheias", semi);
        const std::size_t fase_um = semicolcheia_do_um(y, semi, periodo, rastro);
        for (std::size_t i = fase_um; i < semi.size(); i += 16) downbeats.push_back(semi[i]);
    } else {
        const std::size_t fase = fase_do_downbeat(y, batidas);
        for (std::size_t i = fase; i < batidas.size(); i += 4) downbeats.push_back(batidas[i]);
        if (downbeats.size() >= 2) {
            std::vector<double> d;  // np.diff com np.pad(1, "edge") e média móvel de 3 pontos ("valid")
            for (std::size_t i = 0; i + 1 < downbeats.size(); ++i) d.push_back(downbeats[i + 1] - downbeats[i]);
            std::vector<double> pad{d.front()};
            pad.insert(pad.end(), d.begin(), d.end());
            pad.push_back(d.back());
            std::vector<double> tamanhos;
            for (std::size_t i = 0; i + 2 < pad.size(); ++i) tamanhos.push_back(pad[i] * (1.0 / 3.0) + pad[i + 1] * (1.0 / 3.0) + pad[i + 2] * (1.0 / 3.0));
            std::vector<double> novo{downbeats[0]};
            double acc = 0.0;
            for (double t : tamanhos) { acc += t; novo.push_back(downbeats[0] + acc); }
            downbeats = novo;
        }
    }
    if (downbeats.empty()) throw ErroDeAnalise("Áudio curto demais: não foi possível formar nenhum compasso completo.");
    if (downbeats.size() == 1) {
        const double fim_unico = downbeats[0] + 4.0 * periodo;
        if (fim_unico <= duracao + 0.05) downbeats.push_back(fim_unico);
        else throw ErroDeAnalise("Áudio curto demais: é necessário pelo menos 1 compasso completo.");
    } else {
        const double fim = downbeats.back() + (downbeats.back() - downbeats[downbeats.size() - 2]);
        if (fim <= duracao + 0.05) downbeats.push_back(fim);
    }
    if (rastro) rastro->gravar("inicios_compasso", downbeats);
    return {downbeats, 60.0 / periodo};
}

}  // namespace remix::analise
