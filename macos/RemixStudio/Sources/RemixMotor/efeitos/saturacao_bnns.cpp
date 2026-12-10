// A saturação neural da F-SAT-NEURAL (tarefa 47.9): BNNSGraphCompileFromFile, um contexto e um workspace por modelo, e o overlap-save.
#include "efeitos/saturacao_bnns.hpp"

#include <Accelerate/Accelerate.h>
#include <unistd.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "comum/erros.hpp"

namespace remix::efeitos {

struct SaturacaoBNNS::Estado {
    bnns_graph_t grafo{};
    bnns_graph_context_t contexto{};
    void *workspace = nullptr;
    std::size_t tamanhoDoWorkspace = 0;
    std::vector<float> entrada = std::vector<float>(BLOCO_DA_SATURACAO, 0.0f);
    std::vector<float> saida = std::vector<float>(BLOCO_DA_SATURACAO, 0.0f);
    float drive = 0.0f;
    std::vector<bnns_graph_argument_t> argumentos;

    ~Estado() {
        if (contexto.data) BNNSGraphContextDestroy(contexto);
        std::free(grafo.data);
        std::free(workspace);
    }
};

namespace {

// O argumento `nome` é um tensor float32 [1, 1, amostras], na posição que o grafo dá.
bool temAForma(bnns_graph_context_t contexto, const char *nome, ssize_t amostras) {
    BNNSTensor tensor{};
    if (BNNSGraphContextGetTensor(contexto, nullptr, nome, true, &tensor) != 0) return false;
    return tensor.data_type == BNNSDataTypeFloat32 && tensor.rank == 3 && tensor.shape[0] == 1 && tensor.shape[1] == 1 &&
           tensor.shape[2] == amostras;
}

}  // namespace

SaturacaoBNNS::SaturacaoBNNS(std::unique_ptr<Estado> estado) : estado_(std::move(estado)) {}
SaturacaoBNNS::~SaturacaoBNNS() = default;

std::unique_ptr<SaturacaoBNNS> SaturacaoBNNS::abrir(const std::string &caminhoDoModelo, std::string &erro) {
    auto estado = std::make_unique<Estado>();
    // uma thread só: o render já divide o trabalho, e a saída não pode depender de como o BNNS reparte as contas
    bnns_graph_compile_options_t opcoes = BNNSGraphCompileOptionsMakeDefault();
    BNNSGraphCompileOptionsSetTargetSingleThread(opcoes, true);
    estado->grafo = BNNSGraphCompileFromFile(caminhoDoModelo.c_str(), nullptr, opcoes);
    BNNSGraphCompileOptionsDestroy(opcoes);
    if (!estado->grafo.data) {
        erro = "o BNNS Graph não compilou o modelo";
        return nullptr;
    }
    estado->contexto = BNNSGraphContextMake(estado->grafo);
    if (!estado->contexto.data) {
        erro = "o BNNS Graph não criou o contexto do modelo";
        return nullptr;
    }
    const std::size_t n = BNNSGraphGetArgumentCount(estado->grafo, nullptr);
    const std::size_t audio = BNNSGraphGetArgumentPosition(estado->grafo, nullptr, "audio");
    const std::size_t drive = BNNSGraphGetArgumentPosition(estado->grafo, nullptr, "drive");
    const std::size_t saida = BNNSGraphGetArgumentPosition(estado->grafo, nullptr, "saida");
    if (n != 3 || audio >= n || drive >= n || saida >= n || !temAForma(estado->contexto, "audio", BLOCO_DA_SATURACAO) ||
        !temAForma(estado->contexto, "drive", 1) || !temAForma(estado->contexto, "saida", BLOCO_DA_SATURACAO)) {
        erro = "o modelo não tem a interface audio [1, 1, 2048] e drive [1, 1, 1] -> saida [1, 1, 2048], em float32";
        return nullptr;
    }
    if (BNNSGraphContextSetArgumentType(estado->contexto, BNNSGraphArgumentTypePointer) != 0) {
        erro = "o BNNS Graph recusou os argumentos por ponteiro";
        return nullptr;
    }
    const std::size_t tamanho = BNNSGraphContextGetWorkspaceSize(estado->contexto, nullptr);
    if (tamanho == SIZE_MAX) {
        erro = "o BNNS Graph não deu o tamanho do workspace do modelo";
        return nullptr;
    }
    if (tamanho > 0) {
        const auto pagina = static_cast<std::size_t>(getpagesize());
        estado->tamanhoDoWorkspace = (tamanho + pagina - 1) / pagina * pagina;
        if (posix_memalign(&estado->workspace, pagina, estado->tamanhoDoWorkspace) != 0) {
            erro = "sem memória para o workspace do modelo";
            return nullptr;
        }
    }
    estado->argumentos.assign(n, bnns_graph_argument_t{});
    estado->argumentos[audio].data_ptr = estado->entrada.data();
    estado->argumentos[audio].data_ptr_size = estado->entrada.size() * sizeof(float);
    estado->argumentos[drive].data_ptr = &estado->drive;
    estado->argumentos[drive].data_ptr_size = sizeof(float);
    estado->argumentos[saida].data_ptr = estado->saida.data();
    estado->argumentos[saida].data_ptr_size = estado->saida.size() * sizeof(float);
    return std::unique_ptr<SaturacaoBNNS>(new SaturacaoBNNS(std::move(estado)));
}

void SaturacaoBNNS::processar(float *canal, std::int64_t n, float drive) {
    Estado &e = *estado_;
    e.drive = drive;
    std::fill(e.entrada.begin(), e.entrada.begin() + HISTORICO_DA_SATURACAO, 0.0f);
    for (std::int64_t inicio = 0; inicio < n; inicio += AVANCO_DA_SATURACAO) {
        const auto m = static_cast<std::size_t>(std::min<std::int64_t>(AVANCO_DA_SATURACAO, n - inicio));
        std::memcpy(e.entrada.data() + HISTORICO_DA_SATURACAO, canal + inicio, m * sizeof(float));
        std::fill(e.entrada.begin() + HISTORICO_DA_SATURACAO + static_cast<std::ptrdiff_t>(m), e.entrada.end(), 0.0f);
        if (BNNSGraphContextExecute(e.contexto, nullptr, e.argumentos.size(), e.argumentos.data(), e.tamanhoDoWorkspace,
                                    static_cast<char *>(e.workspace)) != 0) {
            // não acontece com um modelo que abriu; se acontecer, o render para, em vez de sair com parte do bus sem saturar
            throw ErroDeArquivo("F-SAT-NEURAL: o BNNS Graph falhou ao executar o modelo de saturação.");
        }
        // o histórico do próximo bloco: as 512 últimas amostras de entrada deste, antes de o canal receber a saída
        std::memmove(e.entrada.data(), e.entrada.data() + AVANCO_DA_SATURACAO, HISTORICO_DA_SATURACAO * sizeof(float));
        std::memcpy(canal + inicio, e.saida.data() + HISTORICO_DA_SATURACAO, m * sizeof(float));
    }
}

}  // namespace remix::efeitos
