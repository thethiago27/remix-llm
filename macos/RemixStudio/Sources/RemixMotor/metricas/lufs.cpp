#include "metricas/lufs.hpp"

#include <algorithm>
#include <cmath>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "dsp/filtros.hpp"

namespace remix {
namespace {
constexpr double PI = 3.141592653589793238462643383279502884;
}

Biquad iir_high_shelf(double G, double Q, double fc, double taxa) {
    const double A = std::pow(10.0, G / 40.0);
    const double w0 = 2.0 * PI * (fc / taxa);
    const double alpha = std::sin(w0) / (2.0 * Q);
    const double c = std::cos(w0);
    const double b0 = A * ((A + 1) + (A - 1) * c + 2 * std::sqrt(A) * alpha);
    const double b1 = -2 * A * ((A - 1) + (A + 1) * c);
    const double b2 = A * ((A + 1) + (A - 1) * c - 2 * std::sqrt(A) * alpha);
    const double a0 = (A + 1) - (A - 1) * c + 2 * std::sqrt(A) * alpha;
    const double a1 = 2 * ((A - 1) - (A + 1) * c);
    const double a2 = (A + 1) - (A - 1) * c - 2 * std::sqrt(A) * alpha;
    return {{b0 / a0, b1 / a0, b2 / a0}, {a0 / a0, a1 / a0, a2 / a0}};
}

Biquad iir_high_pass(double /*G*/, double Q, double fc, double taxa) {
    const double w0 = 2.0 * PI * (fc / taxa);
    const double alpha = std::sin(w0) / (2.0 * Q);
    const double c = std::cos(w0);
    const double b0 = (1 + c) / 2, b1 = -(1 + c), b2 = (1 + c) / 2;
    const double a0 = 1 + alpha, a1 = -2 * c, a2 = 1 - alpha;
    return {{b0 / a0, b1 / a0, b2 / a0}, {a0 / a0, a1 / a0, a2 / a0}};
}

std::optional<double> lufs_integrado(const std::vector<std::vector<double>> &canais, double taxa) {
    const double tamanho_do_bloco = 0.400;  // T_g
    if (canais.empty() || canais.size() > 5) throw ErroDeEntrada("Audio must have five channels or less.");
    const std::size_t n_amostras = canais[0].size();
    if (static_cast<double>(n_amostras) < tamanho_do_bloco * taxa) throw ErroDeEntrada("Audio must have length greater than the block size.");

    // filtro K: high_shelf e depois high_pass, canal a canal (lfilter em float64)
    const Biquad estagios[2] = {iir_high_shelf(4.0, 1.0 / std::sqrt(2.0), 1500.0, taxa), iir_high_pass(0.0, 0.5, 38.0, taxa)};
    std::vector<std::vector<double>> y(canais.size());
    for (std::size_t c = 0; c < canais.size(); ++c) {
        y[c] = canais[c];
        for (const auto &e : estagios)
            y[c] = dsp::lfilter({e.b.begin(), e.b.end()}, {e.a.begin(), e.a.end()}, y[c].data(), y[c].size());
    }

    static const double G[5] = {1.0, 1.0, 1.0, 1.41, 1.41};
    const double gama_absoluto = -70.0;
    const double passo = 1.0 - 0.75;
    const double T = static_cast<double>(n_amostras) / taxa;
    const long n_blocos = static_cast<long>(std::nearbyint((T - tamanho_do_bloco) / (tamanho_do_bloco * passo))) + 1;
    const std::size_t nc = canais.size();
    std::vector<std::vector<double>> z(nc, std::vector<double>(static_cast<std::size_t>(std::max(n_blocos, 0L))));
    std::vector<double> quadrados;
    for (std::size_t i = 0; i < nc; ++i) {
        for (long j = 0; j < n_blocos; ++j) {
            const long inf = static_cast<long>(tamanho_do_bloco * (static_cast<double>(j) * passo) * taxa);
            long sup = static_cast<long>(tamanho_do_bloco * (static_cast<double>(j) * passo + 1) * taxa);
            sup = std::min<long>(sup, static_cast<long>(n_amostras));  // a fatia do NumPy termina no fim do vetor
            quadrados.assign(y[i].begin() + inf, y[i].begin() + std::max(inf, sup));
            for (auto &v : quadrados) v = v * v;
            z[i][static_cast<std::size_t>(j)] = (1.0 / (tamanho_do_bloco * taxa)) * soma(quadrados.data(), static_cast<std::int64_t>(quadrados.size()));
        }
    }
    auto soma_ponderada = [&](auto &&valor_do_canal) {  // np.sum([G[i] * v_i ...]) sobre os canais
        std::vector<double> termos(nc);
        for (std::size_t i = 0; i < nc; ++i) termos[i] = G[i] * valor_do_canal(i);
        return soma(termos.data(), static_cast<std::int64_t>(nc));
    };
    std::vector<double> l(static_cast<std::size_t>(std::max(n_blocos, 0L)));
    for (std::size_t j = 0; j < l.size(); ++j) l[j] = -0.691 + 10.0 * std::log10(soma_ponderada([&](std::size_t i) { return z[i][j]; }));

    auto media_dos_blocos = [&](const std::vector<std::size_t> &blocos) {  // np.mean([z[i,j] for j in blocos]) por canal; vazio dá nan
        std::vector<double> m(nc);
        for (std::size_t i = 0; i < nc; ++i) {
            std::vector<double> v;
            for (auto j : blocos) v.push_back(z[i][j]);
            m[i] = v.empty() ? std::nan("") : media(v.data(), static_cast<std::int64_t>(v.size()));
        }
        return m;
    };
    std::vector<std::size_t> absoluto;
    for (std::size_t j = 0; j < l.size(); ++j)
        if (l[j] >= gama_absoluto) absoluto.push_back(j);
    const auto m_abs = media_dos_blocos(absoluto);
    const double gama_relativo = -0.691 + 10.0 * std::log10(soma_ponderada([&](std::size_t i) { return m_abs[i]; })) - 10.0;
    std::vector<std::size_t> relativo;
    for (std::size_t j = 0; j < l.size(); ++j)
        if (l[j] > gama_relativo && l[j] > gama_absoluto) relativo.push_back(j);
    auto m_rel = media_dos_blocos(relativo);
    for (auto &v : m_rel)
        if (std::isnan(v)) v = 0.0;  // np.nan_to_num
    const double final = -0.691 + 10.0 * std::log10(soma_ponderada([&](std::size_t i) { return m_rel[i]; }));
    return std::isfinite(final) ? std::optional<double>(final) : std::nullopt;
}

std::optional<double> lufs_integrado(const Audio &audio) {
    std::vector<std::vector<double>> canais(static_cast<std::size_t>(audio.canais));
    for (int c = 0; c < audio.canais; ++c) canais[static_cast<std::size_t>(c)].assign(audio.canal(c), audio.canal(c) + audio.amostras);
    return lufs_integrado(canais, audio.taxa);
}

}  // namespace remix
