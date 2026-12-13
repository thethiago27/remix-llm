// Implementação de efeitos::ReverbFDN (FDN 8 caminhos modulados + Early Reflections + Damping EQ + Mono Maker).
#include "efeitos/reverb_fdn.hpp"

#include <algorithm>
#include <cmath>
#include <string>

#include "comum/erros.hpp"

namespace remix::efeitos {
namespace {

constexpr double INV_SQRT_8 = 0.35355339059327376220;
constexpr double DOIS_PI = 2.0 * PI;

struct PerfilSala {
    double escala_tamanho;
    double rt60_min;
    double rt60_max;
    double corte_hi_hz;
    double att_lo;
    float early_mix;
};

PerfilSala perfil_de(SalaFDN sala) noexcept {
    switch (sala) {
        case SalaFDN::room:       return {0.72, 0.35, 2.00, 4800.0, 0.08, 0.40f};
        case SalaFDN::chamber:    return {0.85, 0.50, 2.80, 5000.0, 0.10, 0.32f};
        case SalaFDN::vocalHall:  return {1.00, 0.65, 4.20, 5800.0, 0.12, 0.22f};
        case SalaFDN::denseRoom:  return {0.92, 0.55, 3.40, 5200.0, 0.10, 0.26f};
        case SalaFDN::airy:       return {1.22, 0.90, 5.80, 7500.0, 0.16, 0.14f};
    }
    return {1.00, 0.65, 4.20, 5800.0, 0.12, 0.22f};
}

// Fast Walsh-Hadamard 8x8 ortogonal (H_8 / sqrt(8)): 24 somas/subtrações, ||H||_2 == 1.
inline void hadamard8(std::array<double, 8> &v) noexcept {
    for (int i = 0; i < 8; i += 2) {
        const double a = v[i], b = v[i + 1];
        v[i] = a + b;
        v[i + 1] = a - b;
    }
    for (int i = 0; i < 8; i += 4) {
        const double a0 = v[i], a1 = v[i + 1], b0 = v[i + 2], b1 = v[i + 3];
        v[i] = a0 + b0;
        v[i + 2] = a0 - b0;
        v[i + 1] = a1 + b1;
        v[i + 3] = a1 - b1;
    }
    for (int i = 0; i < 4; ++i) {
        const double a = v[i], b = v[i + 4];
        v[i] = (a + b) * INV_SQRT_8;
        v[i + 4] = (a - b) * INV_SQRT_8;
    }
}

void validar_faixa(float v, float lo, float hi, const char *nome) {
    if (!std::isfinite(v) || v < lo || v > hi) {
        throw ErroDeEntrada(std::string("ReverbFDN: ") + nome + " fora da faixa válida.");
    }
}

}  // namespace

void ReverbFDN::BiquadDF2T::configurar_hpf_butter2(double corte_hz, double taxa) noexcept {
    const double fc = std::clamp(corte_hz, 5.0, 0.45 * taxa);
    const double w0 = DOIS_PI * fc / taxa;
    const double cos_w0 = std::cos(w0);
    const double sin_w0 = std::sin(w0);
    const double alpha = sin_w0 * 0.70710678118654752440;  // Q = 1 / sqrt(2) (Butterworth 2ª ordem)
    const double a0 = 1.0 + alpha;
    b0 = ((1.0 + cos_w0) * 0.5) / a0;
    b1 = (-(1.0 + cos_w0)) / a0;
    b2 = ((1.0 + cos_w0) * 0.5) / a0;
    a1 = (-2.0 * cos_w0) / a0;
    a2 = (1.0 - alpha) / a0;
}

void ReverbFDN::LinhaCircular::redimensionar(int tamanho) {
    const int n = std::max(4, tamanho);
    if (static_cast<int>(buf.size()) != n) {
        buf.assign(static_cast<std::size_t>(n), 0.0f);
        escrita = 0;
    } else {
        limpar();
    }
}

void ReverbFDN::LinhaCircular::limpar() noexcept {
    std::fill(buf.begin(), buf.end(), 0.0f);
    escrita = 0;
}

ReverbFDN::ReverbFDN() {
    definir_parametros(ParametrosFDN{});
    configurar_para_taxa(44100.0);
}

ReverbFDN::ReverbFDN(const ParametrosFDN &params) : ReverbFDN() {
    definir_parametros(params);
}

void ReverbFDN::definir_parametros(const ParametrosFDN &params) {
    validar_faixa(params.room_size, 0.0f, 1.0f, "room_size");
    validar_faixa(params.damping, 0.0f, 1.0f, "damping");
    validar_faixa(params.wet_level, 0.0f, 1.0f, "wet_level");
    validar_faixa(params.dry_level, 0.0f, 1.0f, "dry_level");
    validar_faixa(params.dry_scale, 0.0f, 4.0f, "dry_scale");
    validar_faixa(params.wet_scale, 0.0f, 4.0f, "wet_scale");
    validar_faixa(params.width, 0.0f, 1.0f, "width");
    validar_faixa(params.pre_delay_ms, 0.0f, 120.0f, "pre_delay_ms");
    validar_faixa(params.mod_depth, 0.0f, 1.0f, "mod_depth");
    validar_faixa(params.mod_rate_hz, 0.1f, 4.0f, "mod_rate_hz");
    if (!std::isfinite(params.mono_maker_hz) ||
        (params.mono_maker_hz != 0.0f && (params.mono_maker_hz < 40.0f || params.mono_maker_hz > 300.0f))) {
        throw ErroDeEntrada("ReverbFDN: mono_maker_hz deve ser 0 ou estar em [40, 300].");
    }

    const bool mudou_sala = params_.sala != params.sala;
    params_ = params;
    if (mudou_sala && taxa_ > 0.0) {
        configurar_para_taxa(taxa_);
    } else if (taxa_ > 0.0) {
        atualizar_coeficientes();
    }
}

void ReverbFDN::configurar_para_taxa(double taxa) {
    taxa_ = std::max(8000.0, taxa);
    const PerfilSala perfil = perfil_de(params_.sala);

    // Pre-delay até 125 ms
    const int max_pre = static_cast<int>(std::ceil(0.125 * taxa_)) + 4;
    for (auto &l : pre_delay_) l.redimensionar(max_pre);

    // Early Reflections: 12 taps estéreo assimétricos (ms), escalados pelo perfil da sala
    static constexpr std::array<double, NUM_TAPS_EARLY> TAPS_L_MS = {
        4.3, 7.9, 11.7, 15.1, 19.3, 23.9, 27.1, 31.7, 36.1, 40.3, 44.9, 49.1
    };
    static constexpr std::array<double, NUM_TAPS_EARLY> TAPS_R_MS = {
        5.1, 8.7, 12.3, 16.7, 20.9, 24.7, 28.9, 33.1, 37.3, 41.9, 46.1, 50.9
    };
    const int max_early = static_cast<int>(std::ceil(0.085 * taxa_)) + 8;
    for (int c = 0; c < 2; ++c) {
        early_buf_[static_cast<std::size_t>(c)].redimensionar(max_early);
        const auto &ms = (c == 0) ? TAPS_L_MS : TAPS_R_MS;
        double norma2 = 0.0;
        for (int k = 0; k < NUM_TAPS_EARLY; ++k) {
            const double t_ms = ms[static_cast<std::size_t>(k)] * perfil.escala_tamanho;
            const int amostras = std::clamp(static_cast<int>(std::llround(t_ms * 0.001 * taxa_)), 1, max_early - 2);
            early_taps_[static_cast<std::size_t>(c)][static_cast<std::size_t>(k)] = amostras;
            const double g = ((k & 1) == 0 ? 1.0 : -1.0) * std::exp(-0.045 * t_ms);
            early_ganhos_[static_cast<std::size_t>(c)][static_cast<std::size_t>(k)] = static_cast<float>(g);
            norma2 += g * g;
        }
        const float inv = (norma2 > 1e-12) ? static_cast<float>(1.0 / std::sqrt(norma2)) : 1.0f;
        for (int k = 0; k < NUM_TAPS_EARLY; ++k) {
            early_ganhos_[static_cast<std::size_t>(c)][static_cast<std::size_t>(k)] *= inv;
        }
    }

    // FDN 8 caminhos com comprimentos mutuamente primos @ 44.1 kHz
    static constexpr std::array<int, NUM_CAMINHOS> PRIMOS_44K = {
        1301, 1487, 1699, 1933, 2179, 2459, 2767, 3089
    };
    const int margem_mod = static_cast<int>(std::ceil(0.002 * taxa_)) + 8;
    const double fator_sr = taxa_ / 44100.0;
    for (int k = 0; k < NUM_CAMINHOS; ++k) {
        const double d = std::max(64.0, std::round(PRIMOS_44K[static_cast<std::size_t>(k)] * fator_sr * perfil.escala_tamanho));
        atrasos_base_[static_cast<std::size_t>(k)] = d;
        tanque_[static_cast<std::size_t>(k)].redimensionar(static_cast<int>(d) + margem_mod + 4);
    }

    atualizar_coeficientes();
    resetar();
}

void ReverbFDN::atualizar_coeficientes() noexcept {
    const PerfilSala perfil = perfil_de(params_.sala);
    early_mix_ = perfil.early_mix;

    // Pre-delay em amostras
    const int max_pre = static_cast<int>(pre_delay_[0].buf.size()) - 2;
    pre_delay_amostras_ = std::clamp(static_cast<int>(std::llround(static_cast<double>(params_.pre_delay_ms) * 0.001 * taxa_)), 0,
                                     std::max(0, max_pre));

    // Ganho de realimentação por linha calibrado para RT60 consistente (estabilidade garantida: g_k <= 0.994)
    const double rt60 = perfil.rt60_min + (perfil.rt60_max - perfil.rt60_min) * std::pow(static_cast<double>(params_.room_size), 1.4);
    for (int k = 0; k < NUM_CAMINHOS; ++k) {
        const double tau_s = atrasos_base_[static_cast<std::size_t>(k)] / taxa_;
        const double g = std::pow(10.0, -3.0 * tau_s / std::max(0.1, rt60));
        ganho_fb_[static_cast<std::size_t>(k)] = std::clamp(g, 0.0, 0.994);
    }

    // PolyLFO: 8 frequências ligeiramente dessintonizadas em torno de mod_rate_hz
    static constexpr std::array<double, NUM_CAMINHOS> RAZOES_LFO = {0.83, 0.91, 0.97, 1.03, 1.09, 1.13, 1.19, 1.27};
    for (int k = 0; k < NUM_CAMINHOS; ++k) {
        lfo_inc_[static_cast<std::size_t>(k)] = DOIS_PI * static_cast<double>(params_.mod_rate_hz) * RAZOES_LFO[static_cast<std::size_t>(k)] / taxa_;
    }
    mod_amp_amostras_ = static_cast<double>(params_.mod_depth) * 0.0012 * taxa_;

    // Damping EQ interno ao loop de feedback (2 filtros passivos |H| <= 1)
    const double fc_hi = std::clamp(perfil.corte_hi_hz, 1200.0, 0.42 * taxa_);
    coef_hi_ = 1.0 - std::exp(-DOIS_PI * fc_hi / taxa_);
    att_hi_ = 0.08 + 0.78 * static_cast<double>(params_.damping);

    const double fc_lo = std::clamp(220.0, 40.0, 0.40 * taxa_);
    coef_lo_ = 1.0 - std::exp(-DOIS_PI * fc_lo / taxa_);
    att_lo_ = perfil.att_lo;

    // Filtros de pós-processamento wet
    if (params_.mono_maker_hz > 0.0f) {
        mono_maker_side_.configurar_hpf_butter2(static_cast<double>(params_.mono_maker_hz), taxa_);
    }
    for (auto &f : hpf_saida_) f.configurar_hpf_butter2(30.0, taxa_);

    // Calibração de ganho wet para paridade energética com o Freeverb do motor
    wet_gain_ = params_.wet_level * 0.55f * params_.wet_scale;
}

void ReverbFDN::preparar(const Especificacao &spec) {
    if (spec.canais != 1 && spec.canais != 2) {
        throw ErroDeEntrada("ReverbFDN: suporta apenas 1 ou 2 canais.");
    }
    if (ultima_spec_.precisa_repreparar(spec)) {
        configurar_para_taxa(spec.taxa);
        ultima_spec_ = spec;
    }
}

void ReverbFDN::resetar() {
    for (auto &l : pre_delay_) l.limpar();
    for (auto &l : early_buf_) l.limpar();
    for (auto &l : tanque_) l.limpar();
    estado_hi_.fill(0.0);
    estado_lo_.fill(0.0);
    for (int k = 0; k < NUM_CAMINHOS; ++k) {
        lfo_fase_[static_cast<std::size_t>(k)] = DOIS_PI * static_cast<double>(k) / static_cast<double>(NUM_CAMINHOS);
    }
    mono_maker_side_.limpar();
    for (auto &f : hpf_saida_) f.limpar();
}

int ReverbFDN::processar(BlocoDeAudio bloco) {
    if (bloco.n_canais != 1 && bloco.n_canais != 2) {
        throw ErroDeEntrada("ReverbFDN: suporta apenas 1 ou 2 canais.");
    }

    const std::size_t n = bloco.n_amostras;
    const float dry_g = ganho_seco();
    const float wet_g = wet_gain_;
    const float width = params_.width;
    const bool usar_mono_maker = params_.mono_maker_hz > 0.0f;
    const float late_mix = 1.0f - 0.5f * early_mix_;
    const bool estereo = (bloco.n_canais == 2);

    float *esq = bloco.canal(0);
    float *dir = estereo ? bloco.canal(1) : nullptr;

    std::array<double, NUM_CAMINHOS> y_linha{};
    std::array<double, NUM_CAMINHOS> fb_misturado{};

    for (std::size_t i = 0; i < n; ++i) {
        const float in_l = esq[i];
        const float in_r = estereo ? dir[i] : in_l;

        // 1. Pre-delay (wet-only)
        pre_delay_[0].empurrar(in_l);
        pre_delay_[1].empurrar(in_r);
        const float pre_l = pre_delay_[0].ler_inteiro(pre_delay_amostras_);
        const float pre_r = pre_delay_[1].ler_inteiro(pre_delay_amostras_);

        // 2. Early Reflections (12 taps estéreo)
        early_buf_[0].empurrar(pre_l);
        early_buf_[1].empurrar(pre_r);
        float er_l = 0.0f;
        float er_r = 0.0f;
        for (int k = 0; k < NUM_TAPS_EARLY; ++k) {
            er_l += early_ganhos_[0][static_cast<std::size_t>(k)] *
                    early_buf_[0].ler_inteiro(early_taps_[0][static_cast<std::size_t>(k)]);
            er_r += early_ganhos_[1][static_cast<std::size_t>(k)] *
                    early_buf_[1].ler_inteiro(early_taps_[1][static_cast<std::size_t>(k)]);
        }

        // 3. Leitura modulada das 8 linhas do FDN (PolyLFO) + Damping EQ interno ao feedback
        for (int k = 0; k < NUM_CAMINHOS; ++k) {
            const auto uk = static_cast<std::size_t>(k);
            double fase = lfo_fase_[uk];
            const double mod = mod_amp_amostras_ * std::sin(fase);
            fase += lfo_inc_[uk];
            if (fase >= DOIS_PI) fase -= DOIS_PI;
            lfo_fase_[uk] = fase;

            const double atraso = std::max(4.0, atrasos_base_[uk] + mod);
            const double bruto = static_cast<double>(tanque_[uk].ler_fracionario(atraso));

            // High-damping passivo (convex blend com lowpass 1-polo)
            estado_hi_[uk] += coef_hi_ * (bruto - estado_hi_[uk]);
            const double apos_hi = (1.0 - att_hi_) * bruto + att_hi_ * estado_hi_[uk];

            // Low-damping passivo (evita acúmulo de lama nos graves na cauda)
            estado_lo_[uk] += coef_lo_ * (apos_hi - estado_lo_[uk]);
            const double amortecido = apos_hi - att_lo_ * estado_lo_[uk];

            y_linha[uk] = amortecido;
            fb_misturado[uk] = amortecido * ganho_fb_[uk];
        }

        // 4. Matriz ortogonal Hadamard 8x8 + reinjeção estéreo decorrelacionada
        hadamard8(fb_misturado);
        for (int k = 0; k < NUM_CAMINHOS; ++k) {
            const auto uk = static_cast<std::size_t>(k);
            const double sinal_in = ((k & 1) == 0 ? static_cast<double>(pre_l) : static_cast<double>(pre_r));
            const double pol = (k < 4) ? INV_SQRT_8 : -INV_SQRT_8;
            tanque_[uk].empurrar(static_cast<float>(fb_misturado[uk] + sinal_in * pol));
        }

        // 5. Projeção de saída estéreo com vetores ortogonais (<wL, wR> == 0)
        const double late_l = (y_linha[0] - y_linha[1] + y_linha[2] - y_linha[3] +
                               y_linha[4] - y_linha[5] + y_linha[6] - y_linha[7]) * INV_SQRT_8;
        const double late_r = (y_linha[0] + y_linha[1] - y_linha[2] - y_linha[3] +
                               y_linha[4] + y_linha[5] - y_linha[6] - y_linha[7]) * INV_SQRT_8;

        // 6. Soma Early + Late -> Mid/Side Width + Mono Maker no Side + HPF 30 Hz
        const double w_l = static_cast<double>(early_mix_) * static_cast<double>(er_l) + static_cast<double>(late_mix) * late_l;
        const double w_r = static_cast<double>(early_mix_) * static_cast<double>(er_r) + static_cast<double>(late_mix) * late_r;

        const double mid = 0.5 * (w_l + w_r);
        double side = 0.5 * (w_l - w_r);
        if (usar_mono_maker) {
            side = mono_maker_side_.processar(side);
        }
        side *= static_cast<double>(width);

        const double wet_l = hpf_saida_[0].processar(mid + side);
        const double wet_r = hpf_saida_[1].processar(mid - side);

        if (estereo) {
            esq[i] = dry_g * in_l + wet_g * static_cast<float>(wet_l);
            dir[i] = dry_g * in_r + wet_g * static_cast<float>(wet_r);
        } else {
            const float wet_mono = 0.5f * static_cast<float>(wet_l + wet_r);
            esq[i] = dry_g * in_l + wet_g * wet_mono;
        }
    }

    return static_cast<int>(n);
}

}  // namespace remix::efeitos
