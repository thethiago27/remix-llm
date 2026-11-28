#include "dsp/filtros.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <numeric>

#include "comum/erros.hpp"

namespace remix::dsp {
namespace {

using Cx = std::complex<double>;
constexpr double PI = 3.141592653589793238462643383279502884;

// Aritmética complexa como a do NumPy (loops.c.src): multiplicação direta e divisão de Smith.
Cx mulc(Cx a, Cx b) { return {a.real() * b.real() - a.imag() * b.imag(), a.real() * b.imag() + a.imag() * b.real()}; }
Cx divc(Cx a, Cx b) {
    const double ar = a.real(), ai = a.imag(), br = b.real(), bi = b.imag();
    if (std::fabs(br) >= std::fabs(bi)) {
        const double rat = bi / br, scl = 1.0 / (br + bi * rat);
        return {(ar + ai * rat) * scl, (ai - ar * rat) * scl};
    }
    const double rat = br / bi, scl = 1.0 / (bi + br * rat);
    return {(ar * rat + ai) * scl, (ai * rat - ar) * scl};
}
Cx escala(double s, Cx a) { return mulc(Cx(s, 0.0), a); }

struct Zpk {
    std::vector<Cx> z, p;
    double k = 1.0;
};

Zpk buttap(int n) {  // protótipo analógico passa-baixa
    Zpk r;
    for (int m = -n + 1; m < n; m += 2) {
        const double fase = (PI * m) / (2.0 * n);
        r.p.push_back(-Cx(std::cos(fase), std::sin(fase)));
    }
    return r;
}

Zpk lp2lp(const Zpk &in, double wo) {
    Zpk r;
    const int grau = static_cast<int>(in.p.size()) - static_cast<int>(in.z.size());
    for (auto z : in.z) r.z.push_back(escala(wo, z));
    for (auto p : in.p) r.p.push_back(escala(wo, p));
    r.k = in.k * std::pow(wo, grau);
    return r;
}

Cx produto_negativo(const std::vector<Cx> &v) {  // np.prod(-v)
    Cx r(1.0, 0.0);
    for (auto x : v) r = mulc(r, -x);
    return r;
}

Zpk lp2hp(const Zpk &in, double wo) {
    Zpk r;
    const int grau = static_cast<int>(in.p.size()) - static_cast<int>(in.z.size());
    for (auto z : in.z) r.z.push_back(divc(Cx(wo, 0.0), z));
    for (auto p : in.p) r.p.push_back(divc(Cx(wo, 0.0), p));
    for (int i = 0; i < grau; ++i) r.z.push_back(Cx(0.0, 0.0));
    r.k = in.k * divc(produto_negativo(in.z), produto_negativo(in.p)).real();
    return r;
}

Zpk lp2bp(const Zpk &in, double wo, double bw) {
    Zpk r;
    const int grau = static_cast<int>(in.p.size()) - static_cast<int>(in.z.size());
    auto raizes = [&](const std::vector<Cx> &v, std::vector<Cx> &saida) {
        std::vector<Cx> lp, mais, menos;
        for (auto x : v) lp.push_back(escala(bw / 2.0, x));
        for (auto x : lp) {
            const Cx raiz = std::sqrt(mulc(x, x) - Cx(wo * wo, 0.0));
            mais.push_back(x + raiz);
            menos.push_back(x - raiz);
        }
        saida = mais;
        saida.insert(saida.end(), menos.begin(), menos.end());
    };
    raizes(in.z, r.z);
    raizes(in.p, r.p);
    for (int i = 0; i < grau; ++i) r.z.push_back(Cx(0.0, 0.0));
    r.k = in.k * std::pow(bw, grau);
    return r;
}

Zpk bilinear(const Zpk &in, double fs) {
    Zpk r;
    const int grau = static_cast<int>(in.p.size()) - static_cast<int>(in.z.size());
    const double fs2 = 2.0 * fs;
    for (auto z : in.z) r.z.push_back(divc(Cx(fs2, 0.0) + z, Cx(fs2, 0.0) - z));
    for (auto p : in.p) r.p.push_back(divc(Cx(fs2, 0.0) + p, Cx(fs2, 0.0) - p));
    for (int i = 0; i < grau; ++i) r.z.push_back(Cx(-1.0, 0.0));
    Cx a(1.0, 0.0), b(1.0, 0.0);
    for (auto z : in.z) a = mulc(a, Cx(fs2, 0.0) - z);
    for (auto p : in.p) b = mulc(b, Cx(fs2, 0.0) - p);
    r.k = in.k * divc(a, b).real();
    return r;
}

// ---- zpk2sos (pairing="nearest", digital) ----

bool real_(Cx x) { return x.imag() == 0.0; }

struct ParRealComplexo {
    std::vector<Cx> complexos;  // um de cada par (parte imaginária positiva)
    std::vector<double> reais;
};

ParRealComplexo cplxreal(std::vector<Cx> z) {
    ParRealComplexo r;
    if (z.empty()) return r;
    const double tol = 100.0 * 2.220446049250313e-16;
    std::stable_sort(z.begin(), z.end(), [](Cx a, Cx b) {  // np.lexsort((abs(imag), real))
        if (a.real() != b.real()) return a.real() < b.real();
        return std::fabs(a.imag()) < std::fabs(b.imag());
    });
    std::vector<Cx> resto;
    for (auto x : z) {
        if (std::fabs(x.imag()) <= tol * std::abs(x)) r.reais.push_back(x.real());
        else resto.push_back(x);
    }
    if (resto.empty()) return r;
    std::vector<Cx> zp, zn;
    for (auto x : resto) (x.imag() > 0 ? zp : zn).push_back(x);
    if (zp.size() != zn.size()) throw ErroDeEntrada("Array contains complex value with no matching conjugate.");
    // dentro de cada corrida de mesma parte real, ordena por |imag| (zp e zn separadamente)
    std::size_t inicio = 0;
    while (inicio < zp.size()) {
        std::size_t fim = inicio + 1;
        while (fim < zp.size() && zp[fim].real() - zp[fim - 1].real() <= tol * std::abs(zp[fim - 1])) ++fim;
        auto por_imag = [](Cx a, Cx b) { return std::fabs(a.imag()) < std::fabs(b.imag()); };
        std::stable_sort(zp.begin() + static_cast<long>(inicio), zp.begin() + static_cast<long>(fim), por_imag);
        std::stable_sort(zn.begin() + static_cast<long>(inicio), zn.begin() + static_cast<long>(fim), por_imag);
        inicio = fim;
    }
    for (std::size_t i = 0; i < zp.size(); ++i) {
        if (std::abs(zp[i] - std::conj(zn[i])) > tol * std::abs(zn[i])) throw ErroDeEntrada("Array contains complex value with no matching conjugate.");
        r.complexos.push_back((zp[i] + std::conj(zn[i])) / 2.0);
    }
    return r;
}

std::vector<Cx> concatenar(const ParRealComplexo &p) {
    std::vector<Cx> v = p.complexos;
    for (auto x : p.reais) v.push_back(Cx(x, 0.0));
    return v;
}

std::size_t mais_proximo(const std::vector<Cx> &de, Cx para, const std::string &quais) {
    std::vector<std::size_t> ordem(de.size());
    std::iota(ordem.begin(), ordem.end(), 0);
    std::stable_sort(ordem.begin(), ordem.end(), [&](std::size_t a, std::size_t b) { return std::abs(de[a] - para) < std::abs(de[b] - para); });
    if (quais == "any") return ordem.front();
    for (auto i : ordem)
        if (real_(de[i]) == (quais == "real")) return i;
    throw ErroDeEntrada("zpk2sos: sem zero do tipo pedido");
}

std::vector<Cx> poly(const std::vector<Cx> &raizes) {  // np.poly: convolução com [1, -raiz]
    std::vector<Cx> a{Cx(1.0, 0.0)};
    for (auto r : raizes) {
        std::vector<Cx> nova(a.size() + 1, Cx(0.0, 0.0));
        const Cx menos_r = -r;
        for (std::size_t i = 0; i < nova.size(); ++i) {
            Cx acc(0.0, 0.0);
            if (i < a.size()) acc = acc + a[i];                      // a[i] * 1
            if (i >= 1) acc = acc + mulc(a[i - 1], menos_r);         // a[i-1] * (-r)
            nova[i] = acc;
        }
        a = nova;
    }
    return a;
}

Secao uma_secao(const std::vector<Cx> &z, const std::vector<Cx> &p, double k) {
    Secao sos{};
    const auto b = poly(z), a = poly(p);
    for (std::size_t i = 0; i < b.size(); ++i) sos[3 - b.size() + i] = k * b[i].real();
    for (std::size_t i = 0; i < a.size(); ++i) sos[6 - a.size() + i] = a[i].real();
    return sos;
}

Sos zpk2sos(std::vector<Cx> z, std::vector<Cx> p, double k) {
    if (z.empty() && p.empty()) return {Secao{k, 0, 0, 1, 0, 0}};
    while (p.size() < z.size()) p.push_back(Cx(0.0, 0.0));
    while (z.size() < p.size()) z.push_back(Cx(0.0, 0.0));
    const std::size_t n_secoes = (std::max(p.size(), z.size()) + 1) / 2;
    if (p.size() % 2 == 1) {
        p.push_back(Cx(0.0, 0.0));
        z.push_back(Cx(0.0, 0.0));
    }
    z = concatenar(cplxreal(z));
    p = concatenar(cplxreal(p));
    auto pior = [](const std::vector<Cx> &v) {  // o mais perto do círculo unitário
        std::size_t melhor = 0;
        for (std::size_t i = 1; i < v.size(); ++i)
            if (std::fabs(1.0 - std::abs(v[i])) < std::fabs(1.0 - std::abs(v[melhor]))) melhor = i;
        return melhor;
    };
    auto apagar = [](std::vector<Cx> &v, std::size_t i) { v.erase(v.begin() + static_cast<long>(i)); };
    auto n_reais = [](const std::vector<Cx> &v) {
        std::size_t c = 0;
        for (auto x : v) c += real_(x) ? 1 : 0;
        return c;
    };
    Sos sos(n_secoes, Secao{});
    for (long si = static_cast<long>(n_secoes) - 1; si >= 0; --si) {
        const std::size_t p1_idx = pior(p);
        const Cx p1 = p[p1_idx];
        apagar(p, p1_idx);
        if (real_(p1) && n_reais(p) == 0) {
            const std::size_t z1_idx = mais_proximo(z, p1, "real");
            const Cx z1 = z[z1_idx];
            apagar(z, z1_idx);
            sos[static_cast<std::size_t>(si)] = uma_secao({z1, Cx(0.0, 0.0)}, {p1, Cx(0.0, 0.0)}, 1.0);
        } else if (p.size() + 1 == z.size() && !real_(p1) && n_reais(p) == 1 && n_reais(z) == 1) {
            const std::size_t z1_idx = mais_proximo(z, p1, "complex");
            const Cx z1 = z[z1_idx];
            apagar(z, z1_idx);
            sos[static_cast<std::size_t>(si)] = uma_secao({z1, std::conj(z1)}, {p1, std::conj(p1)}, 1.0);
        } else {
            Cx p2;
            if (real_(p1)) {
                std::vector<std::size_t> idx_reais;
                std::vector<Cx> so_reais;
                for (std::size_t i = 0; i < p.size(); ++i)
                    if (real_(p[i])) {
                        idx_reais.push_back(i);
                        so_reais.push_back(p[i]);
                    }
                const std::size_t p2_idx = idx_reais[pior(so_reais)];
                p2 = p[p2_idx];
                apagar(p, p2_idx);
            } else {
                p2 = std::conj(p1);
            }
            if (!z.empty()) {
                const std::size_t z1_idx = mais_proximo(z, p1, "any");
                const Cx z1 = z[z1_idx];
                apagar(z, z1_idx);
                if (!real_(z1)) {
                    sos[static_cast<std::size_t>(si)] = uma_secao({z1, std::conj(z1)}, {p1, p2}, 1.0);
                } else if (!z.empty()) {
                    const std::size_t z2_idx = mais_proximo(z, p1, "real");
                    const Cx z2 = z[z2_idx];
                    apagar(z, z2_idx);
                    sos[static_cast<std::size_t>(si)] = uma_secao({z1, z2}, {p1, p2}, 1.0);
                } else {
                    sos[static_cast<std::size_t>(si)] = uma_secao({z1}, {p1, p2}, 1.0);
                }
            } else {
                sos[static_cast<std::size_t>(si)] = uma_secao({}, {p1, p2}, 1.0);
            }
        }
    }
    for (int i = 0; i < 3; ++i) sos[0][static_cast<std::size_t>(i)] *= k;
    return sos;
}

}  // namespace

Sos butter(int ordem, const std::vector<double> &wn_hz, const std::string &btype, double fs) {
    if (ordem < 1) throw ErroDeEntrada("butter: a ordem precisa ser positiva.");
    const bool banda = btype == "bandpass";
    // bandstop existe no SciPy, mas nenhum código do projeto o usa e a porta não foi verificada contra referências: fica de fora.
    if (!banda && btype != "lowpass" && btype != "highpass") throw ErroDeEntrada("butter: btype '" + btype + "' não suportado (use lowpass, highpass ou bandpass).");
    if (wn_hz.size() != (banda ? 2u : 1u)) throw ErroDeEntrada("butter: número de frequências de corte incompatível com o tipo.");
    std::vector<double> wn;
    for (double f : wn_hz) {
        const double normal = 2.0 * f / fs;
        if (!(normal > 0.0 && normal < 1.0)) throw ErroDeEntrada("butter: as frequências de corte precisam ficar entre 0 e fs/2.");
        wn.push_back(normal);
    }
    const double fs2 = 2.0;
    std::vector<double> distorcido;
    for (double w : wn) distorcido.push_back(2.0 * fs2 * std::tan(PI * w / fs2));
    Zpk zpk = buttap(ordem);
    if (btype == "lowpass") zpk = lp2lp(zpk, distorcido[0]);
    else if (btype == "highpass") zpk = lp2hp(zpk, distorcido[0]);
    else {
        const double bw = distorcido[1] - distorcido[0], wo = std::sqrt(distorcido[0] * distorcido[1]);
        zpk = lp2bp(zpk, wo, bw);
    }
    zpk = bilinear(zpk, fs2);
    return zpk2sos(zpk.z, zpk.p, zpk.k);
}

std::vector<double> sosfilt(const Sos &sos, const double *x, std::size_t n, std::vector<std::array<double, 2>> *zi) {
    std::vector<std::array<double, 2>> estado(sos.size(), {0.0, 0.0});
    auto &z = zi ? *zi : estado;
    std::vector<double> y(x, x + n);
    for (std::size_t i = 0; i < n; ++i) {
        double atual = y[i];
        for (std::size_t s = 0; s < sos.size(); ++s) {
            const auto &c = sos[s];
            const double novo = c[0] * atual + z[s][0];
            z[s][0] = c[1] * atual - c[4] * novo + z[s][1];
            z[s][1] = c[2] * atual - c[5] * novo;
            atual = novo;
        }
        y[i] = atual;
    }
    return y;
}

std::vector<std::array<double, 2>> sosfilt_zi(const Sos &sos) {
    std::vector<std::array<double, 2>> zi(sos.size());
    double escala_acumulada = 1.0;
    for (std::size_t s = 0; s < sos.size(); ++s) {
        const double b0 = sos[s][0], b1 = sos[s][1], b2 = sos[s][2];
        const double a0 = sos[s][3], a1 = sos[s][4] / a0, a2 = sos[s][5] / a0;
        const double nb0 = b0 / a0, nb1 = b1 / a0, nb2 = b2 / a0;
        // lfilter_zi: (I - companion(a).T) zi = b[1:] - a[1:] * b[0]
        const double B0 = nb1 - a1 * nb0, B1 = nb2 - a2 * nb0;
        const double det = (1.0 + a1) * 1.0 - (-1.0) * a2;
        zi[s][0] = escala_acumulada * ((B0 * 1.0 - (-1.0) * B1) / det);
        zi[s][1] = escala_acumulada * (((1.0 + a1) * B1 - a2 * B0) / det);
        escala_acumulada *= (b0 + b1 + b2) / (sos[s][3] + sos[s][4] + sos[s][5]);
    }
    return zi;
}

std::vector<double> sosfiltfilt(const Sos &sos, const double *x, std::size_t n) {
    std::size_t zeros_b = 0, zeros_a = 0;
    for (const auto &c : sos) {
        zeros_b += c[2] == 0.0 ? 1 : 0;
        zeros_a += c[5] == 0.0 ? 1 : 0;
    }
    const std::size_t ntaps = 2 * sos.size() + 1 - std::min(zeros_b, zeros_a);
    const std::size_t borda = ntaps * 3;
    if (n <= borda) throw ErroDeEntrada("The length of the input vector x must be greater than padlen, which is " + std::to_string(borda) + ".");
    std::vector<double> ext;  // extensão ímpar
    ext.reserve(n + 2 * borda);
    for (std::size_t i = borda; i >= 1; --i) ext.push_back(2.0 * x[0] - x[i]);
    ext.insert(ext.end(), x, x + n);
    for (std::size_t i = 2; i <= borda + 1; ++i) ext.push_back(2.0 * x[n - 1] - x[n - i]);
    auto zi = sosfilt_zi(sos);
    auto z = zi;
    for (auto &s : z) {
        s[0] *= ext.front();
        s[1] *= ext.front();
    }
    auto y = sosfilt(sos, ext.data(), ext.size(), &z);
    z = zi;
    for (auto &s : z) {
        s[0] *= y.back();
        s[1] *= y.back();
    }
    std::reverse(y.begin(), y.end());
    y = sosfilt(sos, y.data(), y.size(), &z);
    std::reverse(y.begin(), y.end());
    return std::vector<double>(y.begin() + static_cast<long>(borda), y.end() - static_cast<long>(borda));
}

std::vector<double> lfilter(std::vector<double> b, std::vector<double> a, const double *x, std::size_t n, std::vector<double> *zi) {
    if (a.empty() || a[0] == 0.0) throw ErroDeEntrada("lfilter: a[0] precisa ser diferente de zero.");
    const double a0 = a[0];
    if (a0 != 1.0) {
        for (auto &v : b) v /= a0;
        for (auto &v : a) v /= a0;
    }
    const std::size_t ordem = std::max(a.size(), b.size());
    b.resize(ordem, 0.0);
    a.resize(ordem, 0.0);
    std::vector<double> estado(ordem > 0 ? ordem - 1 : 0, 0.0);
    if (zi) {
        if (zi->size() != estado.size()) throw ErroDeEntrada("lfilter: zi com tamanho errado.");
        estado = *zi;
    }
    std::vector<double> y(n);
    for (std::size_t i = 0; i < n; ++i) {
        const double xi = x[i];
        const double yi = ordem > 1 ? estado[0] + b[0] * xi : b[0] * xi;
        for (std::size_t k = 0; k + 1 < ordem; ++k) {
            const double proximo = (k + 2 < ordem) ? estado[k + 1] : 0.0;
            estado[k] = proximo + b[k + 1] * xi - a[k + 1] * yi;
        }
        y[i] = yi;
    }
    if (zi) *zi = estado;
    return y;
}

template <typename T>
void mediana_reflect(const T *entrada, T *saida, std::size_t n, std::size_t passo, std::size_t tamanho) {
    if (n == 0 || tamanho == 0) return;
    const long esquerda = static_cast<long>(tamanho / 2), direita = static_cast<long>((tamanho - 1) / 2);
    const long N = static_cast<long>(n);
    auto refletir = [&](long i) {  // (d c b a | a b c d | d c b a)
        const long periodo = 2 * N;
        long j = ((i % periodo) + periodo) % periodo;
        return j < N ? j : periodo - 1 - j;
    };
    std::vector<T> janela(tamanho);
    for (long i = 0; i < N; ++i) {
        std::size_t k = 0;
        for (long j = i - esquerda; j <= i + direita; ++j) janela[k++] = entrada[static_cast<std::size_t>(refletir(j)) * passo];
        std::nth_element(janela.begin(), janela.begin() + static_cast<long>(tamanho / 2), janela.end());
        saida[static_cast<std::size_t>(i) * passo] = janela[tamanho / 2];
    }
}
template void mediana_reflect<float>(const float *, float *, std::size_t, std::size_t, std::size_t);
template void mediana_reflect<double>(const double *, double *, std::size_t, std::size_t, std::size_t);

std::vector<std::size_t> find_peaks(const double *x, std::size_t n) {
    std::vector<std::size_t> picos;
    if (n < 3) return picos;
    std::size_t i = 1;
    const std::size_t i_max = n - 1;
    while (i < i_max) {
        if (x[i - 1] < x[i]) {
            std::size_t adiante = i + 1;
            while (adiante < i_max && x[adiante] == x[i]) ++adiante;
            if (x[adiante] < x[i]) {
                picos.push_back((i + adiante - 1) / 2);
                i = adiante;
            }
        }
        ++i;
    }
    return picos;
}

std::vector<double> convolve(const std::vector<double> &a_in, const std::vector<double> &v_in, const std::string &modo) {
    if (a_in.empty() || v_in.empty()) throw ErroDeEntrada("convolve: entrada vazia.");
    const auto &a = a_in.size() >= v_in.size() ? a_in : v_in;
    const auto &v = a_in.size() >= v_in.size() ? v_in : a_in;
    const std::size_t na = a.size(), nv = v.size();
    std::vector<double> cheio(na + nv - 1, 0.0);
    for (std::size_t n = 0; n < cheio.size(); ++n) {
        double acc = 0.0;
        const std::size_t k0 = n >= nv - 1 ? n - (nv - 1) : 0, k1 = std::min(n, na - 1);
        for (std::size_t k = k0; k <= k1; ++k) acc += a[k] * v[n - k];
        cheio[n] = acc;
    }
    if (modo == "full") return cheio;
    if (modo == "same") {
        const std::size_t inicio = (nv - 1) / 2;
        return std::vector<double>(cheio.begin() + static_cast<long>(inicio), cheio.begin() + static_cast<long>(inicio + na));
    }
    if (modo == "valid") return std::vector<double>(cheio.begin() + static_cast<long>(nv - 1), cheio.begin() + static_cast<long>(na));
    throw ErroDeEntrada("convolve: modo inválido '" + modo + "'.");
}

}  // namespace remix::dsp
