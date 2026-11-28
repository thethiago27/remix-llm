// Implementação de Reverb (Freeverb do juce::Reverb no JUCE ddaa091).
#include "efeitos/reverb.hpp"

#include <algorithm>

#include "comum/erros.hpp"

namespace remix::efeitos {

// ---------- FiltroComb ----------

void Reverb::FiltroComb::redimensionar(int tamanho) {
    const int n = std::max(1, tamanho);
    if (static_cast<int>(buffer_.size()) != n) {
        indice_ = 0;
        buffer_.assign(static_cast<std::size_t>(n), 0.0f);
    }
    limpar();
}

void Reverb::FiltroComb::limpar() noexcept {
    ultimo_ = 0.0f;
    std::fill(buffer_.begin(), buffer_.end(), 0.0f);
}

float Reverb::FiltroComb::processar(float entrada, float damp, float feedback) noexcept {
    const int n = static_cast<int>(buffer_.size());
    const float saida = buffer_[static_cast<std::size_t>(indice_)];
    ultimo_ = (saida * (1.0f - damp)) + (ultimo_ * damp);
    desdenormalizar(ultimo_);

    float temp = entrada + (ultimo_ * feedback);
    desdenormalizar(temp);
    buffer_[static_cast<std::size_t>(indice_)] = temp;
    indice_ = (indice_ + 1) % n;
    return saida;
}

// ---------- FiltroAllPass ----------

void Reverb::FiltroAllPass::redimensionar(int tamanho) {
    const int n = std::max(1, tamanho);
    if (static_cast<int>(buffer_.size()) != n) {
        indice_ = 0;
        buffer_.assign(static_cast<std::size_t>(n), 0.0f);
    }
    limpar();
}

void Reverb::FiltroAllPass::limpar() noexcept {
    std::fill(buffer_.begin(), buffer_.end(), 0.0f);
}

float Reverb::FiltroAllPass::processar(float entrada) noexcept {
    const int n = static_cast<int>(buffer_.size());
    const float guardado = buffer_[static_cast<std::size_t>(indice_)];
    float temp = entrada + (guardado * 0.5f);
    desdenormalizar(temp);
    buffer_[static_cast<std::size_t>(indice_)] = temp;
    indice_ = (indice_ + 1) % n;
    return guardado - entrada;
}

// ---------- Reverb ----------

Reverb::Reverb() {
    definir_parametros(Parametros{});
    definir_taxa(44100.0);
}

Reverb::Reverb(const Parametros &params) : Reverb() {
    definir_parametros(params);
}

Reverb::Reverb(float room_size, float damping, float wet_level, float dry_level,
               float width, float freeze_mode)
    : Reverb(Parametros{room_size, damping, wet_level, dry_level, width, freeze_mode}) {}

void Reverb::definir_parametros(const Parametros &params) {
    auto validar_01 = [](float v, const char *nome) {
        if (v < 0.0f || v > 1.0f) {
            throw ErroDeEntrada(std::string("Reverb: ") + nome + " deve estar em [0, 1].");
        }
    };
    validar_01(params.room_size, "room_size");
    validar_01(params.damping, "damping");
    validar_01(params.wet_level, "wet_level");
    validar_01(params.dry_level, "dry_level");
    validar_01(params.width, "width");
    validar_01(params.freeze_mode, "freeze_mode");

    constexpr float wet_scale = 3.0f;
    constexpr float dry_scale = 2.0f;
    const float wet = params.wet_level * wet_scale;

    dry_gain_.definir_alvo(params.dry_level * dry_scale);
    wet_gain1_.definir_alvo(0.5f * wet * (1.0f + params.width));
    wet_gain2_.definir_alvo(0.5f * wet * (1.0f - params.width));
    ganho_ = congelado(params.freeze_mode) ? 0.0f : 0.015f;
    params_ = params;
    atualizar_amortecimento();
}

void Reverb::atualizar_amortecimento() noexcept {
    constexpr float room_scale = 0.28f;
    constexpr float room_offset = 0.7f;
    constexpr float damp_scale = 0.4f;
    if (congelado(params_.freeze_mode)) {
        damping_.definir_alvo(0.0f);
        feedback_.definir_alvo(1.0f);
    } else {
        damping_.definir_alvo(params_.damping * damp_scale);
        feedback_.definir_alvo(params_.room_size * room_scale + room_offset);
    }
}

void Reverb::definir_taxa(double taxa) {
    static constexpr int afinacoes_comb[NUM_COMBS] = {1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617};
    static constexpr int afinacoes_allpass[NUM_ALLPASS] = {556, 441, 341, 225};
    constexpr int espalhamento_estereo = 23;
    const int taxa_int = static_cast<int>(taxa);

    for (int i = 0; i < NUM_COMBS; ++i) {
        combs_[0][static_cast<std::size_t>(i)].redimensionar((taxa_int * afinacoes_comb[i]) / 44100);
        combs_[1][static_cast<std::size_t>(i)].redimensionar((taxa_int * (afinacoes_comb[i] + espalhamento_estereo)) / 44100);
    }
    for (int i = 0; i < NUM_ALLPASS; ++i) {
        allpasses_[0][static_cast<std::size_t>(i)].redimensionar((taxa_int * afinacoes_allpass[i]) / 44100);
        allpasses_[1][static_cast<std::size_t>(i)].redimensionar((taxa_int * (afinacoes_allpass[i] + espalhamento_estereo)) / 44100);
    }

    constexpr double tempo_suavizacao = 0.01;
    damping_.resetar(taxa, tempo_suavizacao);
    feedback_.resetar(taxa, tempo_suavizacao);
    dry_gain_.resetar(taxa, tempo_suavizacao);
    wet_gain1_.resetar(taxa, tempo_suavizacao);
    wet_gain2_.resetar(taxa, tempo_suavizacao);
}

void Reverb::preparar(const Especificacao &spec) {
    if (spec.canais != 1 && spec.canais != 2) {
        throw ErroDeEntrada("Reverb: suporta apenas 1 ou 2 canais.");
    }
    if (ultima_spec_.precisa_repreparar(spec)) {
        definir_taxa(spec.taxa);
        ultima_spec_ = spec;
    }
}

void Reverb::resetar() {
    for (int c = 0; c < NUM_CANAIS; ++c) {
        for (int i = 0; i < NUM_COMBS; ++i) combs_[static_cast<std::size_t>(c)][static_cast<std::size_t>(i)].limpar();
        for (int i = 0; i < NUM_ALLPASS; ++i) allpasses_[static_cast<std::size_t>(c)][static_cast<std::size_t>(i)].limpar();
    }
}

int Reverb::processar(BlocoDeAudio bloco) {
    const std::size_t n = bloco.n_amostras;
    if (bloco.n_canais == 1) {
        float *amostras = bloco.canal(0);
        for (std::size_t i = 0; i < n; ++i) {
            const float entrada = amostras[i] * ganho_;
            float saida = 0.0f;
            const float damp = damping_.proximo();
            const float fb = feedback_.proximo();
            for (int j = 0; j < NUM_COMBS; ++j) saida += combs_[0][static_cast<std::size_t>(j)].processar(entrada, damp, fb);
            for (int j = 0; j < NUM_ALLPASS; ++j) saida = allpasses_[0][static_cast<std::size_t>(j)].processar(saida);
            const float dry = dry_gain_.proximo();
            const float wet1 = wet_gain1_.proximo();
            amostras[i] = saida * wet1 + amostras[i] * dry;
        }
    } else if (bloco.n_canais == 2) {
        float *esq = bloco.canal(0);
        float *dir = bloco.canal(1);
        for (std::size_t i = 0; i < n; ++i) {
            const float entrada = (esq[i] + dir[i]) * ganho_;
            float out_l = 0.0f;
            float out_r = 0.0f;
            const float damp = damping_.proximo();
            const float fb = feedback_.proximo();
            for (int j = 0; j < NUM_COMBS; ++j) {
                out_l += combs_[0][static_cast<std::size_t>(j)].processar(entrada, damp, fb);
                out_r += combs_[1][static_cast<std::size_t>(j)].processar(entrada, damp, fb);
            }
            for (int j = 0; j < NUM_ALLPASS; ++j) {
                out_l = allpasses_[0][static_cast<std::size_t>(j)].processar(out_l);
                out_r = allpasses_[1][static_cast<std::size_t>(j)].processar(out_r);
            }
            const float dry = dry_gain_.proximo();
            const float wet1 = wet_gain1_.proximo();
            const float wet2 = wet_gain2_.proximo();
            const float l_in = esq[i];
            const float r_in = dir[i];
            esq[i] = out_l * wet1 + out_r * wet2 + l_in * dry;
            dir[i] = out_r * wet1 + out_l * wet2 + r_in * dry;
        }
    } else {
        throw ErroDeEntrada("Reverb: suporta apenas 1 ou 2 canais.");
    }
    return static_cast<int>(n);
}

}  // namespace remix::efeitos
