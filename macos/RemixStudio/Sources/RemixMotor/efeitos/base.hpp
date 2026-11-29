// Base compartilhada dos efeitos de áudio: porta do pedalboard 0.9.26 e do JUCE ddaa091 (6.1.4).
//
// A referência é o binário arm64 do pedalboard em que as fixtures foram capturadas, e não o código-fonte lido em abstrato. Duas
// consequências valem para todos os efeitos (conferidas bit a bit na tarefa 13.6):
// - o pedalboard compila com o clang sem -ffp-contract, e o clang funde `a * b + c` de uma mesma expressão num FMA. O motor
//   compila com -ffp-contract=off, então cada fusão do pedalboard aparece aqui explícita, com `mul_soma_fundida`;
// - no arm64 o JUCE define JUCE_ARM, e com isso JUCE_SNAP_TO_ZERO e JUCE_UNDENORMALISE ficam vazios.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace remix::efeitos {

inline constexpr double PI = 3.14159265358979323846264338327950288;

// juce::dsp::ProcessSpec: taxa, maior bloco que `processar` vai receber e número de canais.
struct Especificacao {
    double taxa = 0.0;
    std::uint32_t bloco_maximo = 0;
    std::uint32_t canais = 0;

    // A condição de JucePlugin::prepare para preparar o bloco DSP de novo (o que zera o estado dos filtros e das linhas de atraso).
    bool precisa_repreparar(const Especificacao &nova) const noexcept {
        return taxa != nova.taxa || bloco_maximo < nova.bloco_maximo || canais != nova.canais;
    }
};

// juce::dsp::AudioBlock de um ProcessContextReplacing: `n_amostras` amostras de cada canal a partir de `inicio`, processadas no lugar.
struct BlocoDeAudio {
    float *const *canais = nullptr;
    std::size_t n_canais = 0;
    std::size_t inicio = 0;
    std::size_t n_amostras = 0;

    float *canal(std::size_t c) const noexcept { return canais[c] + inicio; }
};

// Pedalboard::Plugin: efeito offline que processa blocos no lugar.
class Efeito {
public:
    virtual ~Efeito() = default;

    virtual void preparar(const Especificacao &spec) = 0;
    // Devolve quantas amostras válidas o bloco tem. Se forem menos que `n_amostras`, ficam alinhadas à direita (no fim do bloco).
    virtual int processar(BlocoDeAudio bloco) = 0;
    virtual void resetar() = 0;
    // Plugin::getLatencyHint: só é consultada depois de `preparar`.
    virtual int latencia_estimada() const noexcept { return 0; }
};

// juce::Decibels::decibelsToGain<float>
inline float db_para_ganho(float db, float menos_infinito_db = -100.0f) noexcept {
    return db > menos_infinito_db ? std::pow(10.0f, db * 0.05f) : 0.0f;
}

// `a * b + c` numa expressão só, com o arredondamento único do FMA que o clang gera no pedalboard.
inline float mul_soma_fundida(float a, float b, float c) noexcept { return std::fma(a, b, c); }

// juce::dsp::util::snapToZero<float>: chama JUCE_SNAP_TO_ZERO, que só zera em x86 (JUCE_INTEL). No arm64 é `ignoreUnused` e o
// estado passa intacto entre os blocos (conferido contra o pedalboard com blocos de 1.000 e de 8.192 amostras).
inline void zerar_denormal(float &) noexcept {}

// JUCE_UNDENORMALISE (juce_MathsFunctions.h), usado pelo juce::Reverb: também só existe em x86; no arm64 é vazio.
inline void desdenormalizar(float &) noexcept {}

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

// Porta de juce::dsp::DelayLine<float, DelayLineInterpolationTypes::None>. As posições de escrita e de leitura andam para trás
// (decrementam módulo o tamanho), e `retirar` lê `atraso` posições à frente da leitura: com retirar antes de empurrar, a amostra
// empurrada no instante t sai no instante t + atraso. Com atraso 0, sai o que foi empurrado `tamanho_total` amostras antes.
class LinhaDeAtraso {
public:
    explicit LinhaDeAtraso(int atraso_maximo_amostras = 0) { definir_atraso_maximo(atraso_maximo_amostras); }

    // setMaximumDelayInSamples: realoca os canais que já existem e reseta.
    void definir_atraso_maximo(int max_amostras) {
        tamanho_total_ = std::max(4, max_amostras + 1);
        for (auto &buf : buffers_) buf.assign(static_cast<std::size_t>(tamanho_total_), 0.0f);
        resetar();
    }

    int atraso_maximo() const noexcept { return tamanho_total_ - 1; }
    int atraso() const noexcept { return atraso_; }
    std::size_t canais() const noexcept { return buffers_.size(); }

    void preparar(const Especificacao &spec) {
        buffers_.resize(spec.canais);
        for (auto &buf : buffers_) buf.assign(static_cast<std::size_t>(tamanho_total_), 0.0f);
        pos_escrita_.assign(spec.canais, 0);
        pos_leitura_.assign(spec.canais, 0);
        resetar();
    }

    // setDelay: o JUCE recebe o atraso em float, limita a [0, atraso_maximo] e usa o piso. Os chamadores passam inteiros.
    void definir_atraso(int atraso_amostras) noexcept {
        atraso_ = std::clamp(atraso_amostras, 0, atraso_maximo());
    }

    void resetar() noexcept {
        std::fill(pos_escrita_.begin(), pos_escrita_.end(), 0);
        std::fill(pos_leitura_.begin(), pos_leitura_.end(), 0);
        for (auto &buf : buffers_) std::fill(buf.begin(), buf.end(), 0.0f);
    }

    // pushSample
    void empurrar(std::size_t canal, float amostra) noexcept {
        int &w = pos_escrita_[canal];
        buffers_[canal][static_cast<std::size_t>(w)] = amostra;
        w = (w + tamanho_total_ - 1) % tamanho_total_;
    }

    // popSample(canal), sem trocar o atraso e andando com a leitura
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
