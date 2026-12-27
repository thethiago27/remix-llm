// Uma corda por guia de onda: uma linha de atraso leva a onda da pestana ao cavalete e outra a traz de volta. O cavalete devolve a onda
// invertida e um pouco mais abafada, e é daí que sai a perda de cada frequência.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <vector>

#include "instrumentos/blocos/oscilador.hpp"

namespace remix::instrumentos {

/// Linha de atraso com leitura entre amostras por Lagrange de 3ª ordem: não abafa o agudo como a interpolação reta, e o atraso pode andar.
class LinhaDeAtraso {
public:
    explicit LinhaDeAtraso(std::size_t maximo) {
        std::size_t n = 8;
        while (n < maximo + 8) n *= 2;
        x_.assign(n, 0.0);
        mascara_ = n - 1;
    }
    void escrever(double v) { x_[++pos_ & mascara_] = v; }
    /// O valor escrito `atraso` amostras antes do próximo; o mínimo é 2.
    double ler(double atraso) const {
        const double a = std::max(2.0, atraso) - 1.0;
        const auto i = static_cast<std::size_t>(a);
        const double f = a - static_cast<double>(i);
        const double y0 = em(i - 1), y1 = em(i), y2 = em(i + 1), y3 = em(i + 2);
        return y0 * (-f * (f - 1.0) * (f - 2.0) / 6.0) + y1 * ((f + 1.0) * (f - 1.0) * (f - 2.0) / 2.0) + y2 * (-(f + 1.0) * f * (f - 2.0) / 2.0) +
               y3 * ((f + 1.0) * f * (f - 1.0) / 6.0);
    }
    void somar(std::size_t i, double v) { x_[(pos_ - i) & mascara_] += v; }

private:
    double em(std::size_t i) const { return x_[(pos_ - i) & mascara_]; }
    std::vector<double> x_;
    std::size_t mascara_ = 0, pos_ = 0;
};

class CordaGuia {
public:
    CordaGuia(double taxa, double hzMinimo) : taxa_(taxa), indo_(tamanho(taxa, hzMinimo)), voltando_(tamanho(taxa, hzMinimo)) {}

    /// A altura e a perda. `brilho` de 0 a 1 é o quanto o agudo dura; `t60` é o tempo da fundamental para cair 60 dB.
    void ajustar(double hz, double t60, double brilho) {
        const double w = TAU * hz / taxa_;
        a_ = 0.75 - 0.72 * std::clamp(brilho, 0.0, 1.0);
        const double re = 1.0 - a_ * std::cos(w), im = a_ * std::sin(w);
        const double modulo = (1.0 - a_) / std::hypot(re, im);
        // o filtro da perda também atrasa a fundamental: sem descontar o atraso dele, a corda sai grave
        const double atraso = std::atan2(im, re) / w;
        m_ = std::max(3.0, 0.5 * (taxa_ / hz - atraso));
        g_ = std::min(0.99995, std::pow(10.0, -3.0 / (hz * std::max(0.005, t60)))) / modulo;
        // o ganho compensa a perda do filtro na fundamental, sem passar de 1 em nível nenhum
        g_ = std::min(g_, 0.99999);
    }

    /// Puxa a corda a `doCavalete` (fração do comprimento) e solta. O formato é a inclinação da corda dobrada no dedo, com a dobra
    /// arredondada pela largura dele: um dedo largo ou um toque fraco tira agudo.
    void puxar(double doCavalete, double largura, double forca) {
        const double p = m_ * (1.0 - std::clamp(doCavalete, 0.02, 0.98)), meia = std::max(1.0, largura * m_ * 0.5);
        const double antes = 1.0 / p, depois = -1.0 / (m_ - p), escala = forca * 0.5 * std::min(p, m_ - p);
        const auto inclinacao = [&](double x) {
            if (x <= 0.0 || x >= m_) return 0.0;
            const double t = std::clamp((x - p) / meia, -1.0, 1.0);
            const double mistura = 0.5 + 0.5 * std::sin(0.25 * TAU * t);
            return antes + (depois - antes) * mistura;
        };
        // o arredondamento muda um pouco a área; tirar a média mantém a corda sem nível parado
        const auto n = static_cast<std::size_t>(m_);
        double media = 0.0;
        for (std::size_t i = 1; i <= n; ++i) media += inclinacao(static_cast<double>(i));
        media /= static_cast<double>(n);
        // o que está a `x` amostras do começo da linha foi escrito `x` amostras antes da próxima
        for (std::size_t i = 0; i < n; ++i) {
            const double x = static_cast<double>(i + 1);
            indo_.somar(i, -escala * (inclinacao(x) - media));
            voltando_.somar(i, escala * (inclinacao(m_ - x) - media));
        }
    }

    /// Uma amostra, ouvida a `doCavalete` (fração do comprimento) do cavalete.
    double proximo(double doCavalete) {
        const double x = m_ * (1.0 - std::clamp(doCavalete, 0.02, 0.98));
        const double saida = indo_.ler(std::max(2.0, x)) + voltando_.ler(std::max(2.0, m_ - x));
        const double noCavalete = indo_.ler(m_), naPestana = voltando_.ler(m_);
        filtro_ = (1.0 - a_) * noCavalete + a_ * filtro_;
        voltando_.escrever(-g_ * filtro_);
        indo_.escrever(-naPestana);
        return saida;
    }

private:
    static std::size_t tamanho(double taxa, double hzMinimo) { return static_cast<std::size_t>(taxa / hzMinimo) + 8; }
    double taxa_;
    LinhaDeAtraso indo_, voltando_;
    double m_ = 100.0, a_ = 0.3, g_ = 0.99, filtro_ = 0.0;
};

}  // namespace remix::instrumentos
