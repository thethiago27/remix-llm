#include "analise/detalhes.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <numeric>

#include "analise/grade.hpp"
#include "analise/harmonia.hpp"
#include "analise/key_accumulator.hpp"
#include "analise/smart_tempo.hpp"
#include "analise/viterbi_harmonia.hpp"
#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "dsp/reamostragem.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/cqt.hpp"
#include "librosa/espectral.hpp"
#include "librosa/pyin.hpp"

namespace remix::analise {
namespace {

using nlohmann::json;

constexpr double MARGEM_DO_HPSS_DOS_DETALHES = 3.0;  // a mesma do `_harmonico` da análise e da triagem
constexpr int BINS_POR_OITAVA_DA_AFINACAO = 60;      // m5: estimate_tuning com 60 bins por oitava (20 cents por bin)
constexpr int COMPASSOS_POR_BLOCO = 8;
constexpr int ATRASO_MAXIMO_MS = 80;                 // m2b: atrasos de -80 a +80 ms, de 1 em 1
constexpr double JANELA_DA_ENERGIA_S = 0.005;
constexpr double JANELA_DO_PICO_S = 0.002;
constexpr double ANTES_DO_TEMPO_S = 0.01, DEPOIS_DO_TEMPO_S = 0.03;  // m2b: força do grave em [i - 10 ms, i + 30 ms)
constexpr double FMIN_DO_BAIXO = 28.0, FMAX_DO_BAIXO = 220.0;       // m4: pYIN do stem de baixo
constexpr int QUADRO_DO_BAIXO = 4096, HOP_DO_BAIXO = 512;
constexpr int QUADROS_MINIMOS_DO_BAIXO = 5;
constexpr double HOP_DA_VOZ_S = 0.01;     // `_DetectorDePausas`: envelope de 10 ms
using calibraveis::LIMIAR_DA_VOZ_DB;  // limiar 24 dB abaixo do P95
using calibraveis::PAUSA_MINIMA_S;

void verificar(const ContextoDaAnalise &ctx) {
    if (ctx.cancelamento) ctx.cancelamento->verificar();
}
void informar(const ContextoDaAnalise &ctx, double fracao) {
    if (ctx.progresso) ctx.progresso->informar(fracao, "detalhes da análise");
}

std::vector<float> para_22050(const Audio &a, const ContextoDaAnalise &ctx) {
    const Audio r = dsp::converter(a, SR_ANALISE, 1, ctx.cancelamento);
    return std::vector<float>(r.canal(0), r.canal(0) + r.amostras);
}

// sf.read(..., always_2d=True).mean(axis=1): a média dos canais em float64.
std::vector<double> mono64(const Audio &a) {
    std::vector<double> m(static_cast<std::size_t>(a.amostras), 0.0);
    for (std::int64_t i = 0; i < a.amostras; ++i) {
        double s = 0.0;
        for (std::int32_t c = 0; c < a.canais; ++c) s += static_cast<double>(a.canal(c)[i]);
        m[static_cast<std::size_t>(i)] = s / static_cast<double>(std::max(1, a.canais));
    }
    return m;
}

std::vector<int> tres_mais_fortes(const std::array<double, 12> &croma) {
    std::array<int, 12> ordem{};
    std::iota(ordem.begin(), ordem.end(), 0);
    std::stable_sort(ordem.begin(), ordem.end(), [&](int a, int b) { return croma[static_cast<std::size_t>(a)] > croma[static_cast<std::size_t>(b)]; });
    return {ordem[0], ordem[1], ordem[2]};
}

// m2b: derivada positiva do log da energia (média móvel de 5 ms) do sinal filtrado de ida e volta.
std::vector<double> envelope_de_ataque(const std::vector<double> &x, double sr, const dsp::Sos &sos) {
    const auto y = dsp::sosfiltfilt(sos, x.data(), x.size());
    const auto n = static_cast<std::int64_t>(y.size());
    const std::int64_t janela = std::max<std::int64_t>(1, static_cast<std::int64_t>(JANELA_DA_ENERGIA_S * sr));
    // np.convolve(y ** 2, ones(janela) / janela, "same"): a soma de y² em [i - (janela - 1 - (janela - 1) // 2), i + (janela - 1) // 2]
    const std::int64_t depois = (janela - 1) / 2, antes = janela - 1 - depois;
    std::vector<double> quadrado(y.size());
    for (std::size_t i = 0; i < y.size(); ++i) quadrado[i] = y[i] * y[i];
    std::vector<double> envelope(y.size());
    double soma = 0.0, anterior = 0.0;
    for (std::int64_t i = 0; i < n; ++i) {
        const std::int64_t de = std::max<std::int64_t>(0, i - antes), ate = std::min<std::int64_t>(n, i + depois + 1);
        if (i % 1024 == 0) {  // soma recalculada de tempos em tempos, para o erro da janela deslizante não acumular
            soma = 0.0;
            for (std::int64_t t = de; t < ate; ++t) soma += quadrado[static_cast<std::size_t>(t)];
        } else {
            if (i + depois < n) soma += quadrado[static_cast<std::size_t>(i + depois)];
            if (i - antes - 1 >= 0) soma -= quadrado[static_cast<std::size_t>(i - antes - 1)];
        }
        const double log_e = std::log10(std::max(0.0, soma) / static_cast<double>(janela) + 1e-10);
        envelope[static_cast<std::size_t>(i)] = i == 0 ? 0.0 : std::max(0.0, log_e - anterior);
        anterior = log_e;
    }
    return envelope;
}

// m2b: o atraso (-80 a +80 ms) que maximiza a média dos picos do envelope (±2 ms) nas posições da grade, e o contraste com a mediana.
std::pair<double, double> melhor_atraso(const std::vector<double> &onset, double sr, const std::vector<double> &posicoes) {
    const auto n = static_cast<std::int64_t>(onset.size());
    const auto meia = static_cast<std::int64_t>(JANELA_DO_PICO_S * sr);
    std::vector<double> valores;
    for (int atraso = -ATRASO_MAXIMO_MS; atraso <= ATRASO_MAXIMO_MS; ++atraso) {
        double soma = 0.0;
        std::int64_t contados = 0;
        for (double p : posicoes) {
            const auto i = static_cast<std::int64_t>(std::nearbyint((p + atraso / 1000.0) * sr));
            if (i < 0 || i >= n) continue;
            double maior = 0.0;
            for (std::int64_t k = std::max<std::int64_t>(i - meia, 0); k < std::min<std::int64_t>(i + meia + 1, n); ++k) maior = std::max(maior, onset[static_cast<std::size_t>(k)]);
            soma += maior;
            ++contados;
        }
        valores.push_back(contados == 0 ? 0.0 : soma / static_cast<double>(contados));
    }
    const auto melhor = static_cast<std::size_t>(std::max_element(valores.begin(), valores.end()) - valores.begin());
    const double contraste = valores[melhor] / (mediana<double>(valores) + 1e-12);
    return {static_cast<double>(static_cast<int>(melhor) - ATRASO_MAXIMO_MS), contraste};
}

// O tom pelo mesmo sinal da análise (harmônico da harmonia mais o da base), com os 3 melhores candidatos, a margem e as classes fortes.
json tom(const librosa::MatrizFloat &croma_do_tom, const std::vector<float> *harmonico_da_voz) {
    const auto croma = croma_medio(croma_do_tom);
    const auto correlacoes = correlacoes_do_tom(croma);
    std::array<int, 24> ordem{};
    std::iota(ordem.begin(), ordem.end(), 0);
    std::stable_sort(ordem.begin(), ordem.end(), [&](int a, int b) { return correlacoes[static_cast<std::size_t>(a)] > correlacoes[static_cast<std::size_t>(b)]; });
    json candidatos = json::array();
    for (int k = 0; k < 3; ++k) {
        const int i = ordem[static_cast<std::size_t>(k)];
        candidatos.push_back({{"tonica", i % 12}, {"modo", i < 12 ? "maior" : "menor"}, {"r", correlacoes[static_cast<std::size_t>(i)]}});
    }
    json t = {{"candidatos", candidatos},
              {"margem", correlacoes[static_cast<std::size_t>(ordem[0])] - correlacoes[static_cast<std::size_t>(ordem[1])]},
              {"classes_fortes_harmonia", tres_mais_fortes(croma)}};
    t["classes_fortes_voz"] = harmonico_da_voz ? json(tres_mais_fortes(croma_medio(*harmonico_da_voz))) : json(nullptr);
    return t;
}

double afinacao_cents(const std::vector<float> &y) {
    const double bins = librosa::estimate_tuning(y.data(), y.size(), SR_ANALISE, BINS_POR_OITAVA_DA_AFINACAO);
    return bins * 1200.0 / BINS_POR_OITAVA_DA_AFINACAO;
}

// m2b: blocos de 8 compassos (o último pode ser menor) com o atraso e o contraste do agudo da bateria (caixa e chimbal, em colcheias), do
// grave (semínimas) e da voz (semicolcheias), e a força do grave em cada tempo do compasso, normalizada pelo maior.
json grade(const std::vector<double> &bateria, const std::vector<double> *voz, double sr, const std::vector<double> &inicios,
           const ContextoDaAnalise &ctx, std::vector<double> *onGraveOut = nullptr, std::vector<double> *onAgudoOut = nullptr) {
    const auto on_grave = envelope_de_ataque(bateria, sr, dsp::butter(4, {120.0}, "lowpass", sr));
    verificar(ctx);
    const auto on_agudo = envelope_de_ataque(bateria, sr, dsp::butter(4, {2000.0}, "highpass", sr));
    verificar(ctx);
    std::vector<double> on_voz;
    if (voz) on_voz = envelope_de_ataque(*voz, sr, dsp::butter(4, {300.0, 3000.0}, "bandpass", sr));
    verificar(ctx);
    const int compassos = static_cast<int>(inicios.size()) - 1;
    json blocos = json::array();
    for (int k0 = 0; k0 < compassos; k0 += COMPASSOS_POR_BLOCO) {
        const int k1 = std::min(k0 + COMPASSOS_POR_BLOCO, compassos);
        std::vector<double> seminimas, colcheias, semicolcheias;
        for (int k = k0; k < k1; ++k) {
            const double ini = inicios[static_cast<std::size_t>(k)], dur = inicios[static_cast<std::size_t>(k) + 1] - ini;
            for (int q = 0; q < 4; ++q) seminimas.push_back(ini + q * dur / 4);
            for (int q = 0; q < 8; ++q) colcheias.push_back(ini + q * dur / 8);
            for (int q = 0; q < 16; ++q) semicolcheias.push_back(ini + q * dur / 16);
        }
        const auto [g, cg] = melhor_atraso(on_grave, sr, seminimas);
        const auto [a, ca] = melhor_atraso(on_agudo, sr, colcheias);
        json bloco = {{"compassos", {k0, k1 - 1}}, {"atraso_ms", a}, {"contraste", ca}, {"grave", {{"atraso_ms", g}, {"contraste", cg}}}};
        if (voz) {
            const auto [v, cv] = melhor_atraso(on_voz, sr, semicolcheias);
            bloco["voz"] = {{"atraso_ms", v}, {"contraste", cv}};
        } else {
            bloco["voz"] = nullptr;
        }
        blocos.push_back(std::move(bloco));
    }
    std::array<double, 4> forca{};
    const auto n = static_cast<std::int64_t>(on_grave.size());
    const auto antes = static_cast<std::int64_t>(ANTES_DO_TEMPO_S * sr), depois = static_cast<std::int64_t>(DEPOIS_DO_TEMPO_S * sr);
    for (int k = 0; k < compassos; ++k) {
        const double ini = inicios[static_cast<std::size_t>(k)], dur = inicios[static_cast<std::size_t>(k) + 1] - ini;
        for (int q = 0; q < 4; ++q) {
            const auto i = static_cast<std::int64_t>(std::nearbyint((ini + q * dur / 4) * sr));
            if (i < 0 || i >= n) continue;
            double maior = 0.0;
            for (std::int64_t t = std::max<std::int64_t>(i - antes, 0); t < std::min(i + depois, n); ++t) maior = std::max(maior, on_grave[static_cast<std::size_t>(t)]);
            forca[static_cast<std::size_t>(q)] += maior;
        }
    }
    const double maior = *std::max_element(forca.begin(), forca.end());
    json porTempo = json::array();
    for (double f : forca) porTempo.push_back(maior > 0.0 ? f / maior : 0.0);
    if (onGraveOut) *onGraveOut = on_grave;
    if (onAgudoOut) *onAgudoOut = on_agudo;
    return {{"blocos", std::move(blocos)}, {"forca_grave_por_tempo", std::move(porTempo)}};
}

// m4: o pYIN do stem de baixo como segundo estimador. Por compasso, a classe da mediana do f0 sonoro (com pelo menos 5 quadros) e a confiança na
// nota da análise: a fração dos quadros do compasso que soam nessa classe.
json baixo(const std::vector<float> &base, const Analise &analise) {
    librosa::OpcoesPyin op;
    op.fmin = FMIN_DO_BAIXO;
    op.fmax = FMAX_DO_BAIXO;
    op.sr = SR_ANALISE;
    op.frame_length = QUADRO_DO_BAIXO;
    op.hop_length = HOP_DO_BAIXO;
    const auto r = librosa::pyin(base.data(), base.size(), op);
    const auto &inicios = analise.iniciosCompasso;
    json lista = json::array();
    for (std::size_t k = 0; k + 1 < inicios.size(); ++k) {
        std::vector<double> midi;
        std::size_t quadros = 0;
        for (std::size_t i = 0; i < r.f0.size(); ++i) {
            const double t = librosa::frames_to_time(static_cast<std::int64_t>(i), SR_ANALISE, HOP_DO_BAIXO);
            if (t < inicios[k] || t >= inicios[k + 1]) continue;
            ++quadros;
            if (r.voiced_flag[i] && std::isfinite(r.f0[i])) midi.push_back(librosa::hz_to_midi(r.f0[i]));
        }
        const int daAnalise = k < analise.notasBaixo.size() ? analise.notasBaixo[k] : -1;
        int alternativo = -1;
        if (midi.size() >= QUADROS_MINIMOS_DO_BAIXO) alternativo = static_cast<int>(std::nearbyint(mediana<double>(midi))) % 12;
        json confianca = nullptr;
        if (daAnalise >= 0 && quadros > 0) {
            std::size_t iguais = 0;
            for (double m : midi)
                if (static_cast<int>(std::nearbyint(m)) % 12 == daAnalise) ++iguais;
            confianca = static_cast<double>(iguais) / static_cast<double>(quadros);
        }
        lista.push_back({{"compasso", k}, {"analise", daAnalise}, {"alternativo", alternativo}, {"confianca", confianca}});
    }
    return lista;
}

// [compasso, tempo]: o compasso da grade da análise e o tempo de 0 a 4 dentro dele, com 2 casas.
json posicao(double t, const std::vector<double> &inicios) {
    const auto it = std::upper_bound(inicios.begin(), inicios.end(), t);
    std::size_t k = it == inicios.begin() ? 0 : static_cast<std::size_t>(it - inicios.begin()) - 1;
    k = std::min(k, inicios.size() - 2);
    const double tempo = 4.0 * (t - inicios[k]) / (inicios[k + 1] - inicios[k]);
    return {k, std::nearbyint(tempo * 100.0) / 100.0};
}

// Frases e pausas da voz em cada seção da análise: blocos de 10 ms abaixo de 24 dB sob o P95 do envelope são silêncio; um silêncio de pelo
// menos 120 ms é uma pausa; o que fica entre as pausas, sem o silêncio das pontas e com pelo menos 120 ms, é uma frase.
json frases(const Audio &voz, const Analise &analise) {
    const auto hop = static_cast<std::int64_t>(HOP_DA_VOZ_S * voz.taxa);
    const std::int64_t n = voz.amostras / hop;
    std::vector<double> envelope(static_cast<std::size_t>(std::max<std::int64_t>(n, 0)));
    for (std::int64_t b = 0; b < n; ++b) {
        double s = 0.0;
        for (std::int64_t i = b * hop; i < (b + 1) * hop; ++i) {
            float m = 0.0f;
            for (std::int32_t c = 0; c < voz.canais; ++c) m += voz.canal(c)[i];
            m /= static_cast<float>(std::max(1, voz.canais));
            s += static_cast<double>(m) * m;
        }
        envelope[static_cast<std::size_t>(b)] = std::sqrt(s / static_cast<double>(hop));
    }
    std::vector<double> acima;
    for (double e : envelope)
        if (e > 1e-6) acima.push_back(e);
    const double limiar = acima.empty() ? 0.0 : percentil<double>(acima, 95.0) * std::pow(10.0, LIMIAR_DA_VOZ_DB / 20.0);
    const auto minimo = static_cast<std::int64_t>(std::ceil(PAUSA_MINIMA_S / HOP_DA_VOZ_S - 1e-9));
    const auto &inicios = analise.iniciosCompasso;
    const auto tempoDoBloco = [&](std::int64_t b) { return static_cast<double>(b * hop) / voz.taxa; };
    json saida = json::array();
    for (const auto &secao : analise.secoes) {
        const auto ci = static_cast<std::size_t>(secao.compassoInicio), cf = std::min(inicios.size() - 1, ci + static_cast<std::size_t>(secao.compassos));
        const auto b0 = std::clamp<std::int64_t>(static_cast<std::int64_t>(std::ceil(inicios[ci] * voz.taxa / hop)), 0, n);
        const auto b1 = std::clamp<std::int64_t>(static_cast<std::int64_t>(inicios[cf] * voz.taxa / hop), b0, n);
        json listaDeFrases = json::array(), listaDePausas = json::array();
        std::int64_t frase = -1, ultimaVoz = -1, b = b0;
        while (b < b1) {
            const bool quieto = envelope[static_cast<std::size_t>(b)] < limiar;
            if (!quieto) {
                if (frase < 0) frase = b;
                ultimaVoz = b;
                ++b;
                continue;
            }
            std::int64_t fim = b;
            while (fim < b1 && envelope[static_cast<std::size_t>(fim)] < limiar) ++fim;
            if (fim - b >= minimo) {
                if (frase >= 0 && ultimaVoz + 1 - frase >= minimo) {
                    listaDeFrases.push_back({{"inicio", posicao(tempoDoBloco(frase), inicios)}, {"fim", posicao(tempoDoBloco(ultimaVoz + 1), inicios)}});
                }
                listaDePausas.push_back({{"inicio", posicao(tempoDoBloco(b), inicios)}, {"fim", posicao(tempoDoBloco(fim), inicios)}});
                frase = -1;
            }
            b = fim;
        }
        if (frase >= 0 && ultimaVoz + 1 - frase >= minimo) {
            listaDeFrases.push_back({{"inicio", posicao(tempoDoBloco(frase), inicios)}, {"fim", posicao(tempoDoBloco(ultimaVoz + 1), inicios)}});
        }
        saida.push_back({{"secao", secao.id}, {"frases", std::move(listaDeFrases)}, {"pausas", std::move(listaDePausas)}});
    }
    return saida;
}

}  // namespace

json detalhar(const EntradaDosDetalhes &entrada, const Analise &analise, const ContextoDaAnalise &ctx) {
    if (!entrada.mix) throw ErroDeEntrada("detalhes da análise: falta o mix.");
    if (analise.iniciosCompasso.size() < 2) throw ErroDeEntrada("detalhes da análise: a análise não tem compassos.");
    verificar(ctx);
    // o mesmo sinal do tom da análise v1: o harmônico da harmonia (ou da base, ou do mix) mais o da base quando as duas são stems diferentes
    const Audio *fonteDosAcordes = entrada.harmonia ? entrada.harmonia : entrada.base;
    const auto harmonico = [&](const Audio *a) {
        const auto y = para_22050(a ? *a : *entrada.mix, ctx);
        return librosa::harmonic(y.data(), y.size(), MARGEM_DO_HPSS_DOS_DETALHES);
    };
    std::vector<float> sinalDoTom = harmonico(fonteDosAcordes);
    verificar(ctx);
    informar(ctx, 0.15);
    const bool baseSeparada = entrada.harmonia && entrada.base && entrada.harmonia != entrada.base;
    if (baseSeparada) {
        const auto harmonicoDaBase = harmonico(entrada.base);
        sinalDoTom.resize(std::min(sinalDoTom.size(), harmonicoDaBase.size()));
        for (std::size_t i = 0; i < sinalDoTom.size(); ++i) sinalDoTom[i] = sinalDoTom[i] + harmonicoDaBase[i];
        verificar(ctx);
    }
    informar(ctx, 0.3);
    std::vector<float> vocal22;
    std::vector<float> harmonicoDaVoz;
    if (entrada.vocal) {
        vocal22 = para_22050(*entrada.vocal, ctx);
        harmonicoDaVoz = librosa::harmonic(vocal22.data(), vocal22.size(), MARGEM_DO_HPSS_DOS_DETALHES);
        verificar(ctx);
    }
    json saida = {{"versao", 1}};
    // o croma do sinal do tom, uma vez: o tom e a harmonia de Viterbi (tarefa 47.3) leem o mesmo
    const auto cromaDoTom = librosa::chroma_cqt(sinalDoTom.data(), sinalDoTom.size());
    saida["tom"] = tom(cromaDoTom, entrada.vocal ? &harmonicoDaVoz : nullptr);
    verificar(ctx);
    informar(ctx, 0.45);

    json porStem = json::object();
    porStem["voz"] = entrada.vocal ? json(afinacao_cents(vocal22)) : json(nullptr);
    porStem["harmonia"] = entrada.harmonia ? json(afinacao_cents(para_22050(*entrada.harmonia, ctx))) : json(nullptr);
    std::vector<float> base22;
    if (entrada.base) base22 = para_22050(*entrada.base, ctx);
    porStem["baixo"] = entrada.base ? json(afinacao_cents(base22)) : json(nullptr);
    saida["afinacao_cents"] = !porStem["voz"].is_null() ? porStem["voz"] : (!porStem["harmonia"].is_null() ? porStem["harmonia"] : json(afinacao_cents(para_22050(*entrada.mix, ctx))));
    saida["afinacao_cents_por_stem"] = std::move(porStem);
    verificar(ctx);
    informar(ctx, 0.55);

    const Audio &bateria = entrada.bateria ? *entrada.bateria : *entrada.mix;
    std::vector<double> voz64;
    if (entrada.vocal && entrada.vocal->taxa == bateria.taxa) voz64 = mono64(*entrada.vocal);
    std::vector<double> onGrave, onAgudo;
    saida["grade"] = grade(mono64(bateria), voz64.empty() ? nullptr : &voz64, bateria.taxa, analise.iniciosCompasso, ctx, &onGrave, &onAgudo);
    saida["grade"]["fonte"] = entrada.bateria ? "bateria" : "mix";
    verificar(ctx);
    informar(ctx, 0.75);

    saida["frases_vocais"] = entrada.vocal ? frases(*entrada.vocal, analise) : json::array();
    verificar(ctx);
    saida["baixo"] = entrada.base ? baixo(base22, analise) : json::array();
    verificar(ctx);
    // F-HARMONIA-VITERBI (tarefa 47.3): os acordes de meio compasso e o tom com o relativo desempatado; a análise v1 não muda
    saida["harmonia_viterbi"] = para_json(harmonia_viterbi(cromaDoTom, analise));
    verificar(ctx);
    // F-SMART-TEMPO + KeyAccumulator multi-janela (35 classes enarmônicas): reutilizam envelopes e croma já calculados
    const auto ativacoesSmart = extrair_ativacoes_grade(onGrave, onAgudo, bateria.taxa, analise, &cromaDoTom);
    saida["smart_tempo"] = para_json(pos_processar_grade(analise, ativacoesSmart));
    saida["key_accumulator"] = para_json(acumular_tonalidade(cromaDoTom));
    verificar(ctx);
    informar(ctx, 1.0);
    return saida;
}

}  // namespace remix::analise
