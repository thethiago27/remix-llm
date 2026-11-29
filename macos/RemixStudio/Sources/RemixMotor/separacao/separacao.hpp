// Separação com o demucs.cpp (htdemucs de 4 stems, pesos ggml f16): carga e validação dos pesos, inferência segmentada em
// paralelo como o `cli-apps/threaded_inference.hpp` do demucs.cpp, junção sobreposta em ordem fixa, progresso e cancelamento.
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/progresso.hpp"

namespace demucscpp {
struct demucs_model;
}

namespace remix::separacao {

constexpr int TAXA = 44100;
// Ordem das fontes do htdemucs de 4 stems: a do modelo e a da ABI (`rm_separar`).
inline constexpr const char *NOMES[4] = {"drums", "bass", "other", "vocals"};

// O modelo carregado na memória (float32, cerca de 170 MB). Só é criado por `carregarPesos`.
class PesosDemucs {
public:
    PesosDemucs();
    ~PesosDemucs();
    PesosDemucs(PesosDemucs &&) noexcept;
    PesosDemucs &operator=(PesosDemucs &&) noexcept;
    const demucscpp::demucs_model &modelo() const { return *modelo_; }

private:
    friend PesosDemucs carregarPesos(const std::string &caminho);
    std::unique_ptr<demucscpp::demucs_model> modelo_;
};

// Lê o arquivo ggml. Lança ErroDeArquivo se ele não abre, se o demucs.cpp recusa o conteúdo ou se não é o modelo de 4 stems.
// O SHA-256 é conferido antes, no Swift (`GerenciadorDePesos`): o parser do demucs.cpp só vê arquivos verificados.
PesosDemucs carregarPesos(const std::string &caminho);

struct OpcoesDaSeparacao {
    // 1: `demucs_inference` na música inteira, como `cli-apps/demucs.cpp`. N > 1: N segmentos em N threads com 0,75 s de
    // sobreposição, como `cli-apps/demucs_mt.cpp` (`threaded_inference.hpp`).
    int segmentos = 1;
    // BLASSetThreading de cada thread de inferência: o Accelerate decide quantas threads usar (true) ou uma só (false).
    bool blasMultithread = true;
};

struct ContextoDaSeparacao {
    const Cancelamento *cancelamento = nullptr;
    Progresso *progresso = nullptr;
};

// Quantos segmentos cabem: cada um precisa de pelo menos 0,75 s (a sobreposição) para o recorte do threaded_inference ser
// válido. Música curta demais para os segmentos pedidos usa menos segmentos (no mínimo 1).
int segmentosEfetivos(int64_t amostras, int pedidos);

// `mix44k`: estéreo a 44.100 Hz. Devolve drums, bass, other e vocals, cada um estéreo com o tamanho e a taxa do mix.
// Determinístico: a mesma entrada e as mesmas opções geram os mesmos stems (semente fixa do deslocamento, patch 1 do VENDOR.md).
std::array<Audio, 4> separar(const PesosDemucs &pesos, const Audio &mix44k, const OpcoesDaSeparacao &opcoes,
                             const ContextoDaSeparacao &ctx);

// Por thread: o modelo de threads do BLAS/LAPACK do Accelerate (arquivo próprio, sem os cabeçalhos do Eigen).
void ajustarThreadsDoBLAS(bool multithread);

}  // namespace remix::separacao
