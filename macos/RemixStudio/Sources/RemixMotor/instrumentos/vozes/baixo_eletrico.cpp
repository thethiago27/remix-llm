// O baixo elétrico: quatro cordas por guia de onda, a mão esquerda escolhida pelo braço e a direita com dois dedos alternados. O captador ouve a
// corda num ponto só, e é isso que tira os harmônicos dele.
#include <array>
#include <cmath>
#include <vector>

#include "comum/pcg64.hpp"
#include "instrumentos/blocos/corda_guia.hpp"
#include "instrumentos/blocos/filtro_zdf.hpp"
#include "instrumentos/interpretacao/braco.hpp"
#include "instrumentos/tocador.hpp"

namespace remix::instrumentos {
namespace {

const std::vector<int> AFINACAO = {28, 33, 38, 43};  // Mi, Lá, Ré, Sol

struct CordaDoBaixo {
    CordaGuia corda;
    double solta;           // Hz da corda solta: as distâncias até o cavalete não mudam com a casa
    double altura, alvo, passo = 1.0;
    double t60 = 0.05, brilho = 0.3;
    double t60Atual = 0.05, brilhoAtual = 0.3;
    double puxarEm = -1.0, forca = 0.0, largura = 0.1;
    double abafarEm = -1.0;
    bool viva = false;
    std::int64_t caladaDesde = 0;

