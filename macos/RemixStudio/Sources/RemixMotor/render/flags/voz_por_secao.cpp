// F-VOZ-POR-SECAO (tarefa 34.8): o registro da flag, o desmascaramento das camadas novas e o ganho da voz por seção.
#include "render/flags/voz_por_secao.hpp"

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"
#include "metricas/v2/loudness.hpp"

namespace remix::flags {
namespace {

constexpr double BLOCO_DA_VOZ_S = 0.01;       // o bloco do detector de pausas
constexpr double SOM_MINIMO = 1e-6;           // abaixo disso, o bloco não tem som (o mesmo do detector de pausas)
constexpr double ATAQUE_DO_CORTE_S = 0.01;    // a presença das camadas abaixa em 10 ms quando a voz entra
constexpr double VOLTA_DO_CORTE_S = 0.15;     // e volta em 150 ms quando a voz para
constexpr double RAMPA_DA_TROCA_S = 0.01;     // a troca de ganho entre trechos de seções diferentes
constexpr std::int64_t AMOSTRAS_MINIMAS_DO_FILTRO = 64;  // o sosfiltfilt precisa de mais amostras que o preenchimento das bordas

// O Short-term mediano das janelas inteiras em [a, b) e finitas, as mesmas do `lufs_short_term` de seção das métricas v2.
std::optional<double> medianaDasJanelas(const v2::SerieDeLoudness &serie, std::int64_t a, std::int64_t b) {
    std::vector<double> janelas;
    for (std::size_t i = 0; i < serie.lufs.size(); ++i) {
        const std::int64_t inicio = static_cast<std::int64_t>(i) * serie.passo;
        if (inicio < a || inicio + serie.janela > b) continue;
        if (std::isfinite(serie.lufs[i])) janelas.push_back(serie.lufs[i]);
    }
    if (janelas.empty()) return std::nullopt;
    return mediana<double>(janelas);
}

v2::SerieDeLoudness shortTerm(const Audio &audio) {
    return v2::loudnessEmJanelas(v2::potenciaPonderadaK(audio, 0, audio.amostras), audio.taxa, v2::JANELA_SHORT_TERM_S);
}

}  // namespace

std::vector<float> ganhoDaPresenca(const Audio &vozSeca, int sr) {
    const std::int64_t n = vozSeca.amostras;
    std::vector<float> ganho(static_cast<std::size_t>(n), 1.0f);
    const auto hop = std::max<std::int64_t>(1, static_cast<std::int64_t>(BLOCO_DA_VOZ_S * sr));
    const std::int64_t blocos = (n + hop - 1) / hop;
    std::vector<double> rms(static_cast<std::size_t>(blocos), 0.0);
    for (std::int64_t b = 0; b < blocos; ++b) {
        const std::int64_t de = b * hop, ate = std::min(n, de + hop);
        double soma = 0.0;
        for (std::int64_t i = de; i < ate; ++i) {
            double mono = 0.0;
            for (std::int32_t c = 0; c < vozSeca.canais; ++c) mono += vozSeca.canal(c)[i];
            mono /= std::max(1, vozSeca.canais);
            soma += mono * mono;
        }
        rms[static_cast<std::size_t>(b)] = std::sqrt(soma / static_cast<double>(ate - de));
    }
    std::vector<double> comSom;
    for (double r : rms) {
        if (r > SOM_MINIMO) comSom.push_back(r);
    }
    if (comSom.empty()) return ganho;  // sem voz, nada a desmascarar
    const double limiar = percentil<double>(comSom, 95.0) * std::pow(10.0, calibraveis::LIMIAR_DA_VOZ_DB / 20.0);
    const double piso = std::pow(10.0, -calibraveis::VOZ_DESMASCARAR_DB / 20.0);
    const double ataque = 1.0 - std::exp(-1.0 / (ATAQUE_DO_CORTE_S * sr));
    const double volta = 1.0 - std::exp(-1.0 / (VOLTA_DO_CORTE_S * sr));
    double atual = 1.0;
    for (std::int64_t i = 0; i < n; ++i) {
        const double r = rms[static_cast<std::size_t>(i / hop)];
        const double alvo = r > SOM_MINIMO && r >= limiar ? piso : 1.0;
        atual += (alvo < atual ? ataque : volta) * (alvo - atual);
        ganho[static_cast<std::size_t>(i)] = static_cast<float>(atual);
    }
    return ganho;
}

void desmascarar(Audio &bus, const std::vector<float> &ganho, int sr) {
    if (bus.amostras < AMOSTRAS_MINIMAS_DO_FILTRO) return;
    if (std::all_of(ganho.begin(), ganho.end(), [](float g) { return g == 1.0f; })) return;
    const auto presenca = dsp::butter(2, {calibraveis::PRESENCA_DE_HZ, calibraveis::PRESENCA_ATE_HZ}, "bandpass", sr);
    const auto n = static_cast<std::size_t>(bus.amostras);
    for (std::int32_t c = 0; c < bus.canais; ++c) {
        float *x = bus.canal(c);
        const std::vector<double> sinal(x, x + n);
        const auto banda = dsp::sosfiltfilt(presenca, sinal.data(), sinal.size());
        for (std::size_t i = 0; i < n; ++i) {
            const double corte = i < ganho.size() ? 1.0 - static_cast<double>(ganho[i]) : 0.0;
            x[i] = static_cast<float>(sinal[i] - corte * banda[i]);
        }
    }
}

std::vector<double> ganhosPorSecao(const Plano &plano, const Grade &grade, const Audio &voz, const Audio &musica, double alvoLu,
                                   double ganhoGlobal) {
    const auto serieDaVoz = shortTerm(voz);
    const auto serieDaMusica = shortTerm(musica);
    const double folga = std::pow(10.0, calibraveis::VOZ_POR_SECAO_DESVIO_MAX_DB / 20.0);
    std::vector<double> ganhos;
    int inicio = 0;
    for (const auto &secao : plano.secoes) {
        const std::int64_t a = grade.amostra(inicio), b = grade.amostra(inicio + secao.compassos);
        double ganho = ganhoGlobal;
        if (secao.vocal != ModoVocal::nenhum) {
            auto v = medianaDasJanelas(serieDaVoz, a, b), m = medianaDasJanelas(serieDaMusica, a, b);
            if (!v || !m) {
                v = v2::lufsIntegradoDoTrecho(voz, a, b);
                m = v2::lufsIntegradoDoTrecho(musica, a, b);
            }
            if (v && m) {
                const double noAlvo = std::pow(10.0, (*m + alvoLu - *v) / 20.0);
                ganho = std::clamp(noAlvo, ganhoGlobal / folga, ganhoGlobal * folga);
            }
        }
        ganhos.push_back(ganho);
        inicio += secao.compassos;
    }
    return ganhos;
}

void aplicarGanhosPorTrecho(Audio &voz, std::vector<InicioDeTrecho> trechos, const std::vector<double> &ganhos, int sr) {
    const std::int64_t n = voz.amostras;
    if (trechos.empty() || n == 0) return;
    std::ranges::stable_sort(trechos, {}, &InicioDeTrecho::inicio);
    const auto ganhoDe = [&](const InicioDeTrecho &t) {
        return t.secao >= 0 && static_cast<std::size_t>(t.secao) < ganhos.size() ? ganhos[static_cast<std::size_t>(t.secao)] : 1.0;
    };
    std::vector<float> curva(static_cast<std::size_t>(n));
    const auto rampa = static_cast<std::int64_t>(RAMPA_DA_TROCA_S * sr);
    std::int64_t de = 0;
    for (std::size_t k = 0; k < trechos.size(); ++k) {
        const double ganho = ganhoDe(trechos[k]);
        const std::int64_t ate = k + 1 < trechos.size() ? std::clamp<std::int64_t>(trechos[k + 1].inicio, de, n) : n;
        const double seguinte = k + 1 < trechos.size() ? ganhoDe(trechos[k + 1]) : ganho;
        const std::int64_t inicioDaRampa = seguinte != ganho ? std::max(de, ate - rampa) : ate;
        for (std::int64_t i = de; i < inicioDaRampa; ++i) curva[static_cast<std::size_t>(i)] = static_cast<float>(ganho);
        for (std::int64_t i = inicioDaRampa; i < ate; ++i) {
            const double t = static_cast<double>(i - inicioDaRampa + 1) / static_cast<double>(ate - inicioDaRampa + 1);
            curva[static_cast<std::size_t>(i)] = static_cast<float>(ganho + (seguinte - ganho) * t);
        }
        de = ate;
    }
    for (std::int32_t c = 0; c < voz.canais; ++c) {
        float *x = voz.canal(c);
        for (std::int64_t i = 0; i < n; ++i) x[i] *= curva[static_cast<std::size_t>(i)];
    }
}

void registrar_voz_por_secao(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_VOZ_POR_SECAO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {6};
    flag.buses = {"vocal", "sintes", "harmonia", "chops", "fx", "master"};
    flag.camposDoPlano = {"volumes"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
