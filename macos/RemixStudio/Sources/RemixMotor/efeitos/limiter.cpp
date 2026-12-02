// Implementação de BrickwallLimiter (pedalboard 0.9.26) e Oversampling 4× equiripple de meia banda (JUCE ddaa091).
#include "efeitos/limiter.hpp"

#include <algorithm>
#include <cmath>
#include <complex>
#include <cstring>

#include "comum/erros.hpp"

namespace remix::efeitos {

namespace {

// juce::dsp::FilterDesign::getPartialImpulseResponseHn
std::vector<double> resposta_parcial_hn(int n, double kp) {
    std::vector<double> alpha(static_cast<std::size_t>(2 * n + 1), 0.0);
    alpha[static_cast<std::size_t>(2 * n)] = 1.0 / std::pow(1.0 - kp * kp, n);

    if (n > 0) {
        alpha[static_cast<std::size_t>(2 * n - 2)] =
            -(2.0 * n * kp * kp + 1.0) * alpha[static_cast<std::size_t>(2 * n)];
    }
    if (n > 1) {
        alpha[static_cast<std::size_t>(2 * n - 4)] =
            -(4.0 * n + 1.0 + (n - 1.0) * (2.0 * n - 1.0) * kp * kp) / (2.0 * n) * alpha[static_cast<std::size_t>(2 * n - 2)]
            - (2.0 * n + 1.0) * ((n + 1.0) * kp * kp + 1.0) / (2.0 * n) * alpha[static_cast<std::size_t>(2 * n)];
    }

    for (int k = n; k >= 3; --k) {
        const double c1 = (3.0 * (n * (n + 2) - k * (k - 2)) + 2.0 * k - 3.0 + 2.0 * (k - 2) * (2 * k - 3) * kp * kp)
                          * alpha[static_cast<std::size_t>(2 * k - 4)];
        const double c2 = (3.0 * (n * (n + 2) - (k - 1) * (k + 1)) + 2.0 * (2 * k - 1) + 2.0 * k * (2 * k - 1) * kp * kp)
                          * alpha[static_cast<std::size_t>(2 * k - 2)];
        const double c3 = static_cast<double>(n * (n + 2) - (k - 1) * (k + 1)) * alpha[static_cast<std::size_t>(2 * k)];
        const double c4 = static_cast<double>(n * (n + 2) - (k - 3) * (k - 1));
        alpha[static_cast<std::size_t>(2 * k - 6)] = -(c1 + c2 + c3) / c4;
    }

    std::vector<double> ai(static_cast<std::size_t>(2 * n + 2), 0.0);
    for (int k = 0; k <= n; ++k) {
        ai[static_cast<std::size_t>(2 * k + 1)] = alpha[static_cast<std::size_t>(2 * k)] / static_cast<double>(2 * k + 1);
    }

    std::vector<double> hn(static_cast<std::size_t>(4 * n + 3), 0.0);
    for (int k = 0; k <= n; ++k) {
        hn[static_cast<std::size_t>(2 * n + 1 + (2 * k + 1))] = 0.5 * ai[static_cast<std::size_t>(2 * k + 1)];
        hn[static_cast<std::size_t>(2 * n + 1 - (2 * k + 1))] = 0.5 * ai[static_cast<std::size_t>(2 * k + 1)];
    }
    return hn;
}

double magnitude_fir_em(const std::vector<float> &coefs, double freq_norm) {
    const std::complex<double> j(0.0, 1.0);
    const std::complex<double> z = std::exp(-j * (2.0 * PI * freq_norm));
    std::complex<double> fator(1.0, 0.0);
    std::complex<double> soma(0.0, 0.0);
    for (float c : coefs) {
        soma += static_cast<double>(c) * fator;
        fator *= z;
    }
    return std::abs(soma);
}

}  // namespace

std::vector<float> projetar_fir_meia_banda_equiripple(float largura_transicao_norm, float atenuacao_db) {
    const double wpT = (0.5 - static_cast<double>(largura_transicao_norm)) * PI;
    const double amp = static_cast<double>(atenuacao_db);

    const int n = static_cast<int>(std::lround(std::ceil(
        (amp - 18.18840664 * wpT + 33.64775300) / (18.54155181 * wpT - 29.13196871))));
    const double kp = (n * wpT - 1.57111377 * n + 0.00665857) / (-1.01927560 * n + 0.37221484);
    const double A = (0.01525753 * n + 0.03682344 + 9.24760314 / static_cast<double>(n)) * kp
                     + 1.01701407 + 0.73512298 / static_cast<double>(n);
    const double B = (0.00233667 * n - 1.35418408 + 5.75145813 / static_cast<double>(n)) * kp
                     + 1.02999650 - 0.72759508 / static_cast<double>(n);

    const auto hn = resposta_parcial_hn(n, kp);
    auto hnm = resposta_parcial_hn(n - 1, kp);
    const std::size_t diff = (hn.size() - hnm.size()) / 2;
    std::vector<double> hnm_pad(hn.size(), 0.0);
    std::copy(hnm.begin(), hnm.end(), hnm_pad.begin() + static_cast<std::ptrdiff_t>(diff));

    std::vector<float> provisorio(hn.size());
    for (std::size_t i = 0; i < hn.size(); ++i) {
        provisorio[i] = static_cast<float>(A * hn[i] + B * hnm_pad[i]);
    }

    const double nn = [&] {
        if (n % 2 == 0) return 2.0 * magnitude_fir_em(provisorio, 0.5);
        const double cos_val = std::cos(PI / (2.0 * n + 1.0));
        const double w01 = std::sqrt(kp * kp + (1.0 - kp * kp) * cos_val * cos_val);
        if (std::abs(w01) > 1.0) return 2.0 * magnitude_fir_em(provisorio, 0.5);
        const double om01 = std::acos(-w01);
        return -2.0 * magnitude_fir_em(provisorio, om01 / (2.0 * PI));
    }();

    std::vector<float> coefs(hn.size());
    for (std::size_t i = 0; i < hn.size(); ++i) {
        coefs[i] = static_cast<float>((A * hn[i] + B * hnm_pad[i]) / nn);
    }
    coefs[static_cast<std::size_t>(2 * n + 1)] = 0.5f;
    return coefs;
}

// ---------- Oversampling4x::Estagio2x ----------

Oversampling4x::Estagio2x::Estagio2x(std::size_t canais, float tw_up, float db_up, float tw_down, float db_down)
    : coefs_up(projetar_fir_meia_banda_equiripple(tw_up, db_up)),
      coefs_down(projetar_fir_meia_banda_equiripple(tw_down, db_down)),
      estado_up(canais, std::vector<float>(coefs_up.size(), 0.0f)),
      saida(canais) {}

void Oversampling4x::Estagio2x::preparar(std::size_t amostras_entrada) {
    for (auto &ch : saida) ch.assign(amostras_entrada * 2, 0.0f);
}

void Oversampling4x::Estagio2x::resetar() noexcept {
    for (auto &ch : estado_up) std::fill(ch.begin(), ch.end(), 0.0f);
    for (auto &ch : saida) std::fill(ch.begin(), ch.end(), 0.0f);
}

void Oversampling4x::Estagio2x::processar_subida(const std::vector<std::vector<float>> &entrada,
                                                 std::size_t n_amostras) noexcept {
    const float *fir = coefs_up.data();
    const std::size_t N = coefs_up.size();
    const std::size_t Ndiv2 = N / 2;

    for (std::size_t c = 0; c < entrada.size(); ++c) {
        float *out_buf = saida[c].data();
        float *buf = estado_up[c].data();
        const float *in_buf = entrada[c].data();

        for (std::size_t i = 0; i < n_amostras; ++i) {
            buf[N - 1] = 2.0f * in_buf[i];

            float acc = 0.0f;
            for (std::size_t k = 0; k < Ndiv2; k += 2) {
                acc += (buf[k] + buf[N - k - 1]) * fir[k];
            }

            out_buf[i << 1] = acc;
            out_buf[(i << 1) + 1] = buf[Ndiv2 + 1] * fir[Ndiv2];

            for (std::size_t k = 0; k < N - 2; k += 2) {
                buf[k] = buf[k + 2];
            }
        }
    }
}

float Oversampling4x::Estagio2x::latencia() const noexcept {
    const std::size_t ordem_up = coefs_up.size() - 1;
    const std::size_t ordem_down = coefs_down.size() - 1;
    return static_cast<float>(ordem_up + ordem_down) * 0.5f;
}

// ---------- Oversampling4x ----------

Oversampling4x::Oversampling4x(std::size_t canais, bool qualidade_maxima) : canais_(canais) {
    // 2 estágios (2^2 = 4×) com parâmetros exatos de juce::dsp::Oversampling (filterHalfBandFIREquiripple).
    estagios_.reserve(2);
    for (std::size_t n = 0; n < 2; ++n) {
        const float tw_up = (qualidade_maxima ? 0.10f : 0.12f) * (n == 0 ? 0.5f : 1.0f);
        const float tw_down = (qualidade_maxima ? 0.12f : 0.15f) * (n == 0 ? 0.5f : 1.0f);
        const float db_up = (qualidade_maxima ? -90.0f : -70.0f) + (qualidade_maxima ? 10.0f : 8.0f) * static_cast<float>(n);
        const float db_down = (qualidade_maxima ? -75.0f : -60.0f) + (qualidade_maxima ? 10.0f : 8.0f) * static_cast<float>(n);
        estagios_.emplace_back(canais_, tw_up, db_up, tw_down, db_down);
    }
}

void Oversampling4x::preparar(std::size_t amostras_maximas) {
    std::size_t atual = amostras_maximas;
    for (auto &est : estagios_) {
        est.preparar(atual);
        atual *= 2;
    }
    resetar();
}

void Oversampling4x::resetar() noexcept {
    for (auto &est : estagios_) est.resetar();
}

const std::vector<std::vector<float>> &Oversampling4x::processar_subida(
    const std::vector<std::vector<float>> &entrada, std::size_t n_amostras) noexcept {
    estagios_[0].processar_subida(entrada, n_amostras);
    estagios_[1].processar_subida(estagios_[0].saida, n_amostras * 2);
    return estagios_[1].saida;
}

float Oversampling4x::latencia_em_amostras() const noexcept {
    float latencia = 0.0f;
    std::size_t ordem = 1;
    for (const auto &est : estagios_) {
        ordem *= 2;
        latencia += est.latencia() / static_cast<float>(ordem);
    }
    return latencia;
}

// ---------- BrickwallLimiter ----------

BrickwallLimiter::BrickwallLimiter(float teto_db, float release_ms, float lookahead_ms, bool true_peak) {
    definir_teto_db(teto_db);
    definir_release_ms(release_ms);
    definir_lookahead_ms(lookahead_ms);
    definir_true_peak(true_peak);
}

void BrickwallLimiter::definir_teto_db(float teto_db) {
    if (!std::isfinite(teto_db)) throw ErroDeEntrada("BrickwallLimiter: ceiling_db deve ser finito.");
    teto_db_ = teto_db;
}

void BrickwallLimiter::definir_release_ms(float release_ms) {
    if (!std::isfinite(release_ms) || release_ms <= 0.0f) {
        throw ErroDeEntrada("BrickwallLimiter: release_ms deve ser > 0.");
    }
    release_ms_ = release_ms;
}

void BrickwallLimiter::definir_lookahead_ms(float lookahead_ms) {
    if (!std::isfinite(lookahead_ms) || lookahead_ms <= 0.0f || lookahead_ms > 100.0f) {
        throw ErroDeEntrada("BrickwallLimiter: lookahead_ms deve estar em (0, 100].");
    }
    lookahead_ms_ = lookahead_ms;
}

void BrickwallLimiter::preparar(const Especificacao &spec) {
    const bool spec_mudou = spec_preparada_.precisa_repreparar(spec);
    const bool params_mudaram = (lookahead_ms_ != lookahead_preparado_ms_ || true_peak_ != true_peak_preparado_);
    if (!spec_mudou && !params_mudaram) return;

    spec_preparada_ = spec;
    lookahead_preparado_ms_ = lookahead_ms_;
    true_peak_preparado_ = true_peak_;

    atraso_oversampling_ = 0;
    if (true_peak_preparado_) {
        oversampler_ = std::make_unique<Oversampling4x>(spec.canais, true);
        oversampler_->preparar(spec.bloco_maximo);
        atraso_oversampling_ = static_cast<int>(std::ceil(oversampler_->latencia_em_amostras()));
    } else {
        oversampler_.reset();
    }

    const int lookahead_base = std::max(1, static_cast<int>(spec.taxa * lookahead_preparado_ms_ / 1000.0f));
    lookahead_ativo_ = lookahead_base + atraso_oversampling_;

    linha_atraso_.definir_atraso_maximo(lookahead_ativo_ + 1);
    linha_atraso_.preparar(spec);
    linha_atraso_.definir_atraso(lookahead_ativo_);

    rascunho_.assign(spec.canais, std::vector<float>(spec.bloco_maximo, 0.0f));
    picos_.assign(spec.bloco_maximo, 0.0f);

    resetar();
}

void BrickwallLimiter::resetar() {
    linha_atraso_.resetar();
    if (oversampler_) oversampler_->resetar();
    ganho_atual_ = 1.0f;
    contador_hold_ = 0;
    amostras_fornecidas_ = 0;
    maior_pico_ = 0.0f;
}

int BrickwallLimiter::processar(BlocoDeAudio bloco) {
    const int n_amostras = static_cast<int>(bloco.n_amostras);
    const std::size_t n_canais = bloco.n_canais;

    const float teto_linear = std::pow(10.0f, teto_db_ / 20.0f);
    const float coef_release =
        std::exp(-1.0f / static_cast<float>(std::max(1, static_cast<int>(spec_preparada_.taxa * release_ms_ / 1000.0f))));
    const int lookahead = lookahead_ativo_;

    // Etapa 1: detecção de picos (4× true peak ou por amostra)
    if (true_peak_preparado_ && oversampler_) {
        for (std::size_t c = 0; c < n_canais; ++c) {
            std::memcpy(rascunho_[c].data(), bloco.canal(c), static_cast<std::size_t>(n_amostras) * sizeof(float));
        }
        const auto &sobr = oversampler_->processar_subida(rascunho_, static_cast<std::size_t>(n_amostras));
        const int tam_sobr = n_amostras * 4;
        for (int i = 0; i < n_amostras; ++i) {
            float pico = 0.0f;
            for (std::size_t c = 0; c < n_canais; ++c) {
                const float *ptr = sobr[c].data();
                for (int k = 0; k < 4; ++k) {
                    const int idx = i * 4 + k;
                    if (idx < tam_sobr) {
                        const float s = std::abs(ptr[idx]);
                        if (s > pico) pico = s;
                    }
                }
            }
            picos_[static_cast<std::size_t>(i)] = pico;
        }
    } else {
        for (int i = 0; i < n_amostras; ++i) {
            float pico = 0.0f;
            for (std::size_t c = 0; c < n_canais; ++c) {
                const float s = std::abs(bloco.canal(c)[i]);
                if (s > pico) pico = s;
            }
            picos_[static_cast<std::size_t>(i)] = pico;
        }
    }

    // Etapa 2: envelope de ganho com lookahead + hold + hold-refresh e clipe de segurança
    for (int i = 0; i < n_amostras; ++i) {
        const float pico = picos_[static_cast<std::size_t>(i)];
        maior_pico_ = std::max(maior_pico_, pico);
        const float ganho_alvo = (pico > teto_linear) ? (teto_linear / std::max(pico, 1.0e-30f)) : 1.0f;

        if (ganho_alvo < ganho_atual_) {
            ganho_atual_ = ganho_alvo;
            contador_hold_ = lookahead;
        } else if (ganho_alvo < 1.0f) {
            contador_hold_ = lookahead;
        } else if (contador_hold_ > 0) {
            --contador_hold_;
        } else {
            ganho_atual_ += (1.0f - coef_release) * (1.0f - ganho_atual_);
        }

        for (std::size_t c = 0; c < n_canais; ++c) {
            float *ptr = bloco.canal(c);
            linha_atraso_.empurrar(c, ptr[i]);
            const float atrasada = linha_atraso_.retirar(c);
            ptr[i] = std::clamp(atrasada * ganho_atual_, -teto_linear, teto_linear);
        }
    }

    amostras_fornecidas_ += n_amostras;
    return std::min(n_amostras, std::max(0, amostras_fornecidas_ - lookahead_ativo_));
}

}  // namespace remix::efeitos
