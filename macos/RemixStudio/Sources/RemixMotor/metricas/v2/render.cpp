#include "metricas/v2/render.hpp"

#include <algorithm>
#include <array>
#include <cctype>
#include <cmath>
#include <complex>
#include <limits>
#include <map>

#include "comum/calibraveis.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "dsp/reamostragem.hpp"
#include "dsp/stft.hpp"
#include "librosa/cqt.hpp"
#include "librosa/onset.hpp"
#include "metricas/v2/loudness.hpp"
#include "render/grade.hpp"

namespace remix::v2 {
namespace {

using nlohmann::json;

constexpr double PISO_DB = 1e-12;            // o `+ 1e-12` do `db()` e do `rms_db()` da triagem
constexpr double PISO_ENVELOPE = 1e-9;       // o `+ 1e-9` do `envelope_db` da triagem (m6)
constexpr double SILENCIO_DB = -120.0;       // abaixo disso, um bus não conta como ativo nem tem nível
constexpr double JANELA_DO_GRAVE_S = 0.01;   // m7: janelas de 10 ms para o limiter e para o grave
using calibraveis::CORTE_DO_GRAVE_HZ;
using calibraveis::FAIXA_ATIVA_GRAVE_DB;
using calibraveis::FAIXA_ATIVA_LIMITER_DB;
constexpr double HOP_DO_ENVELOPE_S = 0.002;  // m6: envelope de 2 ms
constexpr int PERTO_DA_EMENDA = 3;           // ±6 ms em blocos de 2 ms: slice(b - 3, b + 4)
constexpr int AO_REDOR_INICIO = 8, AO_REDOR_FIM = 30;
using calibraveis::VOZ_QUIETA_DB;  // m6: a emenda não conta se o redor fica 30 dB abaixo do P95 do envelope
constexpr int SR_DOS_ATAQUES = 22050;
constexpr int HOP_DOS_ATAQUES = 64;          // m2: onset_strength com hop de 64
constexpr int HOP_DO_CROMA = 512;
using calibraveis::RMS_MINIMO_DO_CHOQUE;  // -80 dBFS: compasso sem voz ou sem camada nova não tem choque
constexpr int N_FFT_DO_FLUXO = 2048, HOP_DO_FLUXO = 512;
constexpr double COMPASSOS_DO_BUILD = 2.0, ULTIMO_TEMPO = 0.25, COMPASSOS_DO_DROP = 4.0;  // m1: build sem o último tempo × 4 do drop

struct Banda {
    const char *nome;
    double de, ate;
};
constexpr std::array<Banda, 6> BANDAS = {{{"sub_20_60", 20, 60},
                                          {"grave_60_120", 60, 120},
                                          {"medio_grave_120_500", 120, 500},
                                          {"medio_500_1600", 500, 1600},
                                          {"presenca_1600_4000", calibraveis::PRESENCA_DE_HZ, calibraveis::PRESENCA_ATE_HZ},
                                          {"agudo_4000_16000", 4000, 16000}}};

json opcional(const std::optional<double> &v) { return v ? json(*v) : json(nullptr); }
double db(double v) { return 20.0 * std::log10(v + PISO_DB); }
std::optional<double> dbOuNada(double v) {
    const double x = db(v);
    return x > SILENCIO_DB ? std::optional<double>(x) : std::nullopt;
}
void verificar(const Cancelamento *c) {
    if (c) c->verificar();
}
std::int64_t inteiro(double x) { return static_cast<std::int64_t>(x); }

// x.mean(axis=0) do NumPy sobre [de, ate), em float32.
std::vector<float> mono(const Audio &a, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, a.amostras);
    ate = std::clamp<std::int64_t>(ate, de, a.amostras);
    std::vector<float> m(static_cast<std::size_t>(ate - de));
    for (std::int64_t i = de; i < ate; ++i) {
        float soma = 0.0f;
        for (std::int32_t c = 0; c < a.canais; ++c) soma += a.canal(c)[i];
        m[static_cast<std::size_t>(i - de)] = soma / static_cast<float>(std::max(1, a.canais));
    }
    return m;
}

std::vector<double> filtrar(const dsp::Sos &sos, const std::vector<float> &x) {
    const std::vector<double> d(x.begin(), x.end());
    return dsp::sosfilt(sos, d.data(), d.size());
}

// sqrt(mean(x[:n*hop].reshape(n, hop) ** 2, axis=1))
template <typename T>
std::vector<double> rmsPorJanela(const std::vector<T> &x, std::int64_t hop) {
    const std::int64_t n = static_cast<std::int64_t>(x.size()) / hop;
    std::vector<double> r(static_cast<std::size_t>(std::max<std::int64_t>(n, 0)));
    for (std::int64_t j = 0; j < n; ++j) {
        double s = 0.0;
        for (std::int64_t i = 0; i < hop; ++i) {
            const double v = static_cast<double>(x[static_cast<std::size_t>(j * hop + i)]);
            s += v * v;
        }
        r[static_cast<std::size_t>(j)] = std::sqrt(s / static_cast<double>(hop));
    }
    return r;
}

// 20·log10(sqrt(mean(x ** 2)) + 1e-12) sobre [de, ate) de um sinal já filtrado.
std::optional<double> rmsDb(const std::vector<double> &x, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, static_cast<std::int64_t>(x.size()));
    ate = std::clamp<std::int64_t>(ate, de, static_cast<std::int64_t>(x.size()));
    if (ate <= de) return std::nullopt;
    double s = 0.0;
    for (std::int64_t i = de; i < ate; ++i) s += x[static_cast<std::size_t>(i)] * x[static_cast<std::size_t>(i)];
    return db(std::sqrt(s / static_cast<double>(ate - de)));
}

