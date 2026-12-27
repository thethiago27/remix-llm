#include "instrumentos/interpretacao/braco.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

namespace remix::instrumentos {
namespace {

// O que a posição custa sozinha: as casas altas soam abafadas e a corda solta não deixa a mão controlar a nota.
double custoDaPosicao(const PosicaoNoBraco &p) { return p.casa == 0 ? 0.6 : 0.04 * p.casa + (p.casa > 12 ? 1.5 : 0.0); }

// O que custa ir de uma à outra. A mão cobre 4 casas sem sair do lugar; a corda solta não prende a mão.
double custoDaTroca(const PosicaoNoBraco &a, const PosicaoNoBraco &b) {
    const double x = a.casa == 0 || b.casa == 0 ? 0.0 : std::max(0.0, std::abs(a.casa - b.casa) - 3.0);
    const double y = std::abs(a.corda - b.corda);
    return 0.9 * x + 0.35 * y + (y > 1.0 ? 0.4 * (y - 1.0) : 0.0);
}

std::vector<PosicaoNoBraco> possiveis(int altura, const std::vector<int> &afinacao, int casas) {
    std::vector<PosicaoNoBraco> saida;
    for (int corda = 0; corda < static_cast<int>(afinacao.size()); ++corda) {
        const int casa = altura - afinacao[static_cast<std::size_t>(corda)];
        if (casa >= 0 && casa <= casas) saida.push_back({corda, casa});
    }
    if (saida.empty()) {
        const bool grave = altura < afinacao.front();
        saida.push_back(grave ? PosicaoNoBraco{0, 0} : PosicaoNoBraco{static_cast<int>(afinacao.size()) - 1, casas});
    }
    return saida;
}

}  // namespace

std::vector<PosicaoNoBraco> escolherPosicoes(const std::vector<int> &alturas, const std::vector<int> &afinacao, int casas) {
    if (alturas.empty() || afinacao.empty()) return {};
    std::vector<std::vector<PosicaoNoBraco>> opcoes;
    opcoes.reserve(alturas.size());
    for (int altura : alturas) opcoes.push_back(possiveis(altura, afinacao, casas));
    std::vector<std::vector<int>> veioDe(alturas.size());
    std::vector<double> custos;
    for (const auto &p : opcoes[0]) custos.push_back(custoDaPosicao(p));
    for (std::size_t i = 1; i < opcoes.size(); ++i) {
        std::vector<double> novos;
        for (const auto &p : opcoes[i]) {
            double melhor = std::numeric_limits<double>::infinity();
            int origem = 0;
            for (std::size_t j = 0; j < opcoes[i - 1].size(); ++j) {
                const double c = custos[j] + custoDaTroca(opcoes[i - 1][j], p);
                if (c < melhor) {
                    melhor = c;
                    origem = static_cast<int>(j);
                }
            }
            novos.push_back(melhor + custoDaPosicao(p));
            veioDe[i].push_back(origem);
        }
        custos = std::move(novos);
    }
    auto escolha = static_cast<int>(std::ranges::min_element(custos) - custos.begin());
    std::vector<PosicaoNoBraco> saida(alturas.size());
    for (std::size_t i = opcoes.size(); i-- > 0;) {
        saida[i] = opcoes[i][static_cast<std::size_t>(escolha)];
        if (i > 0) escolha = veioDe[i][static_cast<std::size_t>(escolha)];
    }
    return saida;
}

}  // namespace remix::instrumentos
