// A saturação neural da F-SAT-NEURAL (tarefa 47.9, design de 09/12/2026, Frente E3): um modelo causal compilado de um .mlmodelc pelo BNNS
// Graph do Accelerate, com a interface `audio` [1, 1, 2048] e `drive` [1, 1, 1] na entrada e `saida` [1, 1, 2048] na saída, float32, a 44.100
// Hz e com campo receptivo de até 512 amostras (o contrato dos modelos de tools/treino-bnns).
#pragma once

#include <cstdint>
#include <memory>
#include <string>

namespace remix::efeitos {

inline constexpr int BLOCO_DA_SATURACAO = 2048;     // amostras por execução do modelo
inline constexpr int HISTORICO_DA_SATURACAO = 512;  // o campo receptivo máximo do contrato
inline constexpr int AVANCO_DA_SATURACAO = BLOCO_DA_SATURACAO - HISTORICO_DA_SATURACAO;

class SaturacaoBNNS {
public:
    // Compila o .mlmodelc e prepara o contexto, o workspace e os buffers, uma vez só. Nulo, com o `erro` preenchido, quando o modelo não compila
    // ou não tem a interface do contrato.
    static std::unique_ptr<SaturacaoBNNS> abrir(const std::string &caminhoDoModelo, std::string &erro);

    ~SaturacaoBNNS();
    SaturacaoBNNS(const SaturacaoBNNS &) = delete;
    SaturacaoBNNS &operator=(const SaturacaoBNNS &) = delete;

    // Um canal, no lugar, em overlap-save: cada execução leva as 512 amostras de entrada anteriores (zeros antes do começo) e as 1536 seguintes,
    // e as 1536 últimas da saída voltam ao canal. Para um modelo causal com campo receptivo de até 512 amostras, a saída é a do modelo rodando na
    // música inteira de uma vez, sem emenda nas fronteiras dos blocos. Não aloca nada; o mesmo objeto só roda numa thread por vez. Uma
    // execução que falha é ErroDeArquivo.
    void processar(float *canal, std::int64_t n, float drive);

private:
    struct Estado;
    explicit SaturacaoBNNS(std::unique_ptr<Estado> estado);
    std::unique_ptr<Estado> estado_;
};

}  // namespace remix::efeitos
