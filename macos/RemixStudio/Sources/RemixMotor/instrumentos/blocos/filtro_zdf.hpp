// Filtros sem atraso no laço (TPT): o corte e a ressonância podem mudar a cada amostra sem estalar nem desafinar. A saturação fica dentro do
// laço, então na ressonância máxima o filtro assobia com nível limitado em vez de crescer sem parar.
#pragma once

#include <algorithm>
#include <cmath>
#include <numbers>

namespace remix::instrumentos {

inline double ganhoDoCorte(double hz, double taxa) {
    return std::tan(std::numbers::pi * std::clamp(hz, 8.0, 0.45 * taxa) / taxa);
}

/// Dois polos, com as três saídas ao mesmo tempo.
class FiltroSVF {
public:
    struct Saida { double baixa, banda, alta; };

    /// `ressonancia` de 0 a 1. O amortecimento nunca chega a zero: 1 dá um Q de 25, não um oscilador.
    Saida processar(double x, double g, double ressonancia) {
        const double k = 2.0 - 1.96 * std::clamp(ressonancia, 0.0, 1.0);
        const double a1 = 1.0 / (1.0 + g * (g + k));
        const double v3 = x - ic2_;
        const double v1 = a1 * (ic1_ + g * v3);
        const double v2 = ic2_ + g * v1;
        ic1_ = conter(2.0 * v1 - ic1_);
        ic2_ = conter(2.0 * v2 - ic2_);
        return {v2, k * v1, x - k * v1 - v2};
    }

private:
    // transparente até perto de 4 e um teto suave a partir daí
    static double conter(double x) { return std::abs(x) < 1.0 ? x : 8.0 * std::tanh(x / 8.0); }
    double ic1_ = 0.0, ic2_ = 0.0;
};

/// Quatro polos em escada, com a realimentação em volta de todos: o filtro dos baixos de sintetizador.
class FiltroEscada {
public:
    double processar(double x, double g, double ressonancia, double empurrao) {
        const double k = 3.9 * std::clamp(ressonancia, 0.0, 1.0);
        const double um = 1.0 / (1.0 + g), G = g * um;
        const double S = um * (G * G * G * s_[0] + G * G * s_[1] + G * s_[2] + s_[3]);
        // a ressonância tira grave da escada; a entrada sobe para o corpo da nota ficar
        double u = (x * (1.0 + 0.45 * k) - k * S) / (1.0 + k * G * G * G * G);
        u = std::tanh(u * empurrao) / empurrao;
        for (double &s : s_) {
            const double v = (u - s) * G;
            u = v + s;
            s = u + v;
        }
        return u;
    }

private:
    double s_[4] = {0.0, 0.0, 0.0, 0.0};
};

/// Tira o nível parado (DC) que a saturação e os captadores deixam.
class SemDC {
public:
    explicit SemDC(double taxa, double hz = 12.0) : r_(std::exp(-2.0 * std::numbers::pi * hz / taxa)) {}
    double processar(double x) {
        const double y = x - x1_ + r_ * y1_;
        x1_ = x;
        y1_ = y;
        return y;
    }

private:
    double r_, x1_ = 0.0, y1_ = 0.0;
};

}  // namespace remix::instrumentos
