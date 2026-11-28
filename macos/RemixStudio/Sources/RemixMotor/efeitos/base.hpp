// Base compartilhada dos efeitos de áudio (porta do pedalboard 0.9.26 / JUCE ddaa091).
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace remix::efeitos {

inline constexpr double PI = 3.14159265358979323846264338327950288;

struct Especificacao {
    double taxa = 0.0;
    std::uint32_t bloco_maximo = 0;
    std::uint32_t canais = 0;

    bool precisa_repreparar(const Especificacao &nova) const noexcept {
        return taxa != nova.taxa || bloco_maximo < nova.bloco_maximo || canais != nova.canais;
    }
};

struct BlocoDeAudio {
    float *const *canais = nullptr;
    std::size_t n_canais = 0;
    std::size_t inicio = 0;
    std::size_t n_amostras = 0;

    float *canal(std::size_t c) const noexcept { return canais[c] + inicio; }
};

// Interface base de efeito offline, equivalente a `Pedalboard::Plugin`.
class Efeito {
public:
    virtual ~Efeito() = default;

    virtual void preparar(const Especificacao &spec) = 0;
    // Processa no lugar e devolve quantas amostras válidas foram produzidas (alinhadas à direita se < n_amostras).
    virtual int processar(BlocoDeAudio bloco) = 0;
    virtual void resetar() = 0;
    virtual int latencia_estimada() const noexcept { return 0; }
};

// juce::Decibels::decibelsToGain<float>
inline float db_para_ganho(float db, float menos_infinito_db = -100.0f) noexcept {
    return db > menos_infinito_db ? std::pow(10.0f, db * 0.05f) : 0.0f;
}

// juce::dsp::util::snapToZero<float>
inline void zerar_denormal(float &x) noexcept {
    if (x > -1.0e-8f && x < 1.0e-8f) x = 0.0f;
}

// JUCE_UNDENORMALISE do juce::Reverb
inline void desdenormalizar(float &x) noexcept {
    if (!(x < -1.0e-8f || x > 1.0e-8f)) x = 0.0f;
}

// Porta de juce::SmoothedValue<float, ValueSmoothingTypes::Linear>.
class ValorSuavizadoLinear {
public:
    explicit ValorSuavizadoLinear(float inicial = 0.0f) noexcept : atual_(inicial), alvo_(inicial) {}

    void resetar(double taxa, double duracao_s) noexcept {
        resetar(static_cast<int>(std::floor(duracao_s * taxa)));
    }

    void resetar(int passos) noexcept {
        passos_para_alvo_ = passos;
        definir_imediato(alvo_);
    }

    void definir_imediato(float valor) noexcept {
        alvo_ = atual_ = valor;
        restantes_ = 0;
    }

    void definir_alvo(float novo_alvo) noexcept {
        if (novo_alvo == alvo_) return;
        if (passos_para_alvo_ <= 0) {
            definir_imediato(novo_alvo);
            return;
        }
        alvo_ = novo_alvo;
        restantes_ = passos_para_alvo_;
        passo_ = (alvo_ - atual_) / static_cast<float>(restantes_);
    }

    float proximo() noexcept {
        if (restantes_ <= 0) return alvo_;
        --restantes_;
        if (restantes_ > 0) {
            atual_ += passo_;
        } else {
            atual_ = alvo_;
        }
        return atual_;
    }

    float atual() const noexcept { return atual_; }
    float alvo() const noexcept { return alvo_; }

private:
    float atual_ = 0.0f;
    float alvo_ = 0.0f;
    float passo_ = 0.0f;
    int restantes_ = 0;
    int passos_para_alvo_ = 0;
};

// Porta de juce::dsp::DelayLine<float, DelayLineInterpolationTypes::None>.
class LinhaDeAtraso {
public:
    explicit LinhaDeAtraso(int atraso_maximo_amostras = 0) { definir_atraso_maximo(atraso_maximo_amostras); }

    void definir_atraso_maximo(int max_amostras) {
        tamanho_total_ = std::max(4, max_amostras + 1);
        for (auto &buf : buffers_) buf.assign(static_cast<std::size_t>(tamanho_total_), 0.0f);
        resetar();
    }

    int atraso_maximo() const noexcept { return tamanho_total_ - 1; }

    void preparar(const Especificacao &spec) {
        buffers_.resize(spec.canais);
        for (auto &buf : buffers_) buf.assign(static_cast<std::size_t>(tamanho_total_), 0.0f);
        pos_escrita_.assign(spec.canais, 0);
        pos_leitura_.assign(spec.canais, 0);
        resetar();
    }

    void definir_atraso(int atraso_amostras) noexcept {
        atraso_ = std::clamp(atraso_amostras, 0, atraso_maximo());
    }

    void resetar() noexcept {
        std::fill(pos_escrita_.begin(), pos_escrita_.end(), 0);
        std::fill(pos_leitura_.begin(), pos_leitura_.end(), 0);
        for (auto &buf : buffers_) std::fill(buf.begin(), buf.end(), 0.0f);
    }

    void empurrar(std::size_t canal, float amostra) noexcept {
        int &w = pos_escrita_[canal];
        buffers_[canal][static_cast<std::size_t>(w)] = amostra;
        w = (w + tamanho_total_ - 1) % tamanho_total_;
    }

    float retirar(std::size_t canal) noexcept {
        int &r = pos_leitura_[canal];
        const int idx = (r + atraso_) % tamanho_total_;
        const float res = buffers_[canal][static_cast<std::size_t>(idx)];
        r = (r + tamanho_total_ - 1) % tamanho_total_;
        return res;
    }

private:
    std::vector<std::vector<float>> buffers_;
    std::vector<int> pos_escrita_;
    std::vector<int> pos_leitura_;
    int atraso_ = 0;
    int tamanho_total_ = 4;
};

}  // namespace remix::efeitos
