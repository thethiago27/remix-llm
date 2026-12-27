// Osciladores sem aliasing: a onda ingênua com os degraus (PolyBLEP) e as quinas (PolyBLAMP) arredondados em volta da amostra em que caem.
// `dt` é a frequência dividida pela taxa, e pode mudar a cada amostra; a fase é contínua, então mudar de nota não estala.
#pragma once

#include <cmath>
#include <numbers>

namespace remix::instrumentos {

inline constexpr double TAU = 2.0 * std::numbers::pi;

inline double hzDaNota(double altura) { return 440.0 * std::exp2((altura - 69.0) / 12.0); }

class Oscilador {
public:
    explicit Oscilador(double faseInicial = 0.0) : fase_(faseInicial - std::floor(faseInicial)) {}

    double seno(double dt) {
        const double y = std::sin(TAU * fase_);
        avancar(dt);
        return y;
    }

    /// Sobe de -1 a 1 e cai no fim do ciclo.
    double serra(double dt) {
        const double y = 2.0 * fase_ - 1.0 - degrau(fase_, dt);
        avancar(dt);
        return y;
    }

    /// `largura` é a parte do ciclo em que a onda está em cima; o nível médio sai, para ela não deslocar o zero.
    double pulso(double dt, double largura) {
        const double outra = envolver(fase_ + 1.0 - largura);
        const double y = (fase_ < largura ? 1.0 : -1.0) + degrau(fase_, dt) - degrau(outra, dt) - (2.0 * largura - 1.0);
        avancar(dt);
        return y;
    }

    double triangulo(double dt) {
        // sobe na primeira metade e desce na segunda; as duas quinas são arredondadas
        double y = fase_ < 0.5 ? 4.0 * fase_ - 1.0 : 3.0 - 4.0 * fase_;
        y += 4.0 * dt * (quina(fase_, dt) - quina(envolver(fase_ + 0.5), dt));
        avancar(dt);
        return y;
    }

    double fase() const { return fase_; }

private:
    static double envolver(double x) { return x - std::floor(x); }

    static double degrau(double t, double dt) {
        if (t < dt) {
            const double x = t / dt;
            return x + x - x * x - 1.0;
        }
        if (t > 1.0 - dt) {
            const double x = (t - 1.0) / dt;
            return x * x + x + x + 1.0;
        }
        return 0.0;
    }

    static double quina(double t, double dt) {
        if (t < dt) {
            const double x = 1.0 - t / dt;
            return x * x * x / 3.0;
        }
        if (t > 1.0 - dt) {
            const double x = 1.0 - (1.0 - t) / dt;
            return x * x * x / 3.0;
        }
        return 0.0;
    }

    void avancar(double dt) { fase_ = envolver(fase_ + dt); }

    double fase_;
};

}  // namespace remix::instrumentos
