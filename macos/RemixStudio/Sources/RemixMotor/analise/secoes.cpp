#include "analise/secoes.hpp"

#include <algorithm>
#include <cmath>
#include <limits>

#include "analise/grade.hpp"
#include "librosa/conversoes.hpp"
#include "librosa/cqt.hpp"
#include "librosa/espectral.hpp"

namespace remix::analise {
namespace {

Frases montar_frases(const Matriz &features, const std::vector<double> &energia_db, const std::vector<double> &vocal, int deslocamento) {
    const auto n = static_cast<int>(features.colunas);
    Frases f;
    if (deslocamento) f.inicios.push_back(0);
    for (int i = deslocamento; i < n; i += FRASE) f.inicios.push_back(i);
    if (f.inicios.size() > 1 && n - f.inicios.back() < FRASE / 2) f.inicios.pop_back();
    const std::size_t nf = f.inicios.size();
    auto fim_da_frase = [&](std::size_t k) { return k + 1 < nf ? f.inicios[k + 1] : n; };

    Matriz timbre(features.linhas, nf);
    std::vector<double> energia(nf), voz(nf);
    for (std::size_t k = 0; k < nf; ++k) {
        const int a = f.inicios[k], b = fim_da_frase(k);
        for (std::size_t r = 0; r < features.linhas; ++r) {
            double s = 0.0;
            for (int t = a; t < b; ++t) s += features.em(r, static_cast<std::size_t>(t));
            timbre.em(r, k) = s / (b - a);
        }
        energia[k] = media(energia_db.data() + a, static_cast<std::size_t>(b - a));
        voz[k] = media(vocal.data() + a, static_cast<std::size_t>(b - a));
    }
    f.matriz = Matriz(features.linhas + 2, nf);
    for (std::size_t r = 0; r < features.linhas; ++r) {
        std::vector<double> linha(nf);
        for (std::size_t k = 0; k < nf; ++k) linha[k] = timbre.em(r, k);
        const auto z = zscore(linha);
        for (std::size_t k = 0; k < nf; ++k) f.matriz.em(r, k) = z[k];
    }
    const auto ze = zscore(energia), zv = zscore(voz);
    for (std::size_t k = 0; k < nf; ++k) {
        f.matriz.em(features.linhas, k) = 2 * ze[k];
        f.matriz.em(features.linhas + 1, k) = 2 * zv[k];
    }
    return f;
}

std::vector<double> novidade_das_frases(const Matriz &m) {
    std::vector<double> nov(m.colunas - 1);
    for (std::size_t k = 0; k + 1 < m.colunas; ++k) {
        double q = 0.0;
        for (std::size_t r = 0; r < m.linhas; ++r) {
            const double d = m.em(r, k + 1) - m.em(r, k);
            q += d * d;
        }
        nov[k] = std::sqrt(q);
    }
    return nov;
}

}  // namespace

Matriz features_por_compasso(const std::vector<float> &y, const std::vector<double> &inicios, Rastro *rastro) {
    const auto frames = librosa::time_to_frames(inicios, SR_ANALISE);
    const auto croma = agregar_por_compasso(librosa::chroma_cqt(y.data(), y.size()), frames);
    const auto mfcc = agregar_por_compasso(librosa::mfcc(y.data(), y.size(), SR_ANALISE, 13), frames);
    Matriz r(croma.linhas + mfcc.linhas, croma.colunas);
    auto copiar = [&](const Matriz &m, std::size_t base) {
        for (std::size_t i = 0; i < m.linhas; ++i) {
            std::vector<double> linha(m.colunas);
            for (std::size_t t = 0; t < m.colunas; ++t) linha[t] = m.em(i, t);
            const auto z = zscore(linha);
            for (std::size_t t = 0; t < m.colunas; ++t) r.em(base + i, t) = static_cast<double>(static_cast<float>(z[t]));
        }
    };
    copiar(croma, 0);
    copiar(mfcc, croma.linhas);
    if (rastro) rastro->gravar("features_por_compasso", r.dados);
    return r;
}

std::vector<double> rms_db_por_compasso(const std::vector<float> &y, const std::vector<double> &inicios) {
    std::vector<std::int64_t> amostras;
    for (double t : inicios) {
        const auto a = static_cast<std::int64_t>(t * SR_ANALISE);  // astype(int) trunca
        amostras.push_back(std::clamp<std::int64_t>(a, 0, static_cast<std::int64_t>(y.size())));
    }
    std::vector<double> db;
    for (std::size_t k = 0; k + 1 < amostras.size(); ++k) {
        const auto a = amostras[k], b = amostras[k + 1];
        if (b > a) {
            double q = 0.0;
            for (auto i = a; i < b; ++i) q += static_cast<double>(y[static_cast<std::size_t>(i)]) * static_cast<double>(y[static_cast<std::size_t>(i)]);
            const float rms = static_cast<float>(std::sqrt(q / static_cast<double>(b - a)));
            db.push_back(static_cast<double>(20.0f * std::log10(rms + 1e-9f)));
        } else {
            db.push_back(-180.0);
        }
    }
    return db;
}

std::vector<double> presenca_vocal(const std::vector<float> &vocal, const std::vector<double> &inicios) {
    const auto db = rms_db_por_compasso(vocal, inicios);
    if (db.empty()) return {};
    const double limiar = std::max(-45.0, percentil(db, 95.0) - 20.0);
    std::vector<double> r(db.size());
    for (std::size_t i = 0; i < db.size(); ++i) r[i] = db[i] > limiar ? 1.0 : 0.0;
    return r;
}

Segmentacao segmentar(const Matriz &features, const std::vector<double> &energia_db, const std::vector<double> &vocal, Rastro *rastro) {
    struct Melhor {
        double nitidez;
        Frases frases;
        std::vector<double> novidade;
        double limiar;
        int deslocamento;
    };
    std::optional<Melhor> melhor;
    nlohmann::json por_deslocamento = nlohmann::json::array();
    for (int d = 0; d < FRASE; ++d) {
        Frases frases = montar_frases(features, energia_db, vocal, d);
        if (frases.matriz.colunas < 3) continue;
        auto nov = novidade_das_frases(frases.matriz);
        const double med = mediana(nov);
        std::vector<double> ordenada = nov;
        std::sort(ordenada.begin(), ordenada.end());
        // np.sort(novidade)[-3:].mean(): com 3 frases só há 2 novidades e a média é das 2 (rastreio dos pytest, 27.1). Somar do maior para o menor
        // mantém os bits de antes quando há 3 ou mais.
        const std::size_t n = ordenada.size(), k = std::min<std::size_t>(3, n);
        double maiores = 0.0;
        for (std::size_t i = 0; i < k; ++i) maiores += ordenada[n - 1 - i];
        const double nitidez = maiores / static_cast<double>(k) / (med + 1e-9);
        std::vector<double> desv;
        for (double v : nov) desv.push_back(std::abs(v - med));
        const double limiar = med + 1.5 * mediana(desv);
        por_deslocamento.push_back({{"deslocamento", d}, {"n_frases", frases.matriz.colunas}, {"nitidez", nitidez}, {"limiar", limiar}});
        if (!melhor || nitidez > melhor->nitidez) melhor = Melhor{nitidez, std::move(frases), std::move(nov), limiar, d};
    }
    Segmentacao s;
    if (!melhor) {
        s.limites = {0};
        s.limiar = std::numeric_limits<double>::infinity();
        s.frases = montar_frases(features, energia_db, vocal, 0);
        return s;
    }
    s.limites = {0};
    for (std::size_t i = 0; i < melhor->novidade.size(); ++i) {
        if (melhor->novidade[i] > melhor->limiar) s.limites.push_back(melhor->frases.inicios[i + 1]);
    }
    s.limiar = melhor->limiar;
    s.frases = std::move(melhor->frases);
    if (rastro) {
        rastro->escalares["segmentacao"] = {{"limites", s.limites}, {"limiar", s.limiar}, {"inicios_das_frases", s.frases.inicios},
                                            {"deslocamento_escolhido", melhor->deslocamento}, {"por_deslocamento", por_deslocamento}};
        rastro->gravar("matriz_das_frases", s.frases.matriz.dados);
    }
    return s;
}

std::string letra_do_rotulo(int indice) {
    std::string letras;
    int n = indice;
    while (true) {
        letras.push_back(static_cast<char>('A' + n % 26));
        n = n / 26 - 1;
        if (n < 0) break;
    }
    std::reverse(letras.begin(), letras.end());
    return letras;
}

std::vector<Secao> montar_secoes(const Segmentacao &segm, const std::vector<double> &energia_db, const std::vector<double> &vocal) {
    const int n = static_cast<int>(energia_db.size());
    std::vector<int> fins(segm.limites.begin() + 1, segm.limites.end());
    fins.push_back(n);
    std::vector<float> medias_db;
    for (std::size_t i = 0; i < fins.size(); ++i) {
        medias_db.push_back(static_cast<float>(media(energia_db.data() + segm.limites[i], static_cast<std::size_t>(fins[i] - segm.limites[i]))));
    }
    const float minimo = *std::min_element(medias_db.begin(), medias_db.end());
    float faixa = *std::max_element(medias_db.begin(), medias_db.end()) - minimo;
    if (faixa == 0.0f) faixa = 1.0f;  // np.ptp(...) or 1.0

    std::vector<std::vector<double>> prototipos;
    std::vector<Secao> secoes;
    for (std::size_t i = 0; i < fins.size(); ++i) {
        const int a = segm.limites[i], b = fins[i];
        std::vector<double> media_coluna(segm.frases.matriz.linhas, 0.0);
        int n_colunas = 0;
        for (std::size_t k = 0; k < segm.frases.inicios.size(); ++k) {
            if (segm.frases.inicios[k] >= a && segm.frases.inicios[k] < b) {
                for (std::size_t r = 0; r < media_coluna.size(); ++r) media_coluna[r] += segm.frases.matriz.em(r, k);
                ++n_colunas;
            }
        }
        for (auto &v : media_coluna) v /= n_colunas;

        int indice = -1;
        double menor = std::numeric_limits<double>::infinity();
        for (std::size_t p = 0; p < prototipos.size(); ++p) {
            double q = 0.0;
            for (std::size_t r = 0; r < media_coluna.size(); ++r) q += (media_coluna[r] - prototipos[p][r]) * (media_coluna[r] - prototipos[p][r]);
            const double dist = std::sqrt(q);
            if (dist < menor) { menor = dist; indice = static_cast<int>(p); }
        }
        std::string rotulo;
        if (indice >= 0 && menor <= segm.limiar) {
            rotulo = letra_do_rotulo(indice);
        } else {
            prototipos.push_back(media_coluna);
            rotulo = letra_do_rotulo(static_cast<int>(prototipos.size()) - 1);
        }
        const float energia = (medias_db[i] - minimo) / faixa;
        Secao s;
        s.id = "S" + std::to_string(i + 1);
        s.rotulo = rotulo;
        s.compassoInicio = a;
        s.compassos = b - a;
        s.energia = arredondar(static_cast<double>(energia), 2);
        s.vocal = arredondar(media(vocal.data() + a, static_cast<std::size_t>(b - a)), 2);
        secoes.push_back(s);
    }
    return secoes;
}

}  // namespace remix::analise