json percentis(const std::vector<double> &v, std::initializer_list<std::pair<const char *, double>> pedidos, bool comMaximo) {
    if (v.empty()) return nullptr;
    json o = json::object();
    for (const auto &[nome, q] : pedidos) o[nome] = percentil<double>(v, q);
    if (comMaximo) o["max"] = *std::max_element(v.begin(), v.end());
    return o;
}

// Janelas da série que cabem inteiras em [a, b), com a mesma comparação em segundos da triagem (`t >= a/sr` e `t + janela <= b/sr`).
std::vector<double> janelasDentro(const SerieDeLoudness &s, double janelaS, std::int64_t deDoAudio, std::int64_t a, std::int64_t b, double taxa) {
    std::vector<double> v;
    for (std::size_t i = 0; i < s.lufs.size(); ++i) {
        const double t = static_cast<double>(deDoAudio + static_cast<std::int64_t>(i) * s.passo) / taxa;
        if (t >= static_cast<double>(a) / taxa && t + janelaS <= static_cast<double>(b) / taxa && std::isfinite(s.lufs[i])) v.push_back(s.lufs[i]);
    }
    return v;
}

bool ehDrop(const std::string &nome) {
    std::string minusculo = nome;
    std::transform(minusculo.begin(), minusculo.end(), minusculo.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return minusculo.find("drop") != std::string::npos;
}

// Fluxo espectral relativo médio de um trecho: para cada par de quadros vizinhos (STFT de 2.048 e 512, só os quadros inteiros dentro do
// trecho), Σ max(0, |X_t| - |X_t-1|) / Σ |X_t-1|. Não depende do ganho. A triagem não mediu: é a definição da Q1 para o Δ fluxo do drop.
std::optional<double> fluxoEspectral(const std::vector<float> &x) {
    if (x.size() < static_cast<std::size_t>(N_FFT_DO_FLUXO * 2)) return std::nullopt;
    const auto S = dsp::stft(x.data(), x.size(), N_FFT_DO_FLUXO, HOP_DO_FLUXO);
    std::vector<std::size_t> inteiros;  // quadro t centrado em t·hop: inteiro no trecho se t·hop ± n_fft/2 cabe nele
    for (std::size_t t = 0; t < S.quadros; ++t) {
        const auto centro = static_cast<std::int64_t>(t) * HOP_DO_FLUXO;
        if (centro - N_FFT_DO_FLUXO / 2 >= 0 && centro + N_FFT_DO_FLUXO / 2 <= static_cast<std::int64_t>(x.size())) inteiros.push_back(t);
    }
    if (inteiros.size() < 2) return std::nullopt;
    double soma = 0.0;
    std::size_t pares = 0;
    for (std::size_t k = 1; k < inteiros.size(); ++k) {
        double subida = 0.0, anterior = 0.0;
        for (std::size_t f = 0; f < S.frequencias; ++f) {
            const double agora = std::abs(S.em(f, inteiros[k])), antes = std::abs(S.em(f, inteiros[k - 1]));
            subida += std::max(0.0, agora - antes);
            anterior += antes;
        }
        if (anterior > 0.0) {
            soma += subida / anterior;
            ++pares;
        }
    }
    return pares == 0 ? std::nullopt : std::optional<double>(soma / static_cast<double>(pares));
}

// m6: queda do envelope da voz (blocos de 2 ms, em dB) a ±6 ms de cada emenda de compasso dentro da seção, contra a mediana do redor
// (8 a 30 blocos de cada lado); a emenda não conta quando o redor está 30 dB abaixo do P95 do envelope da seção.
std::vector<double> quedasNasEmendas(const Audio &voz, const GradeDeMedicao &g, const SecaoDeMedicao &s, std::int64_t a, std::int64_t b) {
    const std::int64_t hop = std::max<std::int64_t>(1, inteiro(HOP_DO_ENVELOPE_S * voz.taxa));
    const auto m = mono(voz, a, b);
    const auto rms = rmsPorJanela(m, hop);
    std::vector<double> env(rms.size());
    for (std::size_t i = 0; i < rms.size(); ++i) env[i] = 20.0 * std::log10(rms[i] + PISO_ENVELOPE);
    std::vector<double> quedas;
    if (env.empty()) return quedas;
    const double referencia = percentil<double>(env, 95.0);
    const auto n = static_cast<std::int64_t>(env.size());
    for (int k = 1; k < s.compassos; ++k) {
        const std::int64_t bk = (g.amostra(s.inicio + k) - a) / hop;
        if (bk - AO_REDOR_FIM < 0 || bk + AO_REDOR_FIM > n) continue;
        std::vector<double> redor(env.begin() + bk - AO_REDOR_FIM, env.begin() + bk - AO_REDOR_INICIO);
        redor.insert(redor.end(), env.begin() + bk + AO_REDOR_INICIO, env.begin() + bk + AO_REDOR_FIM);
        const double meio = mediana<double>(redor);
        if (meio < referencia - VOZ_QUIETA_DB) continue;
        const double minimo = *std::min_element(env.begin() + bk - PERTO_DA_EMENDA, env.begin() + bk + PERTO_DA_EMENDA + 1);
        quedas.push_back(minimo - meio);
    }
    return quedas;
}

// Ataques da voz (m2: onset_strength com hop de 64 a 22.050 Hz, onset_detect e onset_backtrack), em segundos.
std::vector<double> ataquesDaVoz(const Audio &voz, const Cancelamento *cancelamento) {
    const Audio y = dsp::converter(voz, SR_DOS_ATAQUES, 1, cancelamento);
    librosa::OpcoesOnsetStrength forca;
    forca.sr = SR_DOS_ATAQUES;
    forca.hop_length = HOP_DOS_ATAQUES;
    const auto envelope = librosa::onset_strength(y.canal(0), static_cast<std::size_t>(y.amostras), forca);
    verificar(cancelamento);
    librosa::OpcoesOnsetDetect deteccao;
    deteccao.sr = SR_DOS_ATAQUES;
    deteccao.hop_length = HOP_DOS_ATAQUES;
    const auto picos = librosa::onset_detect(envelope, deteccao);
    std::vector<double> tempos;
    if (picos.empty()) return tempos;
    for (auto q : librosa::onset_backtrack(picos, envelope)) tempos.push_back(static_cast<double>(q) * HOP_DOS_ATAQUES / SR_DOS_ATAQUES);
    return tempos;
}

// Distância (ms, com sinal) de cada ataque da seção à semicolcheia mais próxima da grade, com o swing da grade.
json atrasosDosAtaques(const std::vector<double> &tempos, const GradeDeMedicao &g, const SecaoDeMedicao &s, std::int64_t a, std::int64_t b) {
    std::vector<double> atrasos, absolutos;
    for (double t : tempos) {
        const double amostra = t * g.taxa;
        if (amostra < static_cast<double>(a) || amostra >= static_cast<double>(b)) continue;
        int k = s.inicio;
        while (k + 1 < s.inicio + s.compassos && static_cast<double>(g.amostra(k + 1)) <= amostra) ++k;
        double melhor = std::numeric_limits<double>::infinity();
        for (int passo = 0; passo <= PASSOS_POR_COMPASSO; ++passo) {
            const double alvo = passo == PASSOS_POR_COMPASSO ? static_cast<double>(g.amostra(k + 1)) : static_cast<double>(g.passo(k, passo));
            if (std::abs(amostra - alvo) < std::abs(melhor)) melhor = amostra - alvo;
        }
        atrasos.push_back(melhor / g.taxa * 1000.0);
        absolutos.push_back(std::abs(melhor) / g.taxa * 1000.0);
    }
    if (atrasos.empty()) return nullptr;
    return {{"p50", percentil<double>(absolutos, 50.0)},
            {"p90", percentil<double>(absolutos, 90.0)},
            {"mediana_com_sinal", mediana<double>(atrasos)},
            {"n", atrasos.size()}};
}

// Sinais por banda (m1): sosfilt de cada Butterworth de 4ª ordem sobre o mono inteiro da faixa medida.
std::map<std::string, std::vector<double>> sinaisPorBanda(const std::vector<float> &m, double taxa) {
    std::map<std::string, std::vector<double>> bandas;
    for (const auto &banda : BANDAS) {
        if (banda.ate >= 0.5 * taxa) continue;
        bandas.emplace(banda.nome, filtrar(dsp::butter(4, {banda.de, banda.ate}, "bandpass", taxa), m));
    }
    return bandas;
}

struct Medidor {
    const Audio &audio;
    std::int64_t de = 0, ate = 0;
    const PedidoDeMedicao &pedido;
    const Cancelamento *cancelamento = nullptr;

    std::optional<LoudnessV2> loudness;
    std::vector<float> monoInteiro;
    std::map<std::string, std::vector<double>> bandas;

    json global() {
        const bool series = pedido.pede(Metrica::momentary) || pedido.pede(Metrica::shortTerm) || pedido.pede(Metrica::lra);
        const bool picos = pedido.pede(Metrica::truePeak) || pedido.pede(Metrica::plr);
        json g = json::object();
        if (series || picos) {
            loudness = medirLoudnessV2(audio, de, ate, cancelamento);
        } else if (pedido.pede(Metrica::lufsIntegrado)) {
            loudness = LoudnessV2{};
            loudness->lufsIntegrado = lufsIntegradoDoTrecho(audio, de, ate);
        }
        verificar(cancelamento);
        if (pedido.pede(Metrica::lufsIntegrado)) g["lufs_integrado"] = opcional(loudness->lufsIntegrado);
        if (pedido.pede(Metrica::truePeak)) {
            g["pico_amostra_dbfs"] = opcional(loudness->picoAmostraDbfs);
            g["true_peak_dbtp"] = opcional(loudness->truePeakDbtp);
        }
        if (pedido.pede(Metrica::plr)) g["plr_db"] = opcional(loudness->plrDb);
        if (pedido.pede(Metrica::lra)) g["lra_lu"] = opcional(loudness->lraLu);
        if (pedido.pede(Metrica::shortTerm)) {
            json st = nullptr;
            if (loudness->shortTermP10) {
                st = {{"p10", *loudness->shortTermP10}, {"p50", *loudness->shortTermP50}, {"p95", *loudness->shortTermP95}, {"max", *loudness->shortTermMax}};
            }
            g["lufs_short_term"] = st;
        }
        if (pedido.pede(Metrica::momentary)) g["lufs_momentary_max"] = opcional(loudness->momentaryMax);
        if (pedido.pede(Metrica::bandas) || pedido.pede(Metrica::impacto)) {
            monoInteiro = mono(audio, de, ate);
            bandas = sinaisPorBanda(monoInteiro, audio.taxa);
            verificar(cancelamento);
        }
        return g;
    }

    std::pair<std::int64_t, std::int64_t> limites(const SecaoDeMedicao &s) const {
        const std::int64_t a = std::clamp<std::int64_t>(pedido.grade.amostra(s.inicio), de, ate);
        const std::int64_t b = std::clamp<std::int64_t>(pedido.grade.amostra(s.inicio + s.compassos), a, ate);
        return {a, b};
    }

    json impacto(std::size_t indice) const {
        const auto &s = pedido.secoes[indice];
        if (indice == 0 || !ehDrop(s.nome)) return nullptr;
        const auto &g = pedido.grade;
        const std::int64_t b0 = std::clamp<std::int64_t>(g.amostra(s.inicio - COMPASSOS_DO_BUILD), de, ate);
        const std::int64_t b1 = std::clamp<std::int64_t>(g.amostra(s.inicio - ULTIMO_TEMPO), b0, ate);
        const std::int64_t d0 = std::clamp<std::int64_t>(g.amostra(s.inicio), de, ate);
        const std::int64_t d1 = std::clamp<std::int64_t>(g.amostra(s.inicio + std::min<double>(COMPASSOS_DO_DROP, s.compassos)), d0, ate);
        const auto lufsBuild = lufsIntegradoDoTrecho(audio, b0, b1), lufsDrop = lufsIntegradoDoTrecho(audio, d0, d1);
        std::optional<double> deltaGrave;
        if (bandas.count("sub_20_60") && bandas.count("grave_60_120")) {
            const auto &sub = bandas.at("sub_20_60");
            const auto &grave = bandas.at("grave_60_120");
            std::vector<double> soma(sub.size());
            for (std::size_t i = 0; i < sub.size(); ++i) soma[i] = sub[i] + grave[i];
            const auto gb = rmsDb(soma, b0 - de, b1 - de), gd = rmsDb(soma, d0 - de, d1 - de);
            if (gb && gd) deltaGrave = *gd - *gb;
        }
        const auto fb = fluxoEspectral(std::vector<float>(monoInteiro.begin() + (b0 - de), monoInteiro.begin() + (b1 - de)));
        const auto fd = fluxoEspectral(std::vector<float>(monoInteiro.begin() + (d0 - de), monoInteiro.begin() + (d1 - de)));
        return {{"delta_momentary_lu", lufsBuild && lufsDrop ? json(*lufsDrop - *lufsBuild) : json(nullptr)},
                {"delta_grave_db", opcional(deltaGrave)},
                {"delta_fluxo", fb && fd ? json(*fd - *fb) : json(nullptr)}};
    }

    // As métricas de seção que valem para qualquer áudio. `voz` é o áudio das emendas e dos ataques (o próprio, no rm_medir_audio).
    json secao(std::size_t indice, const Audio *voz, const std::vector<double> *ataques) const {
        const auto &s = pedido.secoes[indice];
        const auto [a, b] = limites(s);
        json o = {{"nome", s.nome}, {"compassos", s.compassos}, {"inicio_s", static_cast<double>(a) / audio.taxa},
                  {"fim_s", static_cast<double>(b) / audio.taxa}};
        if (pedido.pede(Metrica::lufsIntegrado)) o["lufs_integrado"] = opcional(lufsIntegradoDoTrecho(audio, a, b));
        if (pedido.pede(Metrica::shortTerm) && loudness) {
            o["lufs_short_term"] = percentis(janelasDentro(loudness->shortTerm, JANELA_SHORT_TERM_S, de, a, b, audio.taxa), {{"p10", 10.0}, {"p50", 50.0}}, true);
        }
        if (pedido.pede(Metrica::momentary) && loudness) {
            const auto m = janelasDentro(loudness->momentary, JANELA_MOMENTARY_S, de, a, b, audio.taxa);
            std::optional<double> maior;
            for (double v : m)
                if (std::isfinite(v)) maior = maior ? std::max(*maior, v) : v;
            o["lufs_momentary_max"] = opcional(maior);
        }
        if (pedido.pede(Metrica::bandas)) {
            json bd = json::object();
            for (const auto &banda : BANDAS) {
                const auto it = bandas.find(banda.nome);
                bd[banda.nome] = it == bandas.end() ? json(nullptr) : opcional(rmsDb(it->second, a - de, b - de));
            }
            o["bandas_db"] = std::move(bd);
        }
        if (pedido.pede(Metrica::impacto)) o["impacto"] = impacto(indice);
        if (pedido.pede(Metrica::emendas)) {
            json mediana_ = nullptr;
            std::size_t n = 0;
            if (voz && s.temVoz) {
                const auto quedas = quedasNasEmendas(*voz, pedido.grade, s, a, b);
                n = quedas.size();
                if (!quedas.empty()) mediana_ = mediana<double>(quedas);
            }
            o["emendas_queda_db_mediana"] = mediana_;
            o["emendas_n"] = n;
        }
        if (pedido.pede(Metrica::ataques)) o["voz_ataques_atraso_ms"] = voz && ataques && s.temVoz ? atrasosDosAtaques(*ataques, pedido.grade, s, a, b) : json(nullptr);
        return o;
    }
};

json medirComMedidor(Medidor &medidor, const Audio *voz) {
    json saida = {{"versao", 1}};
    saida["global"] = medidor.global();
    std::vector<double> ataques;
    const bool temSecoes = medidor.pedido.temGrade && !medidor.pedido.secoes.empty();
    if (temSecoes && voz && medidor.pedido.pede(Metrica::ataques)) ataques = ataquesDaVoz(*voz, medidor.cancelamento);
    json secoes = json::array();
    if (temSecoes) {
        for (std::size_t i = 0; i < medidor.pedido.secoes.size(); ++i) {
            verificar(medidor.cancelamento);
            secoes.push_back(medidor.secao(i, voz, &ataques));
        }
    }
    saida["secoes"] = std::move(secoes);
    return saida;
}

const Audio *bus(const EntradaDasMetricasDoRender &e, std::string_view nome) {
    for (const auto &[n, a] : e.buses)
        if (n == nome) return a;
    return nullptr;
}

Audio somaDeBuses(const EntradaDasMetricasDoRender &e, const std::vector<std::string_view> &nomes, bool exceto) {
    Audio soma(2, e.master->amostras, e.sr);
    bool algum = false;
    for (const auto &[nome, a] : e.buses) {
        const bool listado = std::ranges::find(nomes, std::string_view(nome)) != nomes.end();
        if (listado == exceto || !a) continue;
        algum = true;
        for (std::int32_t c = 0; c < std::min(2, a->canais); ++c) {
            float *s = soma.canal(c);
            const float *x = a->canal(c);
            for (std::int64_t i = 0; i < std::min(soma.amostras, a->amostras); ++i) s[i] = s[i] + x[i];
        }
    }
    if (!algum) return Audio();
    return soma;
}

// m7: redução de ganho do limiter por janela de 10 ms (envelope da entrada do limiter menos o do master), nas janelas a até 30 dB do
// maior nível de entrada da seção. A compensação da segunda passada do master volta somada, para medir só o que o limiter tirou.
json reducaoDoLimiter(const EntradaDasMetricasDoRender &e, std::int64_t a, std::int64_t b) {
    const std::int64_t hop = inteiro(JANELA_DO_GRAVE_S * e.sr);
    const auto ent = rmsPorJanela(mono(*e.preLimiter, a, b), hop);
    const auto sai = rmsPorJanela(mono(*e.master, a, b), hop);
    if (ent.empty()) return nullptr;
    double maior = -std::numeric_limits<double>::infinity();
    for (double v : ent) maior = std::max(maior, db(v));
    std::vector<double> reducao;
    for (std::size_t i = 0; i < ent.size() && i < sai.size(); ++i) {
        if (!(db(ent[i]) > maior - FAIXA_ATIVA_LIMITER_DB)) continue;
        reducao.push_back(std::max(0.0, db(ent[i]) - db(sai[i]) + e.compensacaoDb));
    }
    return percentis(reducao, {{"p50", 50.0}, {"p95", 95.0}}, true);
}

void medirGrave(const EntradaDasMetricasDoRender &e, std::int64_t a, std::int64_t b, json &o) {
    const auto passaBaixa = dsp::butter(4, {CORTE_DO_GRAVE_HZ}, "lowpass", e.sr);
    {
        const auto pre = mono(*e.preLimiter, a, b);
        const auto grave = filtrar(passaBaixa, pre);
        double picoGrave = 0.0, picoTotal = 0.0;
        for (double v : grave) picoGrave = std::max(picoGrave, std::abs(v));
        for (float v : pre) picoTotal = std::max(picoTotal, static_cast<double>(std::abs(v)));
        o["pico_pre_limiter_dbfs"] = db(picoDeAmostra(*e.preLimiter, a, b));
        o["grave_parcela_do_pico"] = pre.empty() ? json(nullptr) : json(picoGrave / (picoTotal + PISO_DB));
    }
    const Audio *bateria = bus(e, "bateria");
    const Audio *baixo = bus(e, "baixo");
    if (!bateria || !baixo) {
        o["grave_kick_808_juntos_frac"] = nullptr;
        o["grave_rms_db"] = {{"kick", nullptr}, {"808", nullptr}, {"soma", nullptr}};
        o["grave_soma_menos_808_db"] = nullptr;
        return;
    }
    const std::int64_t hop = inteiro(JANELA_DO_GRAVE_S * e.sr);
    const auto gk = rmsPorJanela(filtrar(passaBaixa, mono(*bateria, a, b)), hop);
    const auto gb = rmsPorJanela(filtrar(passaBaixa, mono(*baixo, a, b)), hop);
    std::vector<float> soma(static_cast<std::size_t>(std::max<std::int64_t>(0, b - a)));
    for (std::int64_t i = a; i < b; ++i) {
        float s = 0.0f;
        for (std::int32_t c = 0; c < 2; ++c) s += bateria->canal(c)[i] + baixo->canal(c)[i];
        soma[static_cast<std::size_t>(i - a)] = s / 2.0f;
    }
    const auto gs = rmsPorJanela(filtrar(passaBaixa, soma), hop);
    auto maximoDb = [](const std::vector<double> &v) {
        double m = -std::numeric_limits<double>::infinity();
        for (double x : v) m = std::max(m, db(x));
        return m;
    };
    const double mk = maximoDb(gk), mb = maximoDb(gb);
    std::size_t juntos = 0;
    for (std::size_t i = 0; i < gk.size() && i < gb.size(); ++i) {
        const bool kick = db(gk[i]) > mk - FAIXA_ATIVA_GRAVE_DB && db(gk[i]) > SILENCIO_DB;
        const bool b808 = db(gb[i]) > mb - FAIXA_ATIVA_GRAVE_DB && db(gb[i]) > SILENCIO_DB;
        if (kick && b808) ++juntos;
    }
    auto rmsDaSerie = [](const std::vector<double> &v) {
        double s = 0.0;
        for (double x : v) s += x * x;
        return v.empty() ? std::optional<double>() : dbOuNada(std::sqrt(s / static_cast<double>(v.size())));
    };
    const auto rk = rmsDaSerie(gk), rb = rmsDaSerie(gb), rs = rmsDaSerie(gs);
    o["grave_kick_808_juntos_frac"] = gk.empty() ? json(nullptr) : json(static_cast<double>(juntos) / static_cast<double>(std::min(gk.size(), gb.size())));
    o["grave_rms_db"] = {{"kick", opcional(rk)}, {"808", opcional(rb)}, {"soma", opcional(rs)}};
    o["grave_soma_menos_808_db"] = rs && rb ? json(*rs - *rb) : json(nullptr);
}

// m7: voz contra o resto em 1,6–4 kHz, por compasso da seção (null onde a voz não soa).
json smrPorCompasso(const EntradaDasMetricasDoRender &e, const Audio &resto, std::int64_t a, std::int64_t b, int compassos) {
    const Audio *vocal = bus(e, "vocal");
    if (!vocal || resto.amostras == 0) return nullptr;
    const auto sos = dsp::butter(4, {calibraveis::PRESENCA_DE_HZ, calibraveis::PRESENCA_ATE_HZ}, "bandpass", e.sr);
    const auto pv = filtrar(sos, mono(*vocal, a, b));
    const auto pr = filtrar(sos, mono(resto, a, b));
    const double compasso = 240.0 / e.plano->bpm * e.sr;
    json lista = json::array();
    const auto n = static_cast<std::int64_t>(pv.size());
    for (int k = 0; k < compassos; ++k) {
        const std::int64_t i0 = std::min<std::int64_t>(static_cast<std::int64_t>(std::nearbyint(k * compasso)), n);
        const std::int64_t i1 = std::min<std::int64_t>(static_cast<std::int64_t>(std::nearbyint((k + 1) * compasso)), n);
        if (i1 <= i0) {
            lista.push_back(nullptr);
            continue;
        }
        double ev = 0.0, er = 0.0;
        for (std::int64_t i = i0; i < i1; ++i) {
            ev += pv[static_cast<std::size_t>(i)] * pv[static_cast<std::size_t>(i)];
            er += pr[static_cast<std::size_t>(i)] * pr[static_cast<std::size_t>(i)];
        }
        ev /= static_cast<double>(i1 - i0);
        er /= static_cast<double>(i1 - i0);
        lista.push_back(ev > 1e-9 ? json(10.0 * std::log10(ev / (er + PISO_DB))) : json(nullptr));
    }
    return lista;
}

double rmsDoTrecho(const Audio &a, std::int64_t de, std::int64_t ate) {
    de = std::clamp<std::int64_t>(de, 0, a.amostras);
    ate = std::clamp<std::int64_t>(ate, de, a.amostras);
    if (ate <= de) return 0.0;
    double s = 0.0;
    for (std::int32_t c = 0; c < a.canais; ++c)
        for (std::int64_t i = de; i < ate; ++i) s += static_cast<double>(a.canal(c)[i]) * a.canal(c)[i];
    return std::sqrt(s / static_cast<double>((ate - de) * std::max(1, a.canais)));
}

// Croma médio de cada compasso (chroma_cqt sem normalizar, afinação 0, hop de 512 a 22.050 Hz).
struct CromaPorCompasso {
    librosa::MatrizFloat croma;
    bool vazio = true;
};
CromaPorCompasso croma(const Audio &a, const Cancelamento *cancelamento) {
    CromaPorCompasso r;
    if (a.amostras == 0) return r;
    const Audio y = dsp::converter(a, SR_DOS_ATAQUES, 1, cancelamento);
    librosa::OpcoesChromaCqt op;
    op.sr = SR_DOS_ATAQUES;
    op.hop_length = HOP_DO_CROMA;
    op.normalizar = false;
    op.tuning = 0.0;
    r.croma = librosa::chroma_cqt(y.canal(0), static_cast<std::size_t>(y.amostras), op);
    r.vazio = false;
    return r;
}

std::array<double, 12> mediaDoCroma(const CromaPorCompasso &c, double de, double ate) {
    std::array<double, 12> m{};
    if (c.vazio || c.croma.colunas == 0) return m;
    const auto f0 = std::min<std::size_t>(static_cast<std::size_t>(std::floor(de * SR_DOS_ATAQUES / HOP_DO_CROMA)), c.croma.colunas - 1);
    const auto f1 = std::clamp<std::size_t>(static_cast<std::size_t>(std::floor(ate * SR_DOS_ATAQUES / HOP_DO_CROMA)), f0 + 1, c.croma.colunas);
    for (std::size_t k = 0; k < 12; ++k) {
        double s = 0.0;
        for (std::size_t t = f0; t < f1; ++t) s += c.croma.em(k, t);
        m[k] = s / static_cast<double>(f1 - f0);
    }
    return m;
}

// Choque por compasso entre a voz e as camadas novas com altura (baixo e 808, sintes e chops): com os dois cromas médios do compasso
// normalizados para soma 1, Σ_i voz[i] · (novas[i + 1] + novas[i - 1]), a fração da energia em segundas menores. 0 é nenhum choque, 1
// é tudo a meio tom. A triagem mediu só o 808 contra a classe mais forte da voz; esta é a definição contínua da Q1.
json choquePorCompasso(const EntradaDasMetricasDoRender &e, const CromaPorCompasso &voz, const CromaPorCompasso &novas, const Audio *vocal,
                       const Audio &audioNovas, const GradeDeMedicao &g, const SecaoDeMedicao &s) {
    if (!vocal || audioNovas.amostras == 0 || !s.temVoz) return nullptr;
    json lista = json::array();
    for (int k = 0; k < s.compassos; ++k) {
        const std::int64_t a = g.amostra(s.inicio + k), b = g.amostra(s.inicio + k + 1);
        if (rmsDoTrecho(*vocal, a, b) < RMS_MINIMO_DO_CHOQUE || rmsDoTrecho(audioNovas, a, b) < RMS_MINIMO_DO_CHOQUE) {
            lista.push_back(nullptr);
            continue;
        }
        auto cv = mediaDoCroma(voz, static_cast<double>(a) / e.sr, static_cast<double>(b) / e.sr);
        auto cn = mediaDoCroma(novas, static_cast<double>(a) / e.sr, static_cast<double>(b) / e.sr);
        double sv = 0.0, sn = 0.0;
        for (int i = 0; i < 12; ++i) {
            sv += cv[static_cast<std::size_t>(i)];
            sn += cn[static_cast<std::size_t>(i)];
        }
        if (!(sv > 0.0) || !(sn > 0.0)) {
            lista.push_back(nullptr);
            continue;
        }
        double choque = 0.0;
        for (int i = 0; i < 12; ++i) {
            const double vizinhos = cn[static_cast<std::size_t>((i + 1) % 12)] + cn[static_cast<std::size_t>((i + 11) % 12)];
            choque += (cv[static_cast<std::size_t>(i)] / sv) * (vizinhos / sn);
        }
        lista.push_back(choque);
    }
    return lista;
}

}  // namespace