    CordaDoBaixo(double taxa, int nota) : corda(taxa, 25.0), solta(hzDaNota(nota)), altura(nota), alvo(nota) {}
};

}  // namespace

Audio tocarBaixoEletrico(const Pedido &pedido) {
    const double sr = pedido.taxa;
    const Macros &m = pedido.macros;
    const double brilho = m("brilho", 0.45), tom = m("tom", 0.5), palheta = m("palheta", 0.0), sujeira = m("sujeira", 0.2), ruidos = m("ruidos", 0.4);

    Audio audio(2, pedido.amostras(), sr);
    float *saida = audio.canal(0);
    std::vector<CordaDoBaixo> cordas;
    std::vector<int> alturas;
    int maisGrave = AFINACAO[0];
    for (const Nota &n : pedido.notas) {
        alturas.push_back(n.altura);
        maisGrave = std::min(maisGrave, n.altura);
    }
    // abaixo do Mi, a corda grave desce inteira, como numa afinação mais baixa
    std::vector<int> afinacao = AFINACAO;
    afinacao[0] = maisGrave;
    for (int nota : afinacao) cordas.emplace_back(sr, nota);
    const auto posicoes = escolherPosicoes(alturas, afinacao);

    Pcg64 sorteio(pedido.semente);
    // a mão direita: cada toque adianta ou atrasa até uns 4 ms, e os dois dedos não são iguais
    struct Toque { double em, solta, forca; bool liga; };
    std::vector<Toque> toques;
    for (std::size_t i = 0; i < pedido.notas.size(); ++i) {
        const Nota &n = pedido.notas[i];
        const double desvio = std::clamp(0.0018 * sorteio.standard_normal(), -0.004, 0.004);
        const double forca = std::clamp(n.forca * (1.0 + 0.05 * sorteio.standard_normal()) * (i % 2 ? 0.95 : 1.0), 0.05, 1.0);
        const bool pede = n.articulacao == Articulacao::ligada || n.articulacao == Articulacao::deslizada;
        const bool alcanca = i > 0 && posicoes[i].corda == posicoes[i - 1].corda && n.inicio - pedido.notas[i - 1].fim() < 0.02 &&
                             (n.articulacao == Articulacao::deslizada || std::abs(posicoes[i].casa - posicoes[i - 1].casa) <= 4);
        toques.push_back({std::max(0.0, n.inicio + desvio), n.fim(), forca, pede && alcanca});
    }

    FiltroSVF caixa, corpo, chiado;
    SemDC semDC(sr, 20.0);
    CurvaDeControle curvaDoBrilho = pedido.brilho, expressao = pedido.expressao;
    const double suave = 1.0 - std::exp(-1.0 / (0.004 * sr));
    double arranhao = 0.0;
    const double caiArranhao = std::exp(-1.0 / (0.018 * sr));
    std::size_t proxima = 0;

    for (std::int64_t i = 0; i < audio.amostras; ++i) {
        const double t = static_cast<double>(i) / sr;
        if ((i & 0xFFF) == 0 && pedido.cancelamento) pedido.cancelamento->verificar();
        // o dedo encosta na corda um instante antes de puxar: é o que separa duas notas iguais
        while (proxima < toques.size() && toques[proxima].em - 0.006 <= t) {
            const Nota &n = pedido.notas[proxima];
            const Toque &toque = toques[proxima];
            auto &c = cordas[static_cast<std::size_t>(posicoes[proxima].corda)];
            const int casa = posicoes[proxima].casa;
            c.alvo = n.altura;
            c.abafarEm = toque.solta;
            c.forca = toque.forca;
            c.brilho = std::clamp(brilho + 0.25 * (toque.forca - 0.7) - 0.008 * casa, 0.05, 1.0);
            c.t60 = 7.0 - 0.18 * casa;
            if (n.articulacao == Articulacao::abafada) { c.t60 = 0.35; c.brilho *= 0.5; }
            if (n.articulacao == Articulacao::fantasma) { c.t60 = 0.045; c.brilho *= 0.4; }
            if (toque.liga) {
                c.passo = 1.0 - std::exp(-1.0 / ((n.articulacao == Articulacao::deslizada ? 0.040 : 0.004) * sr));
                c.puxarEm = -1.0;
                if (n.articulacao == Articulacao::deslizada) arranhao = std::max(arranhao, 0.5 * ruidos);
            } else {
                c.passo = 1.0;
                c.puxarEm = toque.em;
                c.t60Atual = std::min(c.t60Atual, 0.03);
                const int antes = proxima > 0 ? posicoes[proxima - 1].casa : casa;
                if (std::abs(casa - antes) > 3 && casa > 0 && antes > 0) arranhao = std::max(arranhao, 0.6 * ruidos);
            }
            // um toque fraco usa mais polpa do dedo
            c.largura = (0.17 - 0.11 * toque.forca) * (1.0 - 0.75 * palheta);
            c.viva = true;
            ++proxima;
        }
        double soma = 0.0;
        for (auto &c : cordas) {
            if (!c.viva) continue;
            const bool abafada = c.abafarEm >= 0.0 && t >= c.abafarEm;
            if (c.puxarEm >= 0.0 && t >= c.puxarEm) {
                c.altura = c.alvo;
                c.corda.ajustar(hzDaNota(c.altura), c.t60, c.brilho);
                const double comprimento = c.solta / hzDaNota(c.altura);
                c.corda.puxar(std::min(0.45, 0.17 / comprimento), c.largura, c.forca * (0.4 + 0.6 * c.forca));
                c.t60Atual = c.t60;
                c.brilhoAtual = c.brilho;
                c.puxarEm = -1.0;
                c.caladaDesde = i;
            } else if (c.puxarEm < 0.0) {
                c.altura += (c.alvo - c.altura) * c.passo;
                const double alvoT60 = abafada ? 0.07 : c.t60;
                c.t60Atual *= std::pow(alvoT60 / c.t60Atual, suave);
                c.brilhoAtual += ((abafada ? 0.4 * c.brilho : c.brilho) - c.brilhoAtual) * suave;
            }
            if ((i & 7) == 0) c.corda.ajustar(hzDaNota(c.altura), c.t60Atual, c.brilhoAtual);
            const double comprimento = c.solta / hzDaNota(c.altura);
            soma += c.corda.proximo(std::min(0.48, 0.26 / comprimento));
            if (abafada && t > c.abafarEm + 0.5) c.viva = false;
        }
        arranhao *= caiArranhao;
        const double pele = arranhao > 1e-4 ? chiado.processar(2.0 * sorteio.random() - 1.0, ganhoDoCorte(2600.0, sr), 0.45).banda * arranhao : 0.0;
        // o captador responde um pouco mais quando a corda chega perto
        double y = soma + 0.12 * soma * soma + 0.02 * pele;
        y = semDC.processar(y);
        const double abre = curvaDoBrilho.em(t, 0.5) - 0.5;
        y = caixa.processar(y, ganhoDoCorte(1300.0 * std::exp2(3.0 * tom + 1.5 * abre), sr), 0.3).baixa;
        // o corpo do amplificador, em volta de 90 Hz
        y += 0.35 * corpo.processar(y, ganhoDoCorte(90.0, sr), 0.35).banda;
        const double empurrao = 1.0 + 3.0 * sujeira;
        y = std::tanh(y * empurrao) / empurrao;
        saida[i] = static_cast<float>(0.5 * y * expressao.em(t, 1.0));
    }
    std::copy_n(saida, audio.amostras, audio.canal(1));
    return audio;
}

}  // namespace remix::instrumentos
