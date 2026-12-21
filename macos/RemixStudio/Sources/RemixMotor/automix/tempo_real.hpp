// tempo_real.hpp: console DJ de dois decks em tempo real sobre o DSP do motor.
// A thread de áudio só chama `renderizar` (sem alocar, sem travar); o resto vem da thread principal por átomos.
// A prévia é aproximada de propósito: o andamento do deck é um varispeed (muda o tom junto), como o pitch de um toca-discos,
// e o EQ é o mesmo crossover LR4 do render offline, com os ganhos suavizados por bloco. Não bate amostra a amostra com o render.
#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

#include "automix/crossover.hpp"
#include "comum/audio.hpp"

namespace remix::automix {

enum class ParametroDoDeck : int32_t {
    tocando = 0,        // 0 ou 1
    posicao_s = 1,      // salto para o instante, em segundos da faixa
    pitch_percent = 2,  // -50 .. +100 (a UI usa -12 .. +12)
    ganho = 3,          // 0 .. 1,5
    eq_baixo_db = 4,    // -24 .. +6
    eq_medio_db = 5,
    eq_alto_db = 6,
};

class TempoReal {
public:
    static constexpr int kDecks = 2;
    static constexpr int kBloco = 2048;

    explicit TempoReal(double taxa_saida);

    // Thread principal. Copia o áudio (vira estéreo); o anterior fica guardado até o destrutor, porque a thread de áudio pode estar lendo.
    void carregar(int deck, const Audio &audio);
    void definir(int deck, ParametroDoDeck parametro, double valor);
    void definir_mestre(double crossfader, double volume);
    double posicao_s(int deck) const;
    float nivel(int deck) const;

    // Thread de áudio.
    void renderizar(float *esquerda, float *direita, int32_t quadros) noexcept;

private:
    struct Biquads {
        std::vector<std::array<double, 5>> coef;     // b0 b1 b2 a1 a2 (já divididos por a0)
        std::vector<std::array<double, 2>> estado;   // um par por seção
        void usar(const dsp::Sos &sos);
        double passar(double x) noexcept;
    };
    struct Banda {  // um canal do deck: as cinco cascatas do crossover
        Biquads lp_baixo, ap_alto, hp_baixo, lp_alto, hp_alto;
    };
    struct Deck {
        std::atomic<const Audio *> audio{nullptr};
        std::atomic<bool> tocando{false};
        std::atomic<double> pitch_percent{0.0}, ganho{1.0};
        std::atomic<double> eq_db[3] = {0.0, 0.0, 0.0};
        std::atomic<double> salto_s{-1.0};
        std::atomic<double> posicao_amostras{0.0};
        std::atomic<float> nivel{0.0f};
        Banda banda[2];
        float ganho_atual = 0.0f;
        float eq_atual[3] = {1.0f, 1.0f, 1.0f};
        std::vector<float> bloco[2];
    };

    void processar_deck(Deck &d, int32_t quadros, float peso_alvo) noexcept;

    double taxa_;
    std::array<Deck, kDecks> decks_;
    std::atomic<double> crossfader_{0.0}, volume_{0.9};
    std::mutex guarda_;                                  // só a thread principal
    std::vector<std::unique_ptr<const Audio>> guardados_;
};

}  // namespace remix::automix