std::int64_t GradeDeMedicao::amostra(double compasso) const {
    if (inicioS == 0.0) return static_cast<std::int64_t>(std::nearbyint(compasso * 240.0 / bpm * taxa));  // a conta da `Grade` do render
    return static_cast<std::int64_t>(std::nearbyint(inicioS * taxa + compasso * 240.0 / bpm * taxa));
}

std::int64_t GradeDeMedicao::passo(int compasso, int passo_) const {
    const double atraso = ((passo_ & 1) != 0) ? swing : 0.0;
    return amostra(static_cast<double>(compasso) + (static_cast<double>(passo_) + atraso) / static_cast<double>(PASSOS_POR_COMPASSO));
}

std::optional<Metrica> metricaPeloNome(std::string_view nome) {
    static const std::pair<std::string_view, Metrica> nomes[] = {
        {"lufs_integrado", Metrica::lufsIntegrado}, {"momentary", Metrica::momentary}, {"short_term", Metrica::shortTerm},
        {"true_peak", Metrica::truePeak}, {"plr", Metrica::plr}, {"lra", Metrica::lra}, {"bandas", Metrica::bandas},
        {"impacto", Metrica::impacto}, {"emendas", Metrica::emendas}, {"ataques", Metrica::ataques}};
    for (const auto &[n, m] : nomes)
        if (n == nome) return m;
    return std::nullopt;
}

