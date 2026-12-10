#include "render/programacao.hpp"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <set>

namespace remix {
namespace {

int moduloPython(int a, int b) noexcept { return ((a % b) + b) % b; }

// Divisão inteira do Python (arredonda para baixo).
int divisaoPiso(int a, int b) noexcept { return static_cast<int>(std::floor(static_cast<double>(a) / static_cast<double>(b))); }

enum class Qual { maior, menor, cinco, dim };

Qual qualDoAcorde(QualidadeDoAcorde q) noexcept {
    switch (q) {
        case QualidadeDoAcorde::maior: return Qual::maior;
        case QualidadeDoAcorde::cinco: return Qual::cinco;
        default: return Qual::menor;  // o Python trata qualquer outra coisa como menor
    }
}

// a penalidade de uma candidata abaixo do piso da F-GROOVE-SIMBOLICO (tarefa 47.2): ela só fica se estiver mais de 6 semitons mais perto
constexpr double PENALIDADE_ABAIXO_DO_PISO = 6.0;

std::vector<double> conduzirVozes(const std::vector<double> &notas, const std::vector<double> &anterior, int centroMin, int centroMax, int piso) {
    double soma = 0.0;
    for (double n : anterior) soma += n;
    const double alvo = soma / static_cast<double>(anterior.size());
    std::vector<double> conduzidas;
    for (double nota : notas) {
        std::vector<double> candidatas;
        for (int k = -1; k <= 1; ++k) {
            const double c = nota + 12.0 * k;
            if (centroMin <= c && c <= centroMax) candidatas.push_back(c);
        }
        if (candidatas.empty()) candidatas.push_back(nota);
        double melhor = candidatas[0];
        if (piso > 0) {
            const auto custo = [&](double c) { return std::abs(c - alvo) + (c < piso ? PENALIDADE_ABAIXO_DO_PISO : 0.0); };
            for (double c : candidatas) {
                if (custo(c) < custo(melhor)) melhor = c;
            }
        } else {
            for (double c : candidatas) {
                if (std::abs(c - alvo) < std::abs(melhor - alvo)) melhor = c;  // empate fica com a primeira, como o min do Python
            }
        }
        conduzidas.push_back(melhor);
    }
    std::ranges::sort(conduzidas);
    return conduzidas;
}

}  // namespace

int cicloDaSecao(const SecaoDoPlano &secao, int compassosDaFonte) noexcept {
    if (secao.vocal == ModoVocal::loop) return std::min(secao.loopCompassos, compassosDaFonte);
    if (secao.vocal == ModoVocal::stutter) return std::min(2, compassosDaFonte);
    return compassosDaFonte;
}

int resolverNotaBaixo(const Analise &analise, const Tonalidade &tom, const SecaoDoPlano &secao, const Secao *fonte, int compasso,
                      int transpor, const Escala *escalaDasFlags, const std::vector<Acorde> *meioCompasso) {
    const Escala &escala = escalaDasFlags ? *escalaDasFlags : escalaDoModo(tom.modo);
    const auto &graus = secao.baixo.graus;
    const int grau = graus[static_cast<std::size_t>(compasso) % graus.size()];
    int classe = tom.tonica + escala[static_cast<std::size_t>(grau - 1)];
    if (secao.baixo.seguirOriginal && fonte != nullptr) {
        const int ciclo = cicloDaSecao(secao, fonte->compassos);
        int encontrada = -1;
        if (!analise.notasBaixo.empty() || meioCompasso) {
            for (int recuo = 0; recuo < 4; ++recuo) {
                const int origem = fonte->compassoInicio + std::max(compasso - recuo, 0) % ciclo;
                if (origem < static_cast<int>(analise.notasBaixo.size()) && analise.notasBaixo[static_cast<std::size_t>(origem)] >= 0) {
                    encontrada = analise.notasBaixo[static_cast<std::size_t>(origem)];
                    break;
                }
                // F-HARMONIA-VITERBI (tarefa 47.4): a lacuna da análise toca a tônica do acorde de meio compasso (a primeira metade, ou a
                // segunda) antes de herdar a nota do compasso anterior
                if (meioCompasso) {
                    const auto i = 2 * static_cast<std::size_t>(origem);
                    if (i + 1 < meioCompasso->size() && ((*meioCompasso)[i].tonica >= 0 || (*meioCompasso)[i + 1].tonica >= 0)) {
                        encontrada = (*meioCompasso)[i].tonica >= 0 ? (*meioCompasso)[i].tonica : (*meioCompasso)[i + 1].tonica;
                        break;
                    }
                }
            }
        }
        if (encontrada < 0 && !analise.acordes.empty()) {
            const int origem = fonte->compassoInicio + compasso % ciclo;
            if (origem < static_cast<int>(analise.acordes.size()) && analise.acordes[static_cast<std::size_t>(origem)].tonica >= 0) {
                encontrada = analise.acordes[static_cast<std::size_t>(origem)].tonica;
            }
        }
        if (encontrada >= 0) classe = encontrada;
    }
    return 28 + moduloPython(classe + transpor - 4, 12);  // entre Mi1 e Ré#2, mesmo transposto
}

std::vector<double> resolverNotasCamada(const Analise &analise, const Tonalidade &tom, const Sinte &camada, const SecaoDoPlano &secao,
                                        const Secao *fonte, int compasso, int batida, int transpor,
                                        const std::vector<double> &anterior, const Escala *escalaDasFlags, int piso,
                                        const std::vector<Acorde> *meioCompasso, int passo) {
    const Escala &escala = escalaDasFlags ? *escalaDasFlags : escalaDoModo(tom.modo);
    const auto grauDaEscala = [&](int grau) { return escala[static_cast<std::size_t>(moduloPython(grau - 1, 7))]; };

    if (camada.papel == Papel::melodia) {
        const int grau = camada.graus[static_cast<std::size_t>(batida) % camada.graus.size()];
        int base = 60 + (tom.tonica % 12);  // tônica entre Dó4 e Si4
        if (base > 66) base -= 12;
        return {static_cast<double>(base + grauDaEscala(grau) + 12 * divisaoPiso(grau - 1, 7) + 12 * camada.oitava + transpor)};
    }

    // acorde do compasso: o detectado na original (mesmo ciclo do vocal) ou o grau pedido
    int tonica = -1;
    Qual qualidade = Qual::cinco;
    if (camada.seguirOriginal && fonte != nullptr && meioCompasso) {
        // F-HARMONIA-VITERBI (tarefa 47.4): a metade do compasso em que cai o passo; sem harmonia nela, a metade anterior, até 4 compassos
        for (int recuo = 0; recuo < 4 && tonica < 0; ++recuo) {
            const int origem = fonte->compassoInicio + std::max(compasso - recuo, 0) % cicloDaSecao(secao, fonte->compassos);
            for (int metade = recuo == 0 && passo < 8 ? 0 : 1; metade >= 0; --metade) {
                const auto i = 2 * static_cast<std::size_t>(origem) + static_cast<std::size_t>(metade);
                if (i >= meioCompasso->size()) continue;
                const Acorde &acorde = (*meioCompasso)[i];
                if (acorde.tonica >= 0) {
                    tonica = acorde.tonica;
                    qualidade = qualDoAcorde(acorde.qualidade);
                    break;
                }
            }
        }
    } else if (camada.seguirOriginal && fonte != nullptr && !analise.acordes.empty()) {
        for (int recuo = 0; recuo < 4; ++recuo) {  // compasso sem harmonia detectada: herda o anterior
            const int origem = fonte->compassoInicio + std::max(compasso - recuo, 0) % cicloDaSecao(secao, fonte->compassos);
            if (origem >= static_cast<int>(analise.acordes.size())) break;
            const Acorde &acorde = analise.acordes[static_cast<std::size_t>(origem)];
            tonica = acorde.tonica;
            qualidade = qualDoAcorde(acorde.qualidade);
            if (tonica >= 0) break;
        }
    }
    if (tonica < 0) {
        const int grau = camada.graus.empty() ? 1 : camada.graus[static_cast<std::size_t>(compasso) % camada.graus.size()];
        tonica = (tom.tonica + grauDaEscala(grau)) % 12;
        const int terca = moduloPython(grauDaEscala(grau + 2) - grauDaEscala(grau), 12);
        const int quinta = moduloPython(grauDaEscala(grau + 4) - grauDaEscala(grau), 12);
        qualidade = terca == 4 ? Qual::maior : (quinta == 6 ? Qual::dim : Qual::menor);
    }

    std::vector<int> intervalos;
    if (camada.voicing == Voicing::cinco || qualidade == Qual::cinco) {
        intervalos = {0, 7, 12};
    } else if (camada.voicing == Voicing::setima) {
        std::set<int> notasDaEscala;
        for (int iv : escala) notasDaEscala.insert((tom.tonica + iv) % 12);
        if (qualidade == Qual::maior) {
            const int setima = notasDaEscala.contains((tonica + 11) % 12) ? 11 : 10;  // maj7 diatônico ou dominante 7
            intervalos = {0, 4, 7, setima};
        } else if (qualidade == Qual::dim) {
            intervalos = {0, 3, 6, 10};  // meio-diminuto m7b5
        } else {
            intervalos = {0, 3, 7, 10};  // m7
        }
    } else if (qualidade == Qual::dim) {
        intervalos = {0, 3, 6};
    } else {
        intervalos = qualidade == Qual::maior ? std::vector<int>{0, 4, 7} : std::vector<int>{0, 3, 7};
    }

    const int raiz = 53 + moduloPython(tonica - 5, 12) + 12 * camada.oitava + transpor;  // entre Fá3 e Mi4
    if (camada.papel == Papel::arpejo) {
        std::vector<int> tons = intervalos;
        if (intervalos.back() == 12) {
            tons.push_back(intervalos[1] + 12);
        } else if (intervalos.size() == 3) {
            tons.push_back(12);
        }
        return {static_cast<double>(raiz + 12 + tons[static_cast<std::size_t>(batida) % tons.size()])};
    }
    std::vector<double> notas;
    for (int i : intervalos) notas.push_back(static_cast<double>(raiz + i));
    if (!anterior.empty() && camada.voicing != Voicing::cinco) {
        return conduzirVozes(notas, anterior, 48 + 12 * camada.oitava, 76 + 12 * camada.oitava, piso);
    }
    return notas;
}

}  // namespace remix
