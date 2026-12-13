// Saturação neural da F-SAT-NEURAL (dual-mode v1 overlap-save e v2 stateful streaming via BNNSGraphCompileFromFile).
#include "efeitos/saturacao_bnns.hpp"

#include <Accelerate/Accelerate.h>
#include <unistd.h>

#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "comum/erros.hpp"

namespace remix::efeitos {

struct SaturacaoBNNS::Estado {
    bnns_graph_t grafo{};
    bnns_graph_context_t contexto{};
    void *workspace = nullptr;
    std::size_t tamanhoDoWorkspace = 0;

    int versao = 1;
    int bloco = BLOCO_DA_SATURACAO;
    std::vector<float> entrada;
    std::vector<float> saida;
    float drive = 0.0f;
    std::vector<bnns_graph_argument_t> argumentos;

    // Exclusivo do contrato v2 (stateful streaming com ping-pong de ponteiros sem cópia)
    std::vector<std::size_t> posEstadoIn;
    std::vector<std::size_t> posEstadoOut;
    std::vector<std::vector<float>> estadosA;
    std::vector<std::vector<float>> estadosB;

    ~Estado() {
        if (contexto.data) BNNSGraphContextDestroy(contexto);
        std::free(grafo.data);
        std::free(workspace);
    }
};

namespace {

bool obterTensor3DFloat32(bnns_graph_context_t contexto, const char *nome, std::size_t &d0, std::size_t &d1, std::size_t &d2) {
    BNNSTensor tensor{};
    if (BNNSGraphContextGetTensor(contexto, nullptr, nome, true, &tensor) != 0) return false;
    if (tensor.data_type != BNNSDataTypeFloat32 || tensor.rank != 3) return false;
    d0 = tensor.shape[0];
    d1 = tensor.shape[1];
    d2 = tensor.shape[2];
    return true;
}

bool temAForma(bnns_graph_context_t contexto, const char *nome, std::size_t amostras) {
    std::size_t d0 = 0, d1 = 0, d2 = 0;
    return obterTensor3DFloat32(contexto, nome, d0, d1, d2) && d0 == 1 && d1 == 1 && d2 == amostras;
}

}  // namespace

SaturacaoBNNS::SaturacaoBNNS(std::unique_ptr<Estado> estado) : estado_(std::move(estado)) {}
SaturacaoBNNS::~SaturacaoBNNS() = default;

int SaturacaoBNNS::versao() const noexcept { return estado_->versao; }
int SaturacaoBNNS::tamanhoDoBloco() const noexcept { return estado_->bloco; }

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

    if (audio >= n || drive >= n || saida >= n || !temAForma(estado->contexto, "drive", 1)) {
        erro = "o modelo não tem a interface audio [1, 1, 2048] e drive [1, 1, 1] -> saida [1, 1, 2048], em float32";
        return nullptr;
    }

