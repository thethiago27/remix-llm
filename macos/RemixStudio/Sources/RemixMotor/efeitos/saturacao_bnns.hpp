// A saturação neural da F-SAT-NEURAL: compila um `.mlmodelc` pelo BNNS Graph do Accelerate com suporte dual-mode:
// - Contrato v1 (overlap-save): 3 argumentos (`audio` [1,1,2048], `drive` [1,1,1] -> `saida` [1,1,2048]), histórico de 512 amostras.
// - Contrato v2 (stateful streaming, padrão ChromaGlow): `3 + 2*B` argumentos (`audio` [1,1,L], `drive` [1,1,1], `estado_in_0..B-1` ->
//   `saida` [1,1,L], `estado_out_0..B-1`), com troca de ponteiros ping-pong sem cópia de estado e campo receptivo arbitrário.
#pragma once

#include <cstdint>
#include <memory>
#include <string>

namespace remix::efeitos {

inline constexpr int BLOCO_DA_SATURACAO = 2048;     // amostras por execução no contrato v1 (e padrão no v2)
inline constexpr int HISTORICO_DA_SATURACAO = 512;  // campo receptivo máximo do contrato v1 (overlap-save)
inline constexpr int AVANCO_DA_SATURACAO = BLOCO_DA_SATURACAO - HISTORICO_DA_SATURACAO;

class SaturacaoBNNS {
public:
    // Compila o .mlmodelc, autodetecta contrato v1 ou v2 e prepara o contexto, workspace e buffers uma única vez.
    // Nulo, com `erro` preenchido, quando o modelo não compila ou não segue o contrato v1 nem o v2.
    static std::unique_ptr<SaturacaoBNNS> abrir(const std::string &caminhoDoModelo, std::string &erro);

    ~SaturacaoBNNS();
    SaturacaoBNNS(const SaturacaoBNNS &) = delete;
    SaturacaoBNNS &operator=(const SaturacaoBNNS &) = delete;

    // 1 para overlap-save v1; 2 para stateful streaming v2.
    int versao() const noexcept;
    // Tamanho do bloco de áudio por execução (2048 no v1; lido do tensor `audio` no v2).
    int tamanhoDoBloco() const noexcept;

    // Processa um canal no lugar. No v1 usa overlap-save (512 de histórico); no v2 zera os estados no início do canal e propaga
    // `estado_in_k -> estado_out_k` em blocos sem sobreposição. Não aloca nada; o mesmo objeto só roda numa thread por vez.
    // Falha de execução lança ErroDeArquivo.
    void processar(float *canal, std::int64_t n, float drive);

private:
    struct Estado;
    explicit SaturacaoBNNS(std::unique_ptr<Estado> estado);
    std::unique_ptr<Estado> estado_;
};

}  // namespace remix::efeitos
