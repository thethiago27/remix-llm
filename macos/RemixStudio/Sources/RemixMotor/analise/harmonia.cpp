#include "analise/harmonia.hpp"

#include <array>
#include <cmath>

#include "analise/grade.hpp"
#include "analise/numerico.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/cqt.hpp"

namespace remix::analise {
namespace {

constexpr std::array<double, 12> PERFIL_MAIOR = {6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88};
constexpr std::array<double, 12> PERFIL_MENOR = {6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17};

double limiar_de_energia(const std::vector<double> &energia) {
    return energia.empty() ? 0.0 : 0.1 * percentil(energia, 85.0);
}

std::vector<double> soma_das_colunas(const Matriz &m) {
    std::vector<double> e(m.colunas, 0.0);
    for (std::size_t t = 0; t < m.colunas; ++t) {
        double s = 0.0;
        for (std::size_t r = 0; r < m.linhas; ++r) s += m.em(r, t);
        e[t] = static_cast<double>(static_cast<float>(s));
    }
    return e;
}

}  // namespace

std::vector<int> notas_do_baixo(const std::vector<float> &base, const std::vector<double> &inicios, Rastro *rastro) {
    librosa::OpcoesChromaCqt op;
    op.fmin = librosa::note_to_hz("E1");
    op.n_octaves = 3;
    op.bins_per_octave = 24;
    op.normalizar = false;
    const auto croma = librosa::chroma_cqt(base.data(), base.size(), op);
    const auto frames = librosa::time_to_frames(inicios, SR_ANALISE);
    const Matriz por_compasso = agregar_por_compasso(croma, frames);
    if (rastro) rastro->gravar("chroma_por_compasso_notas_baixo", por_compasso.dados);
    const auto energia = soma_das_colunas(por_compasso);
    const double limiar = limiar_de_energia(energia);
    std::vector<int> notas;
    for (std::size_t t = 0; t < por_compasso.colunas; ++t) {
        if (!(energia[t] > limiar)) {
            notas.push_back(-1);
            continue;
        }
        std::size_t melhor = 0;
        for (std::size_t r = 1; r < por_compasso.linhas; ++r) if (por_compasso.em(r, t) > por_compasso.em(melhor, t)) melhor = r;
        notas.push_back(static_cast<int>(melhor));
    }
    if (rastro) rastro->escalares["notas_baixo"] = notas;
    return notas;
}

std::vector<Acorde> acordes(const std::vector<float> &fonte, const std::vector<double> &inicios, const std::vector<int> &notas_baixo, Rastro *rastro) {
    librosa::OpcoesChromaCqt op;
    op.fmin = librosa::note_to_hz("C2");
    op.n_octaves = 5;
    const auto croma = librosa::chroma_cqt(fonte.data(), fonte.size(), op);
    const auto frames = librosa::time_to_frames(inicios, SR_ANALISE);
    const Matriz por_compasso = agregar_por_compasso(croma, frames);
    if (rastro) {
        rastro->gravar("chroma_cqt_acordes", croma.dados);
        rastro->gravar("chroma_por_compasso_acordes", por_compasso.dados);
        rastro->escalares["frames_dos_inicios"] = frames;
    }

    struct Modelo {
        int tonica;
        QualidadeDoAcorde qualidade;
        std::array<double, 12> v;
    };
    std::vector<Modelo> modelos;
    for (int tonica = 0; tonica < 12; ++tonica) {
        for (int q = 0; q < 2; ++q) {
            const std::array<int, 3> intervalos = q == 0 ? std::array<int, 3>{0, 4, 7} : std::array<int, 3>{0, 3, 7};
            std::array<double, 12> v{};
            for (int i : intervalos) v[static_cast<std::size_t>((tonica + i) % 12)] = 1.0;
            v[static_cast<std::size_t>(tonica)] = 1.2;  // a tônica pesa um pouco mais que terça e quinta
            double n = 0.0;
            for (double x : v) n += x * x;
            n = std::sqrt(n);
            for (auto &x : v) x /= n;
            modelos.push_back({tonica, q == 0 ? QualidadeDoAcorde::maior : QualidadeDoAcorde::menor, v});
        }
    }

    const auto energia = soma_das_colunas(por_compasso);
    const double limiar = limiar_de_energia(energia);
    std::vector<Acorde> resultado;
    for (std::size_t k = 0; k < por_compasso.colunas; ++k) {
        if (energia[k] < limiar) {
            resultado.push_back({-1, QualidadeDoAcorde::indefinida});
            continue;
        }
        double norma = 0.0;
        for (std::size_t r = 0; r < 12; ++r) norma += por_compasso.em(r, k) * por_compasso.em(r, k);
        norma = static_cast<double>(static_cast<float>(std::sqrt(norma)));
        std::array<double, 12> c{};
        for (std::size_t r = 0; r < 12; ++r) c[r] = static_cast<double>(static_cast<float>(por_compasso.em(r, k) / static_cast<double>(static_cast<float>(norma + 1e-9))));
        const int baixo = k < notas_baixo.size() ? notas_baixo[k] : -1;
        std::array<double, 24> nota{};
        std::size_t melhor = 0;
        for (std::size_t m = 0; m < modelos.size(); ++m) {
            double d = 0.0;
            for (std::size_t r = 0; r < 12; ++r) d += c[r] * modelos[m].v[r];
            nota[m] = d + (modelos[m].tonica == baixo ? 0.08 : 0.0);
            if (nota[m] > nota[melhor]) melhor = m;
        }
        const std::size_t outra = melhor % 2 == 0 ? melhor + 1 : melhor - 1;
        QualidadeDoAcorde qualidade = modelos[melhor].qualidade;
        if (nota[melhor] - nota[outra] < MARGEM_DA_TERCA) qualidade = QualidadeDoAcorde::cinco;
        resultado.push_back({modelos[melhor].tonica, qualidade});
    }
    return resultado;
}

std::array<double, 12> croma_medio(const std::vector<float> &sinal) { return croma_medio(librosa::chroma_cqt(sinal.data(), sinal.size())); }

std::array<double, 12> croma_medio(const librosa::MatrizFloat &croma) {
    std::array<double, 12> m{};
    for (std::size_t r = 0; r < 12; ++r) {
        double s = 0.0;
        for (std::size_t t = 0; t < croma.colunas; ++t) s += croma.em(r, t);
        m[r] = static_cast<double>(static_cast<float>(s / static_cast<double>(croma.colunas)));
    }
    return m;
}

std::array<double, 24> correlacoes_do_tom(const std::array<double, 12> &m) {
    std::array<double, 24> todas{};
    std::size_t i = 0;
    for (const auto &perfil : {PERFIL_MAIOR, PERFIL_MENOR}) {
        for (int t = 0; t < 12; ++t) {
            std::array<double, 12> p{};
            for (int k = 0; k < 12; ++k) p[static_cast<std::size_t>(k)] = perfil[static_cast<std::size_t>(((k - t) % 12 + 12) % 12)];  // np.roll(perfil, t)
            double ma = 0, mp = 0;
            for (int k = 0; k < 12; ++k) { ma += m[static_cast<std::size_t>(k)]; mp += p[static_cast<std::size_t>(k)]; }
            ma /= 12;
            mp /= 12;
            double sab = 0, saa = 0, sbb = 0;
            for (int k = 0; k < 12; ++k) {
                const double a = m[static_cast<std::size_t>(k)] - ma, b = p[static_cast<std::size_t>(k)] - mp;
                sab += a * b;
                saa += a * a;
                sbb += b * b;
            }
            todas[i++] = sab / std::sqrt(saa * sbb);
        }
    }
    return todas;
}

Tonalidade estimar_tonalidade(const std::vector<float> &sinal, Rastro *rastro) {
    const auto m = croma_medio(sinal);
    auto correlacao = [&](const std::array<double, 12> &perfil, int t) {
        std::array<double, 12> p{};
        for (int i = 0; i < 12; ++i) p[static_cast<std::size_t>(i)] = perfil[static_cast<std::size_t>(((i - t) % 12 + 12) % 12)];  // np.roll(perfil, t)
        double ma = 0, mp = 0;
        for (int i = 0; i < 12; ++i) { ma += m[static_cast<std::size_t>(i)]; mp += p[static_cast<std::size_t>(i)]; }
        ma /= 12;
        mp /= 12;
        double sab = 0, saa = 0, sbb = 0;
        for (int i = 0; i < 12; ++i) {
            const double a = m[static_cast<std::size_t>(i)] - ma, b = p[static_cast<std::size_t>(i)] - mp;
            sab += a * b;
            saa += a * a;
            sbb += b * b;
        }
        return sab / std::sqrt(saa * sbb);
    };
    struct Candidato {
        double corr;
        int tonica;
        Modo modo;
    };
    std::vector<double> todas;
    std::vector<Candidato> candidatos;
    for (auto [perfil, modo] : {std::pair{PERFIL_MAIOR, Modo::maior}, std::pair{PERFIL_MENOR, Modo::menor}}) {
        for (int t = 0; t < 12; ++t) {
            const double c = correlacao(perfil, t);
            todas.push_back(c);
            candidatos.push_back({c, t, modo});
        }
    }
    // max() sobre tuplas (corr, tônica, modo): desempata pela maior tônica e por "menor" > "maior"
    Candidato melhor = candidatos[0];
    for (const auto &c : candidatos) {
        const bool maior_que = c.corr > melhor.corr || (c.corr == melhor.corr && (c.tonica > melhor.tonica || (c.tonica == melhor.tonica && c.modo == Modo::menor && melhor.modo == Modo::maior)));
        if (maior_que) melhor = c;
    }
    if (rastro) {
        rastro->gravar("correlacoes_das_24_tonalidades", todas);
        rastro->escalares["tonalidade"] = {{"tonica", melhor.tonica}, {"modo", melhor.modo == Modo::maior ? "maior" : "menor"}, {"correlacao", melhor.corr}};
    }
    return {melhor.tonica, melhor.modo};
}

}  // namespace remix::analise