    if (n == 3) {
        // Contrato v1 (overlap-save)
        if (!temAForma(estado->contexto, "audio", BLOCO_DA_SATURACAO) ||
            !temAForma(estado->contexto, "saida", BLOCO_DA_SATURACAO)) {
            erro = "o modelo não tem a interface audio [1, 1, 2048] e drive [1, 1, 1] -> saida [1, 1, 2048], em float32";
            return nullptr;
        }
        estado->versao = 1;
        estado->bloco = BLOCO_DA_SATURACAO;
    } else if (n > 3 && ((n - 3) % 2 == 0)) {
        // Contrato v2 (stateful streaming): audio [1,1,L], drive [1,1,1], estado_in_0..B-1 -> saida [1,1,L], estado_out_0..B-1
        std::size_t a0 = 0, a1 = 0, a2 = 0;
        std::size_t s0 = 0, s1 = 0, s2 = 0;
        if (!obterTensor3DFloat32(estado->contexto, "audio", a0, a1, a2) ||
            !obterTensor3DFloat32(estado->contexto, "saida", s0, s1, s2) ||
            a0 != 1 || a1 != 1 || s0 != 1 || s1 != 1 || a2 != s2 || a2 < 64) {
            erro = "o modelo stateful v2 precisa de audio e saida float32 [1, 1, L] com L >= 64";
            return nullptr;
        }
        const std::size_t numBlocos = (n - 3) / 2;
        estado->posEstadoIn.reserve(numBlocos);
        estado->posEstadoOut.reserve(numBlocos);
        estado->estadosA.reserve(numBlocos);
        estado->estadosB.reserve(numBlocos);

        for (std::size_t k = 0; k < numBlocos; ++k) {
            const std::string nomeIn = "estado_in_" + std::to_string(k);
            const std::string nomeOut = "estado_out_" + std::to_string(k);
            const std::size_t pIn = BNNSGraphGetArgumentPosition(estado->grafo, nullptr, nomeIn.c_str());
            const std::size_t pOut = BNNSGraphGetArgumentPosition(estado->grafo, nullptr, nomeOut.c_str());
            if (pIn >= n || pOut >= n) {
                erro = "o modelo stateful v2 não tem o par de estados " + nomeIn + " / " + nomeOut;
                return nullptr;
            }
            std::size_t i0 = 0, i1 = 0, i2 = 0;
            std::size_t o0 = 0, o1 = 0, o2 = 0;
            if (!obterTensor3DFloat32(estado->contexto, nomeIn.c_str(), i0, i1, i2) ||
                !obterTensor3DFloat32(estado->contexto, nomeOut.c_str(), o0, o1, o2) ||
                i0 != 1 || o0 != 1 || i1 != o1 || i2 != o2 || i1 == 0 || i2 == 0) {
                erro = "o par de estados " + nomeIn + " / " + nomeOut + " tem forma incompatível";
                return nullptr;
            }
            const std::size_t elementos = i1 * i2;
            estado->posEstadoIn.push_back(pIn);
            estado->posEstadoOut.push_back(pOut);
            estado->estadosA.emplace_back(elementos, 0.0f);
            estado->estadosB.emplace_back(elementos, 0.0f);
        }
        estado->versao = 2;
        estado->bloco = static_cast<int>(a2);
    } else {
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

    estado->entrada.assign(static_cast<std::size_t>(estado->bloco), 0.0f);
    estado->saida.assign(static_cast<std::size_t>(estado->bloco), 0.0f);
    estado->argumentos.assign(n, bnns_graph_argument_t{});
    estado->argumentos[audio].data_ptr = estado->entrada.data();
    estado->argumentos[audio].data_ptr_size = estado->entrada.size() * sizeof(float);
    estado->argumentos[drive].data_ptr = &estado->drive;
    estado->argumentos[drive].data_ptr_size = sizeof(float);
    estado->argumentos[saida].data_ptr = estado->saida.data();
    estado->argumentos[saida].data_ptr_size = estado->saida.size() * sizeof(float);

    if (estado->versao == 2) {
        for (std::size_t k = 0; k < estado->posEstadoIn.size(); ++k) {
            const std::size_t bytes = estado->estadosA[k].size() * sizeof(float);
            estado->argumentos[estado->posEstadoIn[k]].data_ptr = estado->estadosA[k].data();
            estado->argumentos[estado->posEstadoIn[k]].data_ptr_size = bytes;
            estado->argumentos[estado->posEstadoOut[k]].data_ptr = estado->estadosB[k].data();
            estado->argumentos[estado->posEstadoOut[k]].data_ptr_size = bytes;
        }
    }

    return std::unique_ptr<SaturacaoBNNS>(new SaturacaoBNNS(std::move(estado)));
}

void SaturacaoBNNS::processar(float *canal, std::int64_t n, float drive) {
    Estado &e = *estado_;
    e.drive = drive;

    if (e.versao == 1) {
        std::fill(e.entrada.begin(), e.entrada.begin() + HISTORICO_DA_SATURACAO, 0.0f);
        for (std::int64_t inicio = 0; inicio < n; inicio += AVANCO_DA_SATURACAO) {
            const auto m = static_cast<std::size_t>(std::min<std::int64_t>(AVANCO_DA_SATURACAO, n - inicio));
            std::memcpy(e.entrada.data() + HISTORICO_DA_SATURACAO, canal + inicio, m * sizeof(float));
            std::fill(e.entrada.begin() + HISTORICO_DA_SATURACAO + static_cast<std::ptrdiff_t>(m), e.entrada.end(), 0.0f);
            if (BNNSGraphContextExecute(e.contexto, nullptr, e.argumentos.size(), e.argumentos.data(), e.tamanhoDoWorkspace,
                                        static_cast<char *>(e.workspace)) != 0) {
                throw ErroDeArquivo("F-SAT-NEURAL: o BNNS Graph falhou ao executar o modelo de saturação.");
            }
            std::memmove(e.entrada.data(), e.entrada.data() + AVANCO_DA_SATURACAO, HISTORICO_DA_SATURACAO * sizeof(float));
            std::memcpy(canal + inicio, e.saida.data() + HISTORICO_DA_SATURACAO, m * sizeof(float));
        }
        return;
    }

    // Contrato v2: stateful streaming com troca de ponteiros ping-pong (zero memcpy de estado, zero overlap)
    for (auto &buf : e.estadosA) std::fill(buf.begin(), buf.end(), 0.0f);
    bool ping = true;
    const std::size_t numEstados = e.posEstadoIn.size();
    const auto passo = static_cast<std::int64_t>(e.bloco);

    for (std::int64_t inicio = 0; inicio < n; inicio += passo) {
        const auto m = static_cast<std::size_t>(std::min<std::int64_t>(passo, n - inicio));
        std::memcpy(e.entrada.data(), canal + inicio, m * sizeof(float));
        if (m < e.entrada.size()) {
            std::fill(e.entrada.begin() + static_cast<std::ptrdiff_t>(m), e.entrada.end(), 0.0f);
        }
        for (std::size_t k = 0; k < numEstados; ++k) {
            e.argumentos[e.posEstadoIn[k]].data_ptr = ping ? e.estadosA[k].data() : e.estadosB[k].data();
            e.argumentos[e.posEstadoOut[k]].data_ptr = ping ? e.estadosB[k].data() : e.estadosA[k].data();
        }
        if (BNNSGraphContextExecute(e.contexto, nullptr, e.argumentos.size(), e.argumentos.data(), e.tamanhoDoWorkspace,
                                    static_cast<char *>(e.workspace)) != 0) {
            throw ErroDeArquivo("F-SAT-NEURAL: o BNNS Graph falhou ao executar o modelo stateful de saturação.");
        }
        std::memcpy(canal + inicio, e.saida.data(), m * sizeof(float));
        ping = !ping;
    }
}

}  // namespace remix::efeitos
