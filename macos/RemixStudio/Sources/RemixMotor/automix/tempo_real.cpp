#include "automix/tempo_real.hpp"

#include <algorithm>
#include <cmath>

#include "automix/stretch.hpp"
#include "comum/erros.hpp"

namespace remix::automix {

namespace {

constexpr double kPi = 3.14159265358979323846;

float db_para_linear(double db) { return static_cast<float>(std::pow(10.0, db / 20.0)); }

}  // namespace

void TempoReal::Biquads::usar(const dsp::Sos &sos) {
    coef.clear();
    for (const auto &s : sos) coef.push_back({s[0] / s[3], s[1] / s[3], s[2] / s[3], s[4] / s[3], s[5] / s[3]});
    estado.assign(coef.size(), {0.0, 0.0});
}

double TempoReal::Biquads::passar(double x) noexcept {
    for (std::size_t i = 0; i < coef.size(); ++i) {
        const auto &c = coef[i];
        auto &z = estado[i];
        const double y = c[0] * x + z[0];
        z[0] = c[1] * x - c[3] * y + z[1];
        z[1] = c[2] * x - c[4] * y;
        x = y;
    }
    return x;
}

TempoReal::TempoReal(double taxa_saida) : taxa_(taxa_saida) {
    if (!std::isfinite(taxa_saida) || taxa_saida < 8000.0) throw ErroDeEntrada("taxa de saída inválida para o tempo real.");
    const auto cross = design_lr4_3band(taxa_saida);
    for (auto &d : decks_) {
        for (int c = 0; c < 2; ++c) {
            d.banda[c].lp_baixo.usar(cross.sos_lp_low);
            d.banda[c].ap_alto.usar(cross.sos_ap_high);
            d.banda[c].hp_baixo.usar(cross.sos_hp_low);
            d.banda[c].lp_alto.usar(cross.sos_lp_high);
            d.banda[c].hp_alto.usar(cross.sos_hp_high);
            d.bloco[c].assign(kBloco, 0.0f);
        }
    }
}

void TempoReal::carregar(int deck, const Audio &audio) {
    if (deck < 0 || deck >= kDecks) throw ErroDeEntrada("deck inválido.");
    auto copia = std::make_unique<const Audio>(ensure_stereo(audio));
    const Audio *ptr = copia.get();
    std::lock_guard<std::mutex> trava(guarda_);
    guardados_.push_back(std::move(copia));
    auto &d = decks_[static_cast<std::size_t>(deck)];
    d.tocando.store(false);
    d.posicao_amostras.store(0.0);
    d.audio.store(ptr);
}

void TempoReal::definir(int deck, ParametroDoDeck p, double v) {
    if (deck < 0 || deck >= kDecks || !std::isfinite(v)) return;
    auto &d = decks_[static_cast<std::size_t>(deck)];
    switch (p) {
        case ParametroDoDeck::tocando: d.tocando.store(v != 0.0); break;
        case ParametroDoDeck::posicao_s: d.salto_s.store(std::max(0.0, v)); break;
        case ParametroDoDeck::pitch_percent: d.pitch_percent.store(std::clamp(v, -50.0, 100.0)); break;
        case ParametroDoDeck::ganho: d.ganho.store(std::clamp(v, 0.0, 1.5)); break;
        case ParametroDoDeck::eq_baixo_db: d.eq_db[0].store(std::clamp(v, -24.0, 6.0)); break;
        case ParametroDoDeck::eq_medio_db: d.eq_db[1].store(std::clamp(v, -24.0, 6.0)); break;
        case ParametroDoDeck::eq_alto_db: d.eq_db[2].store(std::clamp(v, -24.0, 6.0)); break;
    }
}

void TempoReal::definir_mestre(double crossfader, double volume) {
    if (std::isfinite(crossfader)) crossfader_.store(std::clamp(crossfader, -1.0, 1.0));
    if (std::isfinite(volume)) volume_.store(std::clamp(volume, 0.0, 1.5));
}

double TempoReal::posicao_s(int deck) const {
    if (deck < 0 || deck >= kDecks) return 0.0;
    const auto &d = decks_[static_cast<std::size_t>(deck)];
    const Audio *a = d.audio.load();
    return a && a->taxa > 0 ? d.posicao_amostras.load() / a->taxa : 0.0;
}

float TempoReal::nivel(int deck) const {
    return deck < 0 || deck >= kDecks ? 0.0f : decks_[static_cast<std::size_t>(deck)].nivel.load();
}

// Lê o deck com varispeed (interpolação linear), passa pelo EQ de 3 bandas e deixa o resultado em d.bloco, já com o peso do fader.
void TempoReal::processar_deck(Deck &d, int32_t quadros, float peso_alvo) noexcept {
    const Audio *a = d.audio.load();
    const double salto = d.salto_s.exchange(-1.0);
    if (a && salto >= 0.0) d.posicao_amostras.store(std::min(salto * a->taxa, static_cast<double>(a->amostras)));
    const bool toca = a && d.tocando.load();
    double pos = d.posicao_amostras.load();
    const double passo = a ? (1.0 + d.pitch_percent.load() / 100.0) * (a->taxa / taxa_) : 0.0;
    const auto n = static_cast<double>(a ? a->amostras : 0);
    float pico = 0.0f;

    // Ganhos que sobem ou descem em rampa dentro do bloco, para não estalar.
    const float g_alvo = static_cast<float>(d.ganho.load()) * peso_alvo;
    const float eq_alvo[3] = {db_para_linear(d.eq_db[0].load()), db_para_linear(d.eq_db[1].load()), db_para_linear(d.eq_db[2].load())};
    const float inv = 1.0f / static_cast<float>(std::max(1, quadros));

    for (int32_t i = 0; i < quadros; ++i) {
        float x[2] = {0.0f, 0.0f};
        if (toca && pos < n - 1.0) {
            const auto i0 = static_cast<int64_t>(pos);
            const auto f = static_cast<float>(pos - static_cast<double>(i0));
            for (int c = 0; c < 2; ++c) x[c] = a->canal(c)[i0] * (1.0f - f) + a->canal(c)[i0 + 1] * f;
            pos += passo;
        } else if (toca) {
            d.tocando.store(false);
        }
        const float t = static_cast<float>(i + 1) * inv;
        const float gl = d.eq_atual[0] + (eq_alvo[0] - d.eq_atual[0]) * t;
        const float gm = d.eq_atual[1] + (eq_alvo[1] - d.eq_atual[1]) * t;
        const float gh = d.eq_atual[2] + (eq_alvo[2] - d.eq_atual[2]) * t;
        const float g = d.ganho_atual + (g_alvo - d.ganho_atual) * t;
        for (int c = 0; c < 2; ++c) {
            Banda &b = d.banda[c];
            const double dado = static_cast<double>(x[c]);
            const double baixo = b.ap_alto.passar(b.lp_baixo.passar(dado));
            const double medio_alto = b.hp_baixo.passar(dado);
            const double medio = b.lp_alto.passar(medio_alto);
            const double alto = b.hp_alto.passar(medio_alto);
            const float y = (static_cast<float>(baixo) * gl + static_cast<float>(medio) * gm + static_cast<float>(alto) * gh) * g;
            d.bloco[c][static_cast<std::size_t>(i)] = y;
            pico = std::max(pico, std::fabs(y));
        }
    }
    for (int k = 0; k < 3; ++k) d.eq_atual[k] = eq_alvo[k];
    d.ganho_atual = g_alvo;
    d.posicao_amostras.store(pos);
    const float anterior = d.nivel.load();
    d.nivel.store(std::max(pico, anterior * 0.85f));
}

void TempoReal::renderizar(float *esq, float *dir, int32_t quadros) noexcept {
    int32_t feito = 0;
    const double u = (crossfader_.load() + 1.0) * 0.5;
    const float peso[kDecks] = {static_cast<float>(std::cos(0.5 * kPi * u)), static_cast<float>(std::sin(0.5 * kPi * u))};
    const auto volume = static_cast<float>(volume_.load());
    while (feito < quadros) {
        const int32_t n = std::min<int32_t>(kBloco, quadros - feito);
        for (int k = 0; k < kDecks; ++k) processar_deck(decks_[static_cast<std::size_t>(k)], n, peso[k]);
        for (int32_t i = 0; i < n; ++i) {
            const auto idx = static_cast<std::size_t>(i);
            const float l = (decks_[0].bloco[0][idx] + decks_[1].bloco[0][idx]) * volume;
            const float r = (decks_[0].bloco[1][idx] + decks_[1].bloco[1][idx]) * volume;
            // Limitador suave: abaixo de 0,8 passa como está; acima disso a curva tanh segura o pico em 1,0.
            auto suave = [](float s) {
                const float a = std::fabs(s);
                return a <= 0.8f ? s : std::copysign(0.8f + 0.2f * std::tanh((a - 0.8f) / 0.2f), s);
            };
            esq[feito + i] = suave(l);
            dir[feito + i] = suave(r);
        }
        feito += n;
    }
}

}  // namespace remix::automix
