#include "separacao/separacao.hpp"

#include <pthread.h>
#include <pthread/qos.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <exception>
#include <functional>
#include <stdexcept>
#include <string>
#include <vector>

#include "comum/erros.hpp"

#pragma clang diagnostic ignored "-Wdeprecated-enum-enum-conversion"
#pragma clang diagnostic ignored "-Wenum-enum-conversion"
#include <Eigen/Dense>

#include "model.hpp"

namespace remix::separacao {

PesosDemucs::PesosDemucs() = default;
PesosDemucs::~PesosDemucs() = default;
PesosDemucs::PesosDemucs(PesosDemucs &&) noexcept = default;
PesosDemucs &PesosDemucs::operator=(PesosDemucs &&) noexcept = default;

PesosDemucs carregarPesos(const std::string &caminho) {
    if (std::FILE *f = std::fopen(caminho.c_str(), "rb")) {
        std::fclose(f);
    } else {
        throw ErroDeArquivo("Não foi possível abrir os pesos do htdemucs (" + caminho + ").");
    }
    auto modelo = std::make_unique<demucscpp::demucs_model>();
    if (!demucscpp::load_demucs_model(caminho, modelo.get())) throw ErroDeArquivo("Os pesos do htdemucs são inválidos (" + caminho + ").");
    if (!modelo->is_4sources) throw ErroDeArquivo("Os pesos não são do htdemucs de 4 stems (" + caminho + ").");
    PesosDemucs pesos;
    pesos.modelo_ = std::move(modelo);
    return pesos;
}

namespace {

// `threaded_inference.hpp`: 0,75 s de sobreposição entre segmentos (a do free-music-demixer).
const int SOBREPOSICAO = static_cast<int>(::floorf(TAXA * 0.75f));
constexpr int FONTES = 4;
// Cada inferência roda numa thread com pilha própria: as do GCD e do Swift Testing têm 512 KB, pouco para o Eigen.
constexpr std::size_t PILHA = 64u << 20;

struct Tarefa {
    std::function<void()> corpo;
    std::exception_ptr erro;
};

void *rodarTarefa(void *p) {
    auto *t = static_cast<Tarefa *>(p);
    try {
        t->corpo();
    } catch (...) {
        t->erro = std::current_exception();
    }
    return nullptr;
}

// Uma thread por tarefa, juntadas na ordem; relança a exceção da tarefa de menor índice (determinístico, como o PoolDeThreads).
void rodarEmThreads(std::vector<Tarefa> &tarefas, std::atomic<bool> &abortar) {
    pthread_attr_t atributos;
    pthread_attr_init(&atributos);
    pthread_attr_setstacksize(&atributos, PILHA);
    // a mesma QoS da fila do motor: sem ela, a thread nova pode ir para os núcleos de eficiência
    pthread_attr_set_qos_class_np(&atributos, QOS_CLASS_USER_INITIATED, 0);
    std::vector<pthread_t> threads(tarefas.size());
    std::vector<bool> criada(tarefas.size(), false);
    for (std::size_t i = 0; i < tarefas.size(); ++i) {
        criada[i] = pthread_create(&threads[i], &atributos, rodarTarefa, &tarefas[i]) == 0;
        if (!criada[i]) {
            tarefas[i].erro = std::make_exception_ptr(std::runtime_error("Não foi possível criar a thread da separação."));
            abortar.store(true, std::memory_order_relaxed);
        }
    }
    pthread_attr_destroy(&atributos);
    for (std::size_t i = 0; i < tarefas.size(); ++i) {
        if (criada[i]) pthread_join(threads[i], nullptr);
    }
    for (auto &t : tarefas) {
        if (t.erro) std::rethrow_exception(t.erro);
    }
}

// O desvio-padrão que o `demucs_inference` usa para normalizar. Ele divide por esse valor sem o 1e-8 do Python
// (`ref.std() + 1e-8`), então áudio silencioso (ou constante) daria NaN: nesse caso a saída é zero, o que o Python também dá.
bool temVariancia(const Eigen::MatrixXf &audio) {
    if (audio.cols() < 2) return false;
    const Eigen::VectorXf media0 = audio.colwise().mean();
    const float media = media0.mean();
    const float desvio = std::sqrt((media0.array() - media).square().sum() / static_cast<float>(media0.size() - 1));
    return desvio > 0.0f && std::isfinite(desvio);
}

Eigen::Tensor3dXf inferir(const demucscpp::demucs_model &modelo, const Eigen::MatrixXf &audio, const demucscpp::ProgressCallback &cb) {
    if (!temVariancia(audio)) {
        Eigen::Tensor3dXf zeros(FONTES, 2, static_cast<int>(audio.cols()));
        zeros.setZero();
        return zeros;
    }
    return demucscpp::demucs_inference(modelo, audio, cb);
}

Eigen::MatrixXf paraEigen(const Audio &mix) {
    Eigen::MatrixXf m(2, mix.amostras);
    const float *esquerdo = mix.canal(0), *direito = mix.canal(1);
    for (int64_t j = 0; j < mix.amostras; ++j) {
        m(0, j) = esquerdo[j];
        m(1, j) = direito[j];
    }
    return m;
}

std::array<Audio, 4> stemsVazios(int64_t amostras) {
    return {Audio(2, amostras, TAXA), Audio(2, amostras, TAXA), Audio(2, amostras, TAXA), Audio(2, amostras, TAXA)};
}

// O callback de progresso de cada segmento é o ponto de cancelamento (patch 2 do VENDOR.md): a exceção atravessa o `src/` do
// demucs.cpp, que não a captura, e volta pela thread do segmento.
demucscpp::ProgressCallback callbackDoSegmento(std::size_t i, std::vector<std::atomic<float>> &fracoes, std::atomic<bool> &abortar,
                                               const ContextoDaSeparacao &ctx) {
    return [i, &fracoes, &abortar, &ctx](float fracao, const std::string &) {
        if (abortar.load(std::memory_order_relaxed)) throw Cancelado{};
        if (ctx.cancelamento) ctx.cancelamento->verificar();
        fracoes[i].store(std::clamp(fracao, 0.0f, 1.0f), std::memory_order_relaxed);
        if (!ctx.progresso) return;
        double soma = 0;
        for (const auto &f : fracoes) soma += f.load(std::memory_order_relaxed);
        const auto n = fracoes.size();
        ctx.progresso->informar(std::min(0.999, soma / static_cast<double>(n)),
                                n == 1 ? "Separando stems com o htdemucs" : "Separando stems com o htdemucs (" + std::to_string(n) + " segmentos)");
    };
}

}  // namespace

int segmentosEfetivos(int64_t amostras, int pedidos) {
    for (int k = std::max(1, pedidos); k >= 2; --k) {
        const int64_t comprimento = (amostras + k - 1) / k;
        const int64_t ultimo = amostras - (k - 1) * comprimento;
        // a rampa da junção lê ramp(comprimento + 2*SOBREPOSICAO - j - 1): precisa de comprimento >= 2*SOBREPOSICAO;
        // o recorte do segmento vizinho precisa de pelo menos SOBREPOSICAO amostras no último segmento
        if (comprimento >= 2 * SOBREPOSICAO && ultimo >= SOBREPOSICAO) return k;
    }
    return 1;
}

std::array<Audio, 4> separar(const PesosDemucs &pesos, const Audio &mix, const OpcoesDaSeparacao &opcoes, const ContextoDaSeparacao &ctx) {
    if (mix.canais != 2 || mix.taxa != TAXA) throw ErroDeEntrada("rm_separar: o mix precisa ser estéreo a 44.100 Hz.");
    if (mix.amostras < 1) throw ErroDeEntrada("rm_separar: o mix está vazio.");
    if (ctx.cancelamento) ctx.cancelamento->verificar();
    const auto &modelo = pesos.modelo();
    const int64_t total = mix.amostras;
    const int n = segmentosEfetivos(total, opcoes.segmentos);
    std::atomic<bool> abortar{false};
    std::vector<std::atomic<float>> fracoes(static_cast<std::size_t>(n));
    for (auto &f : fracoes) f.store(0.0f);

    auto saida = stemsVazios(total);
    if (n == 1) {
        // cli-apps/demucs.cpp: a música inteira numa inferência só
        const Eigen::MatrixXf audio = paraEigen(mix);
        Eigen::Tensor3dXf resultado;
        std::vector<Tarefa> tarefas(1);
        tarefas[0].corpo = [&] {
            ajustarThreadsDoBLAS(opcoes.blasMultithread);
            resultado = inferir(modelo, audio, callbackDoSegmento(0, fracoes, abortar, ctx));
        };
        rodarEmThreads(tarefas, abortar);
        for (int t = 0; t < FONTES; ++t) {
            for (int c = 0; c < 2; ++c) {
                float *destino = saida[static_cast<std::size_t>(t)].canal(c);
                for (int64_t j = 0; j < total; ++j) destino[j] = resultado(t, c, static_cast<int>(j));
            }
        }
    } else {
        // cli-apps/threaded_inference.hpp. O original calcula o comprimento com ceilf em float, que perde precisão acima de 2^24
        // amostras (6 min 20 s); aqui é a divisão inteira, que dá o mesmo valor abaixo disso.
        const int64_t comprimento = (total + n - 1) / n;
        const int sobre = SOBREPOSICAO;
        std::vector<Eigen::Tensor3dXf> saidas(static_cast<std::size_t>(n));
        {
            const Eigen::MatrixXf audio = paraEigen(mix);
            std::vector<Eigen::MatrixXf> segmentos;
            segmentos.reserve(static_cast<std::size_t>(n));
            for (int i = 0; i < n; ++i) {
                const int64_t inicio = i * comprimento, fim = std::min(total, inicio + comprimento);
                const int64_t tamanho = fim - inicio;
                Eigen::MatrixXf seg = Eigen::MatrixXf::Zero(2, tamanho + 2 * sobre);
                // a primeira começa com a primeira amostra repetida; as outras, com o fim do segmento anterior
                if (i == 0) seg.block(0, 0, 2, sobre).colwise() = audio.col(0);
                else seg.block(0, 0, 2, sobre) = audio.block(0, inicio - sobre, 2, sobre);
                // a última termina em zeros (o original copia total - fim = 0 amostras); as outras, com o começo da seguinte
                if (i == n - 1) {
                    const int64_t resto = total - fim;
                    if (resto > 0) seg.block(0, tamanho + sobre, 2, resto) = audio.block(0, fim, 2, resto);
                } else {
                    seg.block(0, tamanho + sobre, 2, sobre) = audio.block(0, fim, 2, sobre);
                }
                seg.block(0, sobre, 2, tamanho) = audio.block(0, inicio, 2, tamanho);
                segmentos.push_back(std::move(seg));
            }
            std::vector<Tarefa> tarefas(static_cast<std::size_t>(n));
            for (int i = 0; i < n; ++i) {
                tarefas[static_cast<std::size_t>(i)].corpo = [&, i] {
                    ajustarThreadsDoBLAS(opcoes.blasMultithread);
                    saidas[static_cast<std::size_t>(i)] = inferir(modelo, segmentos[static_cast<std::size_t>(i)],
                                                                  callbackDoSegmento(static_cast<std::size_t>(i), fracoes, abortar, ctx));
                };
            }
            rodarEmThreads(tarefas, abortar);
        }
        if (ctx.cancelamento) ctx.cancelamento->verificar();

        // junção com as rampas e os pesos do original, segmento por segmento, na ordem
        Eigen::VectorXf rampa(comprimento);
        for (int64_t i = 0; i < comprimento; ++i) rampa(i) = static_cast<float>(std::min(i + 1, comprimento - i));
        rampa /= rampa.maxCoeff();
        std::vector<float> somaDosPesos(static_cast<std::size_t>(total), 0.0f);
        for (int i = 0; i < n; ++i) {
            const int64_t inicioDoSegmento = i * comprimento;
            const Eigen::Tensor3dXf &seg = saidas[static_cast<std::size_t>(i)];
            for (int t = 0; t < FONTES; ++t) {
                for (int c = 0; c < 2; ++c) {
                    float *destino = saida[static_cast<std::size_t>(t)].canal(c);
                    for (int64_t j = 0; j < comprimento + 2 * sobre; ++j) {
                        const int64_t global = inicioDoSegmento + j - sobre;
                        if (global < 0 || global >= total) continue;
                        float peso = 1.0f;
                        if (j < sobre) peso = rampa(j);
                        else if (j >= comprimento) peso = rampa(comprimento + 2 * sobre - j - 1);
                        destino[global] += seg(t, c, static_cast<int>(j)) * peso;
                        somaDosPesos[static_cast<std::size_t>(global)] += peso;
                    }
                }
            }
            saidas[static_cast<std::size_t>(i)] = Eigen::Tensor3dXf();  // libera o segmento já somado
        }
        // a soma dos pesos contou cada fonte e cada canal: divide pela média, como o original
        for (int t = 0; t < FONTES; ++t) {
            for (int c = 0; c < 2; ++c) {
                float *destino = saida[static_cast<std::size_t>(t)].canal(c);
                for (int64_t j = 0; j < total; ++j) {
                    const float soma = somaDosPesos[static_cast<std::size_t>(j)];
                    if (soma > 0) destino[j] /= (soma / (2.0f * static_cast<float>(FONTES)));
                }
            }
        }
    }
    if (ctx.cancelamento) ctx.cancelamento->verificar();
    if (ctx.progresso) ctx.progresso->informar(1.0, "Stems separados");
    return saida;
}

}  // namespace remix::separacao
