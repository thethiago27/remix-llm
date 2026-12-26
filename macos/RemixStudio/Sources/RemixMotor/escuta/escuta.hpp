// A escuta ao vivo do editor de remix: toca uma partitura de trechos de áudio já prontos e troca de partitura sem parar.
// Uma edição (mover um loop, mudar um volume, trocar a ordem das seções) só monta outra partitura: quem toca passa para ela com uma fusão curta.
// A thread de áudio só chama `renderizar`, que não aloca nem trava; o resto vem da thread principal.
#pragma once

#include <atomic>
#include <cstdint>
#include <memory>
#include <vector>

#include "comum/audio.hpp"

namespace remix::escuta {

// Um pedaço de um áudio, posto num ponto da linha do tempo. O áudio é de quem publica e precisa viver enquanto a partitura estiver em uso.
struct Trecho {
    const Audio *audio = nullptr;
    std::int64_t inicioNaFonte = 0;
    std::int64_t posicao = 0;
    std::int64_t duracao = 0;
    float ganho = 1.0f;
    std::int32_t fadeEntrada = 0, fadeSaida = 0;  // rampas lineares, em amostras
};

struct Partitura {
    std::vector<Trecho> trechos;
    std::int64_t serie = 0;
    std::int64_t fim = 0;                       // onde a música acaba; ao chegar lá, a escuta para
    std::int64_t cicloInicio = 0, cicloFim = 0;  // o trecho que se repete; sem ciclo, os dois iguais
    // onde fica, nesta partitura, o ponto que tocava na anterior: posicao * escala + deslocamento
    double escala = 1.0;
    std::int64_t deslocamento = 0;
    std::atomic<bool> liberada{false};  // a thread de áudio não a lê mais

    std::int64_t mapear(std::int64_t posicaoAntiga) const noexcept;
};

// Soma os trechos que caem em [posicao, posicao + quadros) por cima de `esquerda` e `direita`, com o ganho em rampa de `ganho0` a `ganho1`.
void somarTrechos(const std::vector<Trecho> &trechos, std::int64_t posicao, float *esquerda, float *direita, std::int32_t quadros, float ganho0,
                  float ganho1) noexcept;

class Escuta {
public:
    static constexpr std::int32_t kFusao = 882;       // 20 ms a 44.100 Hz: a troca de partitura e o salto
    static constexpr std::int32_t kFusaoDoCiclo = 64;  // a volta do ciclo: mais longa, vazaria a batida que vem depois dele
    static constexpr std::int32_t kTransporte = 220;  // 5 ms: tocar e pausar

    ~Escuta() = default;

    // Thread principal.
    void publicar(std::unique_ptr<Partitura> nova);
    // Solta as partituras que a thread de áudio largou.
    void recolher();
    bool emUso(std::int64_t serie) const;
    void tocar(bool sim) { tocando_.store(sim); }
    void buscar(std::int64_t posicao);
    std::int64_t posicao() const;
    bool tocando() const { return tocando_.load(); }

    // Thread de áudio.
    void renderizar(float *esquerda, float *direita, std::int32_t quadros) noexcept;

private:
    void comecarFusao(std::int32_t duracao) noexcept;
    void receberOsPedidos() noexcept;
    void soltarAQueSai() noexcept;

    std::atomic<Partitura *> pendente_{nullptr};
    std::atomic<std::int64_t> salto_{-1};
    std::atomic<std::int64_t> posicaoPublicada_{0};
    std::atomic<bool> tocando_{false};
    std::vector<std::unique_ptr<Partitura>> vivas_;  // só a thread principal mexe na lista

    // só a thread de áudio
    Partitura *atual_ = nullptr;
    Partitura *saindo_ = nullptr;
    std::int64_t posicao_ = 0, posicaoQueSai_ = 0;
    std::int32_t fusao_ = 0, duracaoDaFusao_ = kFusao;  // quantas amostras faltam da fusão, e de quantas
    std::int32_t envelope_ = 0;  // 0 parado, kTransporte tocando
    bool voltaDevida_ = false;   // passou do fim do ciclo durante uma fusão
};

}  // namespace remix::escuta
