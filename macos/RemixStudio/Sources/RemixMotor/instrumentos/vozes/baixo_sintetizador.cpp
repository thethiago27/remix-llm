// O baixo de sintetizador: serra e pulso por um filtro em escada, com um seno limpo na fundamental por baixo. É uma voz só, como no aparelho: a
// nota ligada escorrega para a próxima sem atacar de novo.
#include <cmath>

#include "comum/pcg64.hpp"
#include "instrumentos/blocos/filtro_zdf.hpp"
#include "instrumentos/blocos/oscilador.hpp"
#include "instrumentos/tocador.hpp"

namespace remix::instrumentos {

Audio tocarBaixoSintetizador(const Pedido &pedido) {
    const double sr = pedido.taxa;
    const Macros &m = pedido.macros;
    const double corte = m("corte", 0.45), ressonancia = m("ressonancia", 0.25), envelope = m("envelope", 0.5), queda = m("queda", 0.4);
    const double sub = m("sub", 0.6), sujeira = m("sujeira", 0.3), forma = m("forma", 0.35), sustento = m("sustento", 0.8);
    const double mergulho = m("mergulho", 0.0), largura = m("largura", 0.25);

    Audio audio(2, pedido.amostras(), sr);
    float *saida = audio.canal(0);
    Pcg64 sorteio(pedido.semente);
    Oscilador principal(0.0), vizinho(0.37), fundo(0.0);
    FiltroEscada escada;
    FiltroSVF aberto;
    SemDC semDC(sr);
    EnvelopeDeNota volume(sr), filtro(sr);
    CurvaDeControle brilho = pedido.brilho, expressao = pedido.expressao;

    const double empurrao = 1.0 + 3.0 * sujeira, caiEm = 0.05 * std::pow(18.0, queda);
    const double afastamento = std::exp2(6.0 * largura / 1200.0);
    double altura = 36.0, alvo = 36.0, passoDaAltura = 1.0, forca = 0.8, queCai = 0.0, abafo = 1.0;
    double forcaSuave = 0.8, abafoSuave = 1.0;
    const double suavizar = 1.0 - std::exp(-1.0 / (0.003 * sr)), caiMergulho = std::exp(-1.0 / (0.022 * sr));
    std::size_t proxima = 0;
    double soltarEm = -1.0;
    bool primeira = true;

    for (std::int64_t i = 0; i < audio.amostras; ++i) {
        const double t = static_cast<double>(i) / sr;
        if ((i & 0xFFF) == 0 && pedido.cancelamento) pedido.cancelamento->verificar();
        while (proxima < pedido.notas.size() && pedido.notas[proxima].inicio <= t) {
            const Nota &nota = pedido.notas[proxima];
            const bool emenda = volume.ativo() && soltarEm >= 0.0 && nota.inicio - soltarEm < 0.02;
            const bool liga = !primeira && emenda && (nota.articulacao == Articulacao::ligada || nota.articulacao == Articulacao::deslizada);
            alvo = nota.altura;
            // escorrega mais devagar no slide; numa nota comum, a altura só não pula no meio de um ciclo
            const double tempo = !liga ? 0.0008 : nota.articulacao == Articulacao::deslizada ? 0.045 : 0.014;
            passoDaAltura = primeira ? 1.0 : 1.0 - std::exp(-1.0 / (tempo * sr));
            forca = nota.forca * (1.0 + 0.03 * sorteio.standard_normal());
            const bool curta = nota.articulacao == Articulacao::fantasma || nota.articulacao == Articulacao::abafada;
            abafo = nota.articulacao == Articulacao::fantasma ? 0.35 : nota.articulacao == Articulacao::abafada ? 0.6 : 1.0;
            if (!liga) {
                volume.atacar({0.003, curta ? 0.09 : 0.25 + 2.2 * sustento, curta ? 0.0 : sustento * sustento, 0.06});
                filtro.atacar({0.002, caiEm * (curta ? 0.4 : 1.0), 0.0, 0.08});
                queCai = 14.0 * mergulho;
            }
            soltarEm = nota.fim();
            primeira = false;
            ++proxima;
        }
        if (soltarEm >= 0.0 && t >= soltarEm - 0.004) {
            // a nota emendada segue segurada até a próxima decidir se liga ou ataca
            const bool emenda = proxima < pedido.notas.size() && pedido.notas[proxima].inicio - soltarEm < 0.005 &&
                                (pedido.notas[proxima].articulacao == Articulacao::ligada || pedido.notas[proxima].articulacao == Articulacao::deslizada);
            if (!emenda) {
                volume.soltar();
                filtro.soltar();
            }
        }
        if (!volume.ativo()) continue;
        altura += (alvo - altura) * passoDaAltura;
        forcaSuave += (forca - forcaSuave) * suavizar;
        abafoSuave += (abafo - abafoSuave) * suavizar;
        queCai *= caiMergulho;

        const double hz = hzDaNota(altura + queCai), dt = hz / sr;
        const double onda = (1.0 - forma) * principal.serra(dt) + forma * vizinho.pulso(dt * afastamento, 0.42);
        const double abre = brilho.em(t, 0.5) - 0.5;
        const double oitavas = 1.3 + 4.4 * corte + 2.4 * abre + (0.8 + 3.8 * envelope) * filtro.proximo() * (0.35 + 0.65 * forcaSuave);
        const double g = ganhoDoCorte(std::min(9000.0, hz * std::exp2(oitavas) * abafoSuave), sr);
        double y = escada.processar(0.7 * onda, g, ressonancia * 0.85, empurrao);
        // o que a ressonância sopra acima da voz do baixo não ajuda em nada
        y = aberto.processar(y, ganhoDoCorte(7000.0, sr), 0.3).baixa;
        y = 1.1 * y + (0.2 + 0.7 * sub) * fundo.seno(dt);
        y = std::tanh(y * (0.8 + 1.4 * sujeira)) / (0.8 + 1.4 * sujeira);
        y *= volume.proximo() * (0.35 + 0.65 * forcaSuave) * expressao.em(t, 1.0);
        saida[i] = static_cast<float>(0.5 * semDC.processar(y));
    }
    std::copy_n(saida, audio.amostras, audio.canal(1));
    return audio;
}

}  // namespace remix::instrumentos
