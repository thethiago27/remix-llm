// Envelopes. Os dois partem do nível em que estão: tocar de novo no meio da cauda não zera nada, então não estala.
#pragma once

#include <algorithm>
#include <cmath>
#include <utility>
#include <vector>

namespace remix::instrumentos {

/// Ataque reto, queda e soltura exponenciais.
class EnvelopeDeNota {
public:
    struct Tempos { double ataque = 0.003, queda = 0.2, sustento = 0.7, soltura = 0.05; };

    explicit EnvelopeDeNota(double taxa) : taxa_(taxa) {}

    void atacar(const Tempos &tempos) {
        t_ = tempos;
        passoDoAtaque_ = 1.0 / std::max(1.0, tempos.ataque * taxa_);
        fase_ = Fase::ataque;
    }
    void soltar() { if (fase_ != Fase::parado) fase_ = Fase::soltura; }
    bool ativo() const { return fase_ != Fase::parado; }
    double nivel() const { return nivel_; }

    double proximo() {
        switch (fase_) {
        case Fase::parado: return 0.0;
        case Fase::ataque:
            nivel_ += passoDoAtaque_;
            if (nivel_ >= 1.0) {
                nivel_ = 1.0;
                fase_ = Fase::queda;
            }
            break;
        case Fase::queda: nivel_ = t_.sustento + (nivel_ - t_.sustento) * fator(t_.queda); break;
        case Fase::soltura:
            nivel_ *= fator(t_.soltura);
            if (nivel_ < 1e-5) {
                nivel_ = 0.0;
                fase_ = Fase::parado;
            }
            break;
        }
        return nivel_;
    }

private:
    enum class Fase { parado, ataque, queda, soltura };
    /// `tempo` é o que leva para cair 60 dB.
    double fator(double tempo) const { return std::exp(-6.908 / std::max(1.0, tempo * taxa_)); }

    double taxa_;
    Tempos t_;
    Fase fase_ = Fase::parado;
    double nivel_ = 0.0, passoDoAtaque_ = 1.0;
};

/// Uma curva de controle em (segundos, valor), lida em ordem de tempo.
class CurvaDeControle {
public:
    CurvaDeControle() = default;
    explicit CurvaDeControle(std::vector<std::pair<double, double>> pontos) : pontos_(std::move(pontos)) {}
    bool vazia() const { return pontos_.empty(); }

    double em(double t, double semCurva) {
        if (pontos_.empty()) return semCurva;
        while (i_ + 1 < pontos_.size() && pontos_[i_ + 1].first <= t) ++i_;
        const auto &[ta, va] = pontos_[i_];
        if (t <= ta || i_ + 1 >= pontos_.size()) return va;
        const auto &[tb, vb] = pontos_[i_ + 1];
        return tb > ta ? va + (vb - va) * (t - ta) / (tb - ta) : vb;
    }

private:
    std::vector<std::pair<double, double>> pontos_;
    std::size_t i_ = 0;
};

}  // namespace remix::instrumentos
