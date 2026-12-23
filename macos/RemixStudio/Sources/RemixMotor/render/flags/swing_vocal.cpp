// F-SWING-VOCAL (tarefa 36.7): o registro da flag e o atraso das semicolcheias da voz.
#include "render/flags/swing_vocal.hpp"

#include <cmath>
#include <string>
#include <vector>

namespace remix::flags {

void aplicarSwingNaVoz(Audio &voz, const Grade &grade, int totalCompassos, double fracao) {
    const double swing = grade.swing * fracao;
    if (totalCompassos <= 0 || !(swing > 0.0) || voz.amostras <= 0) return;
    const std::int64_t n = voz.amostras;
    const int passos = PASSOS_POR_COMPASSO;

    // A posição reta (sem swing) e com swing de cada semicolcheia do compasso. A borda (k = 0 e k = 16) e as semicolcheias pares ficam no
    // lugar; as ímpares, atrasadas pela fração do swing. As duas listas coincidem nas bordas, então os compassos emendam sem salto.
    std::vector<std::int64_t> reta(static_cast<std::size_t>(passos) + 1), comSwing(static_cast<std::size_t>(passos) + 1);

    for (std::int32_t c = 0; c < voz.canais; ++c) {
        const std::vector<float> entrada(voz.canal(c), voz.canal(c) + n);
        float *saida = voz.canal(c);
        for (int b = 0; b < totalCompassos; ++b) {
            for (int k = 0; k <= passos; ++k) {
                const double atraso = (k % 2 != 0 && k < passos) ? swing : 0.0;
                reta[static_cast<std::size_t>(k)] = grade.amostra(static_cast<double>(b) + static_cast<double>(k) / passos);
                comSwing[static_cast<std::size_t>(k)] =
                    grade.amostra(static_cast<double>(b) + (static_cast<double>(k) + atraso) / passos);
            }
            const std::int64_t ini = comSwing.front();                               // = reta.front(), a borda do compasso
            const std::int64_t fim = std::min(comSwing.back(), n);                   // = reta.back()
            int seg = 0;
            for (std::int64_t i = ini; i < fim; ++i) {
                while (seg < passos - 1 && i >= comSwing[static_cast<std::size_t>(seg) + 1]) ++seg;
                const std::int64_t w0 = comSwing[static_cast<std::size_t>(seg)], w1 = comSwing[static_cast<std::size_t>(seg) + 1];
                const std::int64_t s0 = reta[static_cast<std::size_t>(seg)], s1 = reta[static_cast<std::size_t>(seg) + 1];
                const double frac = w1 > w0 ? static_cast<double>(i - w0) / static_cast<double>(w1 - w0) : 0.0;
                const double pos = static_cast<double>(s0) + frac * static_cast<double>(s1 - s0);
                const std::int64_t p0 = static_cast<std::int64_t>(std::floor(pos));
                const double g = pos - static_cast<double>(p0);
                const double a0 = (p0 >= 0 && p0 < n) ? static_cast<double>(entrada[static_cast<std::size_t>(p0)]) : 0.0;
                const double a1 = (p0 + 1 >= 0 && p0 + 1 < n) ? static_cast<double>(entrada[static_cast<std::size_t>(p0 + 1)]) : 0.0;
                saida[i] = static_cast<float>(a0 * (1.0 - g) + a1 * g);
            }
        }
    }
}

void registrar_swing_vocal(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SWING_VOCAL);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {1};
    flag.buses = {"vocal", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