bool PedidoDeMedicao::pede(Metrica m) const { return std::ranges::find(metricas, m) != metricas.end(); }

json medirAudio(const Audio &audio, const PedidoDeMedicao &pedido, const Cancelamento *cancelamento) {
    Medidor medidor{audio, 0, audio.amostras, pedido, cancelamento};
    return medirComMedidor(medidor, &audio);
}

json medirRender(const EntradaDasMetricasDoRender &e, const Cancelamento *cancelamento) {
    PedidoDeMedicao pedido;
    pedido.metricas = {Metrica::lufsIntegrado, Metrica::momentary, Metrica::shortTerm, Metrica::truePeak, Metrica::plr,
                       Metrica::lra, Metrica::bandas, Metrica::impacto, Metrica::emendas, Metrica::ataques};
    pedido.grade = GradeDeMedicao{e.plano->bpm, 0.0, static_cast<double>(e.sr), e.plano->swing};
    pedido.temGrade = true;
    int inicio = 0;
    for (const auto &s : e.plano->secoes) {
        pedido.secoes.push_back({s.nome, inicio, s.compassos, s.vocal != ModoVocal::nenhum});
        inicio += s.compassos;
    }

    const Audio *vocal = bus(e, "vocal");
    Medidor medidor{*e.master, 0, std::min(e.fimMusical, e.master->amostras), pedido, cancelamento};
    json saida = {{"versao", 1}};
    saida["global"] = medidor.global();
    saida["global"]["limiter_compensacao_db"] = e.compensacaoDb;
    std::vector<double> ataques;
    if (vocal) ataques = ataquesDaVoz(*vocal, cancelamento);
    verificar(cancelamento);

    const Audio resto = somaDeBuses(e, {"vocal"}, true);
    const Audio novas = somaDeBuses(e, {"baixo", "sintes", "chops"}, false);
    const CromaPorCompasso cromaDaVoz = vocal ? croma(*vocal, cancelamento) : CromaPorCompasso{};
    verificar(cancelamento);
    const CromaPorCompasso cromaDasNovas = croma(novas, cancelamento);
    verificar(cancelamento);

    json secoes = json::array();
    for (std::size_t i = 0; i < pedido.secoes.size(); ++i) {
        verificar(cancelamento);
        const auto &s = pedido.secoes[i];
        json o = medidor.secao(i, vocal, &ataques);
        const auto [a, b] = medidor.limites(s);
        o["limiter_reducao_db"] = e.preLimiter ? reducaoDoLimiter(e, a, b) : json(nullptr);
        if (e.preLimiter) medirGrave(e, a, b, o);
        json porBus = json::object();
        for (const auto &[nome, audio] : e.buses) {
            porBus[nome] = audio && b - a > static_cast<std::int64_t>(0.5 * e.sr) ? opcional(lufsIntegradoDoTrecho(*audio, a, b)) : json(nullptr);
        }
        o["lufs_por_bus"] = std::move(porBus);
        o["smr_presenca_db_por_compasso"] = smrPorCompasso(e, resto, a, b, s.compassos);
        o["choque_por_compasso"] = choquePorCompasso(e, cromaDaVoz, cromaDasNovas, vocal, novas, pedido.grade, s);
        secoes.push_back(std::move(o));
    }
    saida["secoes"] = std::move(secoes);
    return saida;
}

}  // namespace remix::v2
