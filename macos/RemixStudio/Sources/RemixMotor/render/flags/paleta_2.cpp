// F-PALETA-2 (tarefa 46.8): o registro da flag, a recusa dos valores da paleta 2 sem ela e os efeitos de seção novos (46.8b). Quem toca os
// sintes e o reese é a programação do baixo e dos sintes (render/programacao_render.cpp) e o MIDI (midi/midi.cpp); quem chama os efeitos é a
// mixagem (render/mix.cpp) e a programação das seções (render/renderizador.cpp).
#include "render/flags/paleta_2.hpp"

#include <algorithm>
#include <cmath>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "efeitos/cadeia.hpp"
#include "efeitos/efeitos.hpp"
#include "efeitos/ladder.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/grade.hpp"
#include "render/mix.hpp"
#include "sintese/sintese.hpp"

namespace remix::flags {

void registrar_paleta_2(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_PALETA_2);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5};
    flag.buses = {"sintes", "baixo", "harmonia", "fx", "vocal", "bateria", "chops", "midi", "master"};
    catalogo.push_back(std::move(flag));
}

void conferirConflitosDaPaleta2(const Plano &plano);

void conferirPaleta2(const Plano &plano, const FlagsDoRender &flags) {
    if (flags.ligada(F_PALETA_2)) {
        conferirConflitosDaPaleta2(plano);
        return;
    }
    if (daPaleta2(plano.kit)) throw ErroDeEntrada("Plano: kit '" + std::string(nome(plano.kit)) + "' só vale com a flag " + std::string(F_PALETA_2) + ".");
    const std::string semFlag = " só vale com a flag " + std::string(F_PALETA_2) + ".";
    for (std::size_t i = 0; i < plano.secoes.size(); ++i) {
        const auto &secao = plano.secoes[i];
        const std::string rotulo = "Plano: secoes[" + std::to_string(i) + "]: ";
        for (std::size_t j = 0; j < secao.sintes.size(); ++j) {
            if (daPaleta2(secao.sintes[j].instrumento)) {
                throw ErroDeEntrada(rotulo + "sintes[" + std::to_string(j) + "].instrumento '" + std::string(nome(secao.sintes[j].instrumento)) + "'" +
                                    semFlag);
            }
        }
        if (daPaleta2(secao.baixo.timbre)) throw ErroDeEntrada(rotulo + "baixo.timbre '" + std::string(nome(secao.baixo.timbre)) + "'" + semFlag);
        for (const Efeito e : secao.fx) {
            if (daPaleta2(e)) throw ErroDeEntrada(rotulo + "fx '" + std::string(nome(e)) + "'" + semFlag);
        }
    }
}

namespace {

bool temOEfeito(const SecaoDoPlano &secao, Efeito e) { return std::ranges::find(secao.fx, e) != secao.fx.end(); }

// O ruído estéreo de um efeito: um canal de cada semente.
Audio ruidoEstereo(std::int64_t n, std::uint64_t semente, int sr) {
    Audio ruido(2, n, sr);
    const Audio esquerda = sintese::ruido_branco(n, semente), direita = sintese::ruido_branco(n, semente + 1);
    std::copy_n(esquerda.canal(0), n, ruido.canal(0));
    std::copy_n(direita.canal(0), n, ruido.canal(1));
    return ruido;
}

}  // namespace

void conferirConflitosDaPaleta2(const Plano &plano) {
    for (std::size_t i = 0; i < plano.secoes.size(); ++i) {
        const auto &secao = plano.secoes[i];
        if (temOEfeito(secao, Efeito::paradaDeFita) && temOEfeito(secao, Efeito::pausaAntesDoDrop)) {
            throw ErroDeEntrada("Plano: secoes[" + std::to_string(i) + "]: parada_de_fita e pausa_antes_do_drop na mesma seção; use um só.");
        }
    }
}

void downlifter(Audio &fx, std::int64_t a, std::int64_t b, std::int64_t compasso, int indice, double crossover, int sr) {
    const std::int64_t n = std::min(2 * compasso, b - a);
    if (n <= 1) return;
    efeitos::LadderFilter filtro(efeitos::ModoLadder::LPF12, 9000.0f, 0.2f);
    Audio descendo = efeitos::varrer_filtro(ruidoEstereo(n, static_cast<std::uint64_t>(200 + indice * 2), sr), filtro, 9000.0f, 250.0f);
    if (crossover > 0.0) tirarOSub(descendo, crossover, sr);
    for (std::int32_t c = 0; c < 2; ++c) {
        float *v = descendo.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            const double resta = 1.0 - static_cast<double>(i) / static_cast<double>(n - 1);
            v[i] = static_cast<float>(static_cast<double>(v[i]) * resta * resta * 0.15);
        }
    }
    somar(fx, a, descendo);
}

