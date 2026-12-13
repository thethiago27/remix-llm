// Implementação de efeitos::CompressorEstudio (Opto LA-2A, VCA OverEasy Hermite, FET 1176 + Stereo Link + Distorção Soft/Hard).
#include "efeitos/compressor_estudio.hpp"

#include <algorithm>
#include <cmath>
#include <string>

#include "comum/erros.hpp"

namespace remix::efeitos {
namespace {

constexpr double DOIS_PI = 2.0 * PI;

double coef_tempo_ms(double ms, double taxa) noexcept {
    if (ms <= 1e-3) return 0.0;
    return std::exp(-1.0 / std::max(1.0, ms * 0.001 * taxa));
}

float knee_padrao_de(CircuitoCompressor c) noexcept {
    switch (c) {
        case CircuitoCompressor::digital:    return 0.0f;
        case CircuitoCompressor::fet:        return 4.0f;
        case CircuitoCompressor::opto:       return 8.0f;
        case CircuitoCompressor::vcaHermite: return 10.0f;
    }
    return 10.0f;
}

void validar_finito(float v, const char *nome) {
    if (!std::isfinite(v)) {
        throw ErroDeEntrada(std::string("CompressorEstudio: ") + nome + " precisa ser finito.");
    }
}

}  // namespace

CompressorEstudio::CompressorEstudio() {
    definir_parametros(ParametrosCompressorEstudio{});
}

CompressorEstudio::CompressorEstudio(const ParametrosCompressorEstudio &params) : CompressorEstudio() {
    definir_parametros(params);
}

void CompressorEstudio::definir_parametros(const ParametrosCompressorEstudio &params) {
    validar_finito(params.threshold_db, "threshold_db");
    validar_finito(params.ratio, "ratio");
    validar_finito(params.attack_ms, "attack_ms");
    validar_finito(params.release_ms, "release_ms");
    validar_finito(params.knee_db, "knee_db");
    validar_finito(params.mix, "mix");
    if (params.ratio < 1.0f) throw ErroDeEntrada("CompressorEstudio: ratio deve ser >= 1.0.");
    if (params.attack_ms < 0.05f) throw ErroDeEntrada("CompressorEstudio: attack_ms deve ser >= 0.05.");
    if (params.release_ms < 5.0f) throw ErroDeEntrada("CompressorEstudio: release_ms deve ser >= 5.0.");
    if (params.mix < 0.0f || params.mix > 1.0f) throw ErroDeEntrada("CompressorEstudio: mix deve estar em [0, 1].");

    params_ = params;
    knee_efetivo_db_ = (params_.knee_db < 0.0f) ? knee_padrao_de(params_.circuito) : std::clamp(params_.knee_db, 0.0f, 24.0f);
    atualizar_constantes();
}

void CompressorEstudio::atualizar_constantes() noexcept {
    const double atk = static_cast<double>(params_.attack_ms);
    const double rel = static_cast<double>(params_.release_ms);
    switch (params_.circuito) {
        case CircuitoCompressor::digital:
            coef_ataque_ = coef_tempo_ms(atk, taxa_);
            coef_release_ = coef_tempo_ms(rel, taxa_);
            break;
        case CircuitoCompressor::opto:
            coef_ataque_ = coef_tempo_ms(std::max(atk, 8.0), taxa_);
            coef_release_ = coef_tempo_ms(rel, taxa_);
            coef_opto_carga_lenta_ = coef_tempo_ms(45.0, taxa_);
            coef_opto_rel_rapido_ = coef_tempo_ms(std::min(rel, 65.0), taxa_);
            break;
        case CircuitoCompressor::vcaHermite:
            coef_ataque_ = coef_tempo_ms(atk, taxa_);
            coef_release_ = coef_tempo_ms(rel, taxa_);
            coef_auto_rel_media_ = coef_tempo_ms(400.0, taxa_);
            break;
        case CircuitoCompressor::fet:
            coef_ataque_ = coef_tempo_ms(std::min(atk, 2.5), taxa_);
            coef_release_ = coef_tempo_ms(rel, taxa_);
            break;
    }
    coef_dc_ = std::exp(-DOIS_PI * 5.0 / std::max(8000.0, taxa_));
}

float CompressorEstudio::reducao_estatica_db(float nivel_db) const noexcept {
    const double s = 1.0 - 1.0 / static_cast<double>(params_.ratio);
    if (s <= 0.0) return 0.0f;
    const double T = static_cast<double>(params_.threshold_db);
    const double W = static_cast<double>(knee_efetivo_db_);

    if (W <= 1e-4) {
        return (nivel_db > T) ? static_cast<float>(s * (static_cast<double>(nivel_db) - T)) : 0.0f;
    }
    const double x_lo = T - 0.5 * W;
    const double x_hi = T + 0.5 * W;
    const double x = static_cast<double>(nivel_db);
    if (x <= x_lo) return 0.0f;
    if (x >= x_hi) return static_cast<float>(s * (x - T));

    const double u = (x - x_lo) / W;  // em (0, 1)
    if (params_.circuito == CircuitoCompressor::vcaHermite) {
        // Spline cúbica de Hermite OverEasy em 2 segmentos (u in [0, 0.5] e [0.5, 1]):
        // C¹ contínua em u=0 (f=0, f'=0), u=0.5 (f=0.16*sW, f'=0.50*sW), u=1 (f=0.50*sW, f'=sW) e estritamente crescente.
        const double sW = s * W;
        if (u <= 0.5) {
            const double t = 2.0 * u;
            const double t2 = t * t;
            const double t3 = t2 * t;
            const double h01 = -2.0 * t3 + 3.0 * t2;
            const double h11 = t3 - t2;
            return static_cast<float>(h01 * (0.16 * sW) + h11 * (0.25 * sW));
        }
        const double t = 2.0 * (u - 0.5);
        const double t2 = t * t;
        const double t3 = t2 * t;
        const double h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
        const double h10 = t3 - 2.0 * t2 + t;
        const double h01 = -2.0 * t3 + 3.0 * t2;
        const double h11 = t3 - t2;
        return static_cast<float>(h00 * (0.16 * sW) + h10 * (0.25 * sW) + h01 * (0.50 * sW) + h11 * (0.50 * sW));
    }

    // Joelho C¹ quadrático / Hermite simétrico (Opto e FET)
    return static_cast<float>(0.5 * s * W * u * u);
}

void CompressorEstudio::preparar(const Especificacao &spec) {
    if (spec.canais == 0) throw ErroDeEntrada("CompressorEstudio: precisa de ao menos 1 canal.");
    if (ultima_spec_.precisa_repreparar(spec)) {
        taxa_ = std::max(8000.0, spec.taxa);
        estados_.assign(spec.canais, EstadoCanal{});
        atualizar_constantes();
        resetar();
        ultima_spec_ = spec;
    }
}

void CompressorEstudio::resetar() {
    for (auto &e : estados_) e = EstadoCanal{};
}

double CompressorEstudio::calcular_ganho_amostra(std::size_t idx, double nivel_lin) noexcept {
    EstadoCanal &st = estados_[idx];

    if (params_.circuito == CircuitoCompressor::digital) {
        const double c = (nivel_lin > st.env) ? coef_ataque_ : coef_release_;
        st.env = nivel_lin + c * (st.env - nivel_lin);
        const float db = 20.0f * std::log10(static_cast<float>(std::max(st.env, 1e-10)));
        const double gr_db = static_cast<double>(reducao_estatica_db(db));
        return std::pow(10.0, -gr_db / 20.0);
    }

    const float nivel_db = 20.0f * std::log10(static_cast<float>(std::max(nivel_lin, 1e-10)));
    const double gr_alvo = static_cast<double>(reducao_estatica_db(nivel_db));

    if (params_.circuito == CircuitoCompressor::opto) {
        // Estágio rápido (responde a transientes) + estágio lento de memória fotoelétrica T4B
        const double c_fast = (gr_alvo > st.gr_rapido) ? coef_ataque_ : coef_opto_rel_rapido_;
        st.gr_rapido = gr_alvo + c_fast * (st.gr_rapido - gr_alvo);

        double c_slow;
        if (gr_alvo > st.gr_lento) {
            c_slow = coef_opto_carga_lenta_;
        } else {
            const double tau_slow_ms = std::clamp(static_cast<double>(params_.release_ms) * (2.5 + 0.18 * st.gr_lento), 120.0, 1200.0);
            c_slow = coef_tempo_ms(tau_slow_ms, taxa_);
        }
        st.gr_lento = gr_alvo + c_slow * (st.gr_lento - gr_alvo);

        const double gr_aplicada = 0.55 * st.gr_rapido + 0.45 * st.gr_lento;
        return std::pow(10.0, -gr_aplicada / 20.0);
    }

    if (params_.circuito == CircuitoCompressor::vcaHermite) {
        double c;
        if (gr_alvo > st.gr_rapido) {
            c = coef_ataque_;
        } else if (params_.auto_release) {
            const double fator = std::clamp(0.6 + 0.16 * st.gr_lento, 0.6, 2.2);
            c = coef_tempo_ms(static_cast<double>(params_.release_ms) * fator, taxa_);
        } else {
            c = coef_release_;
        }
        st.gr_rapido = gr_alvo + c * (st.gr_rapido - gr_alvo);
        st.gr_lento = st.gr_rapido + coef_auto_rel_media_ * (st.gr_lento - st.gr_rapido);
        return std::pow(10.0, -st.gr_rapido / 20.0);
    }

    // Circuito FET (1176): ataque ultrarrápido e release rápido dependente do nível
    double c;
    if (gr_alvo > st.gr_rapido) {
        c = coef_ataque_;
    } else {
        const double rel_efetivo_ms = std::max(5.0, static_cast<double>(params_.release_ms) / (1.0 + 0.08 * st.gr_rapido));
        c = coef_tempo_ms(rel_efetivo_ms, taxa_);
    }
    st.gr_rapido = gr_alvo + c * (st.gr_rapido - gr_alvo);
    return std::pow(10.0, -st.gr_rapido / 20.0);
}

float CompressorEstudio::aplicar_distorcao(std::size_t canal, float x) noexcept {
    if (params_.distorcao == DistorcaoCompressor::off) return x;
    if (params_.distorcao == DistorcaoCompressor::hard) {
        constexpr double k = 1.35;
        return static_cast<float>(std::tanh(k * static_cast<double>(x)) / k);
    }
    // Distorção polinomial Soft (2ª + 3ª harmônicas sutis) com DC blocker 1-polo a 5 Hz
    const double u = std::clamp(static_cast<double>(x), -1.5, 1.5);
    const double y_bruto = u - 0.08 * u * u * u + 0.03 * u * u;
    EstadoCanal &st = estados_[canal];
    const double y_dc = y_bruto - st.dc_x_ant + coef_dc_ * st.dc_y_ant;
    st.dc_x_ant = y_bruto;
    st.dc_y_ant = y_dc;
    return static_cast<float>(y_dc);
}

int CompressorEstudio::processar(BlocoDeAudio bloco) {
    if (bloco.n_canais == 0) return 0;
    if (estados_.size() < bloco.n_canais) {
        estados_.resize(bloco.n_canais);
    }

    const float mix = params_.mix;
    const float dry = 1.0f - mix;
    const bool linkado = (bloco.n_canais >= 2 && params_.link != ModoLinkEstereo::independente);

    if (linkado) {
        const double inv_canais = 1.0 / static_cast<double>(bloco.n_canais);
        for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
            double det = 0.0;
            if (params_.link == ModoLinkEstereo::max) {
                for (std::size_t c = 0; c < bloco.n_canais; ++c) {
                    det = std::max(det, std::abs(static_cast<double>(bloco.canal(c)[i])));
                }
            } else {
                double soma2 = 0.0;
                for (std::size_t c = 0; c < bloco.n_canais; ++c) {
                    const double v = static_cast<double>(bloco.canal(c)[i]);
                    soma2 += v * v;
                }
                det = std::sqrt(soma2 * inv_canais);
            }

            const float ganho = static_cast<float>(calcular_ganho_amostra(0, det));
            for (std::size_t c = 0; c < bloco.n_canais; ++c) {
                float *buf = bloco.canal(c);
                const float x = buf[i];
                const float comp = aplicar_distorcao(c, ganho * x);
                buf[i] = dry * x + mix * comp;
            }
        }
    } else {
        for (std::size_t c = 0; c < bloco.n_canais; ++c) {
            float *buf = bloco.canal(c);
            for (std::size_t i = 0; i < bloco.n_amostras; ++i) {
                const float x = buf[i];
                const float ganho = static_cast<float>(calcular_ganho_amostra(c, std::abs(static_cast<double>(x))));
                const float comp = aplicar_distorcao(c, ganho * x);
                buf[i] = dry * x + mix * comp;
            }
        }
    }
    return static_cast<int>(bloco.n_amostras);
}

}  // namespace remix::efeitos
