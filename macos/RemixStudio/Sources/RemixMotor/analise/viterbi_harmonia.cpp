#include "analise/viterbi_harmonia.hpp"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <string>
#include <tuple>

#include "analise/grade.hpp"
#include "analise/numerico.hpp"
#include "librosa/conversoes.hpp"

namespace remix::analise {
namespace {

constexpr double IMPOSSIVEL = -1e18;  // log de zero, sem infinito (a soma de dois continua finita e menor que qualquer caminho possível)

int classe(int x) { return ((x % 12) + 12) % 12; }
int raiz(int estado) { return estado % 12; }
bool ehMenor(int estado) { return estado >= 12 && estado < SEM_HARMONIA; }

// As 24 tríades normalizadas, a tônica um pouco mais pesada que a terça e a quinta (como os acordes da análise v1)
std::array<std::array<double, 12>, 24> modelos() {
    std::array<std::array<double, 12>, 24> m{};
    for (int estado = 0; estado < 24; ++estado) {
        const int tonica = raiz(estado);
        auto &v = m[static_cast<std::size_t>(estado)];
        for (int i : {0, ehMenor(estado) ? 3 : 4, 7}) v[static_cast<std::size_t>(classe(tonica + i))] = 1.0;
        v[static_cast<std::size_t>(tonica)] = 1.2;
        double n = 0.0;
        for (double x : v) n += x * x;
        n = std::sqrt(n);
        for (auto &x : v) x /= n;
    }
    return m;
}

bool temANota(int estado, int nota) {
    if (nota < 0 || estado == SEM_HARMONIA) return false;
    const int d = classe(nota - raiz(estado));
    return d == 0 || d == 7 || d == (ehMenor(estado) ? 3 : 4);
}

// O campo harmônico do tom: as seis tríades do maior relativo e, no modo menor, também a dominante maior
bool doCampo(int estado, const Tonalidade &tom) {
    if (estado == SEM_HARMONIA) return false;
    const int maior = tom.modo == Modo::maior ? tom.tonica : classe(tom.tonica + 3);
    const int d = classe(raiz(estado) - maior);
    if (!ehMenor(estado) && (d == 0 || d == 5 || d == 7)) return true;
    if (ehMenor(estado) && (d == 2 || d == 4 || d == 9)) return true;
    return tom.modo == Modo::menor && !ehMenor(estado) && raiz(estado) == classe(tom.tonica + 7);
}

int distanciaPorQuintas(int a, int b) {
    const int d = classe((b - a) * 7);
    return std::min(d, 12 - d);
}

double percentil85(std::vector<double> v) {
    if (v.empty()) return 0.0;
    std::ranges::sort(v);
    const double pos = 0.85 * static_cast<double>(v.size() - 1);
    const auto i = static_cast<std::size_t>(pos);
    const double f = pos - static_cast<double>(i);
    return i + 1 < v.size() ? v[i] + f * (v[i + 1] - v[i]) : v[i];
}

}  // namespace

CromaDeMeioCompasso croma_por_meio_compasso(const librosa::MatrizFloat &croma, const std::vector<double> &inicios) {
    std::vector<double> marcas;
    for (std::size_t k = 0; k + 1 < inicios.size(); ++k) {
        marcas.push_back(inicios[k]);
        marcas.push_back(0.5 * (inicios[k] + inicios[k + 1]));
    }
    if (!inicios.empty()) marcas.push_back(inicios.back());
    const Matriz m = agregar_por_compasso(croma, librosa::time_to_frames(marcas, SR_ANALISE));
    CromaDeMeioCompasso colunas(m.colunas);
    for (std::size_t w = 0; w < m.colunas; ++w) {
        for (std::size_t r = 0; r < 12 && r < m.linhas; ++r) colunas[w][r] = m.em(r, w);
    }
    return colunas;
}

double transicao_harmonica(int de, int para, bool noMeio, const Tonalidade &tom) {
    if (de == para) return 0.0;
    if (de == SEM_HARMONIA || para == SEM_HARMONIA) return 0.0;  // entrar e sair do silêncio é de graça: quem decide é a emissão
    double custo = TROCA_CROMATICA;
    if (doCampo(para, tom)) {
        custo = TROCA_DIATONICA;
    } else if (distanciaPorQuintas(raiz(de), raiz(para)) <= 2) {
        custo = TROCA_POR_QUINTAS;
    }
    return noMeio ? custo + TROCA_NO_MEIO : custo;
}

std::vector<int> decodificar_harmonia(const CromaDeMeioCompasso &porMeio, const std::vector<int> &notas_baixo, const Tonalidade &tom) {
    const std::size_t n = porMeio.size();
    if (n == 0) return {};
    static const auto M = modelos();
    // a energia de cada metade e o limiar dos acordes da análise v1 (0,1 do percentil 85): abaixo dele, só o estado sem harmonia
    std::vector<double> energia(n, 0.0);
    for (std::size_t w = 0; w < n; ++w) {
        for (std::size_t r = 0; r < 12; ++r) energia[w] += porMeio[w][r];
    }
    const double limiar = 0.1 * percentil85(energia);
    std::vector<std::array<double, ESTADOS_DA_HARMONIA>> emissao(n);
    for (std::size_t w = 0; w < n; ++w) {
        auto &e = emissao[w];
        e.fill(IMPOSSIVEL);
        if (energia[w] < limiar || energia[w] <= 0.0) {
            e[SEM_HARMONIA] = 0.0;
            continue;
        }
        double norma = 0.0;
        for (std::size_t r = 0; r < 12; ++r) norma += porMeio[w][r] * porMeio[w][r];
        norma = std::sqrt(norma) + 1e-9;
        const std::size_t compasso = w / 2;
        const int baixo = compasso < notas_baixo.size() ? notas_baixo[compasso] : -1;
        for (int s = 0; s < 24; ++s) {
            double similaridade = 0.0;
            for (std::size_t r = 0; r < 12; ++r) similaridade += porMeio[w][r] / norma * M[static_cast<std::size_t>(s)][r];
            if (temANota(s, baixo)) similaridade += BONUS_DO_BAIXO;
            e[static_cast<std::size_t>(s)] = ESCALA_DA_EMISSAO * similaridade;
        }
    }
    // Viterbi: o empate fica com o estado de menor índice, de onde vem e para onde vai
    std::vector<std::array<double, ESTADOS_DA_HARMONIA>> delta(n);
    std::vector<std::array<int, ESTADOS_DA_HARMONIA>> volta(n);
    delta[0] = emissao[0];
    for (std::size_t w = 1; w < n; ++w) {
        const bool noMeio = w % 2 == 1;
        for (int s = 0; s < ESTADOS_DA_HARMONIA; ++s) {
            double melhor = IMPOSSIVEL * 4;
            int de = 0;
            for (int r = 0; r < ESTADOS_DA_HARMONIA; ++r) {
                const double v = delta[w - 1][static_cast<std::size_t>(r)] + transicao_harmonica(r, s, noMeio, tom);
                if (v > melhor) {
                    melhor = v;
                    de = r;
                }
            }
            delta[w][static_cast<std::size_t>(s)] = melhor + emissao[w][static_cast<std::size_t>(s)];
            volta[w][static_cast<std::size_t>(s)] = de;
        }
    }
    std::vector<int> caminho(n);
    int s = 0;
    for (int r = 1; r < ESTADOS_DA_HARMONIA; ++r) {
        if (delta[n - 1][static_cast<std::size_t>(r)] > delta[n - 1][static_cast<std::size_t>(s)]) s = r;
    }
    for (std::size_t w = n; w-- > 0;) {
        caminho[w] = s;
        if (w > 0) s = volta[w][static_cast<std::size_t>(s)];
    }
    return caminho;
}

std::pair<Tonalidade, double> desempatar_relativo(const std::vector<int> &estados, const Analise &analise) {
    const Tonalidade tom = analise.tonalidade;
    const Tonalidade relativo = tom.modo == Modo::maior ? Tonalidade{classe(tom.tonica + 9), Modo::menor}
                                                        : Tonalidade{classe(tom.tonica + 3), Modo::maior};
    const auto tonicaDe = [](const Tonalidade &t) { return t.tonica + (t.modo == Modo::menor ? 12 : 0); };
    std::vector<double> peso(estados.size(), 1.0);
    // o primeiro compasso das seções de mais energia (o refrão), as duas metades
    double maxima = -1.0;
    for (const auto &secao : analise.secoes) maxima = std::max(maxima, secao.energia);
    for (const auto &secao : analise.secoes) {
        if (secao.energia != maxima) continue;
        for (std::size_t w : {2 * static_cast<std::size_t>(secao.compassoInicio), 2 * static_cast<std::size_t>(secao.compassoInicio) + 1}) {
            if (w < peso.size()) peso[w] += PESO_DO_REFRAO;
        }
    }
    // o último acorde (a cadência)
    for (std::size_t w = estados.size(); w-- > 0;) {
        if (estados[w] != SEM_HARMONIA) {
            peso[w] += PESO_DA_CADENCIA;
            break;
        }
    }
    double noTom = 0.0, noRelativo = 0.0;
    for (std::size_t w = 0; w < estados.size(); ++w) {
        if (estados[w] == tonicaDe(tom)) noTom += peso[w];
        if (estados[w] == tonicaDe(relativo)) noRelativo += peso[w];
    }
    if (noTom + noRelativo <= 0.0 || noTom == noRelativo) return {tom, 0.5};
    return noRelativo > noTom ? std::pair{relativo, noRelativo / (noTom + noRelativo)} : std::pair{tom, noTom / (noTom + noRelativo)};
}

HarmoniaViterbi harmonia_viterbi(const librosa::MatrizFloat &croma, const Analise &analise) {
    const auto porMeio = croma_por_meio_compasso(croma, analise.iniciosCompasso);
    const auto estados = decodificar_harmonia(porMeio, analise.notasBaixo, analise.tonalidade);
    HarmoniaViterbi h;
    std::tie(h.tom, h.confianca) = desempatar_relativo(estados, analise);
    for (int s : estados) {
        if (s == SEM_HARMONIA) {
            h.acordes.push_back({-1, QualidadeDoAcorde::indefinida});
        } else {
            h.acordes.push_back({raiz(s), ehMenor(s) ? QualidadeDoAcorde::menor : QualidadeDoAcorde::maior});
        }
    }
    return h;
}

nlohmann::json para_json(const HarmoniaViterbi &harmonia) {
    nlohmann::json acordes = nlohmann::json::array();
    for (const auto &a : harmonia.acordes) acordes.push_back({{"tonica", a.tonica}, {"qualidade", std::string(nome(a.qualidade))}});
    return {{"tom", {{"tonica", harmonia.tom.tonica}, {"modo", std::string(nome(harmonia.tom.modo))}, {"confianca", harmonia.confianca}}},
            {"acordes_meio_compasso", std::move(acordes)}};
}

}  // namespace remix::analise