void pratoReverso(Audio &fx, std::int64_t a, std::int64_t b, std::int64_t compasso, int indice, double crossover, int sr) {
    const std::int64_t n = std::min(compasso, b - a);
    if (n <= 1) return;
    efeitos::LadderFilter filtro(efeitos::ModoLadder::HPF24, 5000.0f, 0.1f);
    Audio prato = efeitos::processar_efeito(ruidoEstereo(n, static_cast<std::uint64_t>(300 + indice * 2), sr), filtro);
    if (crossover > 0.0) tirarOSub(prato, crossover, sr);
    const std::int64_t rampa = std::max<std::int64_t>(1, static_cast<std::int64_t>(0.002 * sr));
    for (std::int32_t c = 0; c < 2; ++c) {
        float *v = prato.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            double ganho = std::exp(-static_cast<double>(n - 1 - i) / (0.35 * sr)) * 0.22;  // o decaimento do prato, ao contrário
            if (i >= n - rampa) ganho *= static_cast<double>(n - 1 - i) / static_cast<double>(rampa);
            v[i] = static_cast<float>(static_cast<double>(v[i]) * ganho);
        }
    }
    somar(fx, b - n, prato);
}

void paradaDeFita(Audio &alvo, std::int64_t inicio, std::int64_t fim, int sr) {
    inicio = std::clamp<std::int64_t>(inicio, 0, alvo.amostras);
    const std::int64_t m = std::min(fim, alvo.amostras) - inicio;
    if (m <= 1) return;
    const std::int64_t rampa = std::min<std::int64_t>(m, std::max<std::int64_t>(1, static_cast<std::int64_t>(0.005 * sr)));
    for (std::int32_t c = 0; c < alvo.canais; ++c) {
        float *d = alvo.canal(c) + inicio;
        const std::vector<float> original(d, d + m);
        double posicao = 0.0;
        for (std::int64_t i = 0; i < m; ++i) {
            const auto k = static_cast<std::int64_t>(posicao);
            const double frac = posicao - static_cast<double>(k);
            const double atual = static_cast<double>(original[static_cast<std::size_t>(std::min(k, m - 1))]);
            const double proxima = static_cast<double>(original[static_cast<std::size_t>(std::min(k + 1, m - 1))]);
            double valor = atual + (proxima - atual) * frac;
            if (i >= m - rampa) valor *= static_cast<double>(m - 1 - i) / static_cast<double>(rampa);
            d[i] = static_cast<float>(valor);
            posicao += 1.0 - static_cast<double>(i) / static_cast<double>(m);  // a velocidade cai de 1 a 0 no tempo
        }
    }
}

void ecoNoVocal(Audio &voz, const Audio &seco, std::int64_t inicio, std::int64_t fim, double tempoS, int sr) {
    inicio = std::clamp<std::int64_t>(inicio, 0, seco.amostras);
    const std::int64_t m = std::min(fim, seco.amostras) - inicio;
    if (m <= 0 || seco.canais <= 0) return;
    const auto cauda = static_cast<std::int64_t>(8.0 * tempoS * sr);
    Audio trecho(seco.canais, m + cauda, sr);
    for (std::int32_t c = 0; c < seco.canais; ++c) std::copy_n(seco.canal(c) + inicio, m, trecho.canal(c));
    efeitos::CadeiaOffline cadeia;
    cadeia.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(200.0f));
    cadeia.adicionar(std::make_unique<efeitos::Delay>(static_cast<float>(0.75 * tempoS), 0.5f, 1.0f));
    somar(voz, inicio, cadeia.processar(trecho), 0.7);
}

void gateRitmico(Audio &bus, const Grade &grade, int primeiroCompasso, int compassos, int sr) {
    const std::int64_t rampa = std::max<std::int64_t>(1, static_cast<std::int64_t>(0.003 * sr));
    for (int k = 0; k < compassos; ++k) {
        for (int passo = 0; passo < 16; ++passo) {
            const std::int64_t a = grade.passo(primeiroCompasso + k, passo);
            const std::int64_t prox = passo < 15 ? grade.passo(primeiroCompasso + k, passo + 1) : grade.amostra(primeiroCompasso + k + 1);
            const std::int64_t meio = a + (prox - a) / 2;
            const std::int64_t queda = std::min(rampa, (prox - meio) / 2);
            for (std::int64_t j = std::max<std::int64_t>(meio, 0); j < std::min(prox, bus.amostras); ++j) {
                double ganho = 0.0;
                if (queda > 0 && j < meio + queda) ganho = 1.0 - static_cast<double>(j - meio) / static_cast<double>(queda);
                else if (queda > 0 && j >= prox - queda) ganho = static_cast<double>(j - (prox - queda)) / static_cast<double>(queda);
                for (std::int32_t c = 0; c < bus.canais; ++c) bus.canal(c)[j] = static_cast<float>(static_cast<double>(bus.canal(c)[j]) * ganho);
            }
        }
    }
}

}  // namespace remix::flags
