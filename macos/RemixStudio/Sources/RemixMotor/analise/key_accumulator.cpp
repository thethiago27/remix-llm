// KeyAccumulator + MeanAggregator multi-janela com vocabulário enarmônico de 35 classes.
#include "analise/key_accumulator.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <numeric>

#include "analise/harmonia.hpp"

namespace remix::analise {
namespace {

constexpr double TEMPERATURA_SOFTMAX = 0.12;
constexpr double ENERGIA_MINIMA_JANELA = 1e-4;

// Índices em CLASSES_TONAIS_35 para cada pitch class 0..11 (C=0 .. B=11) na convenção musical mais comum.
// Maiores: C(1), Db(3), D(4), Eb(6), E(7), F(8), F#(9), G(11), Ab(13), A(14), Bb(16), B(17)
constexpr std::array<int, 12> CLASSE_35_MAIOR = {1, 3, 4, 6, 7, 8, 9, 11, 13, 14, 16, 17};
// Menores: Cm(18), C#m(19), Dm(21), Ebm(23), Em(24), Fm(25), F#m(26), Gm(28), G#m(29), Am(31), Bbm(33), Bm(34)
constexpr std::array<int, 12> CLASSE_35_MENOR = {18, 19, 21, 23, 24, 25, 26, 28, 29, 31, 33, 34};

bool saoRelativos(int idxA, int idxB) {
    if (idxA == idxB) return true;
    const int tA = idxA % 12, tB = idxB % 12;
    const bool mA = idxA >= 12, mB = idxB >= 12;
    if (mA == mB) return false;
    return mA ? ((tA + 3) % 12 == tB) : ((tA + 9) % 12 == tB);
}

}  // namespace

int indice_classe_35_preferencial(int tonica, Modo modo) {
    if (tonica < 0 || tonica >= 12) return 0;
    return modo == Modo::menor ? CLASSE_35_MENOR[static_cast<std::size_t>(tonica)]
                               : CLASSE_35_MAIOR[static_cast<std::size_t>(tonica)];
}

ResultadoKeyAccumulator acumular_tonalidade(const librosa::MatrizFloat &croma, int janelaQuadros, int hopQuadros) {
    ResultadoKeyAccumulator res;
    if (croma.linhas < 12 || croma.colunas == 0) {
        res.candidatosRanqueados.push_back(CandidatoTonalRanqueado{0, "No Key", -1, "", 1.0});
        return res;
    }

    const std::size_t total = croma.colunas;
    const std::size_t win = std::min(total, static_cast<std::size_t>(std::max(janelaQuadros, 1)));
    const std::size_t hop = static_cast<std::size_t>(std::max(hopQuadros, 1));

    std::array<double, 24> acumulador{};
    double pesoTotal = 0.0;
    std::vector<int> vencedoresPorJanela;

    auto avaliarJanela = [&](std::size_t inicio, std::size_t fim) {
        if (fim <= inicio) return;
        std::array<double, 12> media{};
        double energia = 0.0;
        for (std::size_t r = 0; r < 12; ++r) {
            double s = 0.0;
            for (std::size_t col = inicio; col < fim; ++col) {
                const double v = static_cast<double>(croma.em(r, col));
                s += v;
                energia += v * v;
            }
            media[r] = s / static_cast<double>(fim - inicio);
        }
        const double rms = std::sqrt(energia / static_cast<double>((fim - inicio) * 12));
        if (rms < ENERGIA_MINIMA_JANELA) return;

        const auto corr = correlacoes_do_tom(media);
        const double maxCorr = *std::max_element(corr.begin(), corr.end());
        std::array<double, 24> probs{};
        double somaExp = 0.0;
        for (std::size_t i = 0; i < 24; ++i) {
            probs[i] = std::exp((corr[i] - maxCorr) / TEMPERATURA_SOFTMAX);
            somaExp += probs[i];
        }
        if (!(somaExp > 0.0)) return;
        for (double &p : probs) p /= somaExp;

        const int melhorJanela = static_cast<int>(std::max_element(probs.begin(), probs.end()) - probs.begin());
        vencedoresPorJanela.push_back(melhorJanela);
        for (std::size_t i = 0; i < 24; ++i) acumulador[i] += rms * probs[i];
        pesoTotal += rms;
        ++res.janelasAcumuladas;
    };

    if (total <= win) {
        avaliarJanela(0, total);
    } else {
        for (std::size_t pos = 0; pos + win <= total; pos += hop) {
            avaliarJanela(pos, pos + win);
        }
        // Garante cobertura da cauda final quando a última janela não alcançou o fim
        if ((total - win) % hop != 0) {
            avaliarJanela(total - win, total);
        }
    }

    if (res.janelasAcumuladas == 0 || !(pesoTotal > 0.0)) {
        res.candidatosRanqueados.push_back(CandidatoTonalRanqueado{0, "No Key", -1, "", 1.0});
        return res;
    }

    // MeanAggregator: normaliza o acumulador ponderado
    for (double &v : acumulador) v /= pesoTotal;

    std::array<int, 24> ordem{};
    std::iota(ordem.begin(), ordem.end(), 0);
    std::stable_sort(ordem.begin(), ordem.end(), [&](int a, int b) {
        return acumulador[static_cast<std::size_t>(a)] > acumulador[static_cast<std::size_t>(b)];
    });

    const int melhor = ordem[0];
    int concordantes = 0;
    for (int v : vencedoresPorJanela) {
        if (saoRelativos(v, melhor)) ++concordantes;
    }
    res.estabilidade = static_cast<double>(concordantes) / static_cast<double>(vencedoresPorJanela.size());

    const int tonicaVenc = melhor % 12;
    const Modo modoVenc = melhor >= 12 ? Modo::menor : Modo::maior;
    res.classe35Vencedora = indice_classe_35_preferencial(tonicaVenc, modoVenc);
    res.tomEnarmonico = std::string(CLASSES_TONAIS_35[static_cast<std::size_t>(res.classe35Vencedora)]);
    res.tonica = tonicaVenc;
    res.modo = modoVenc == Modo::menor ? "menor" : "maior";

    for (int k = 0; k < 5; ++k) {
        const int idx = ordem[static_cast<std::size_t>(k)];
        const int t = idx % 12;
        const Modo m = idx >= 12 ? Modo::menor : Modo::maior;
        const int c35 = indice_classe_35_preferencial(t, m);
        res.candidatosRanqueados.push_back(CandidatoTonalRanqueado{
            c35,
            std::string(CLASSES_TONAIS_35[static_cast<std::size_t>(c35)]),
            t,
            m == Modo::menor ? "menor" : "maior",
            acumulador[static_cast<std::size_t>(idx)],
        });
    }
    return res;
}

nlohmann::json para_json(const ResultadoKeyAccumulator &resultado) {
    nlohmann::json lista = nlohmann::json::array();
    for (const auto &c : resultado.candidatosRanqueados) {
        lista.push_back({
            {"classe_35", c.classe35},
            {"nome", c.nome},
            {"tonica", c.tonica},
            {"modo", c.modo},
            {"probabilidade", c.probabilidade},
        });
    }
    return {
        {"janelas_acumuladas", resultado.janelasAcumuladas},
        {"estabilidade", resultado.estabilidade},
        {"indice_classe_35", resultado.classe35Vencedora},
        {"tom_enarmonico", resultado.tomEnarmonico},
        {"tonica", resultado.tonica},
        {"modo", resultado.modo},
        {"candidatos_ranqueados", std::move(lista)},
    };
}

}  // namespace remix::analise
