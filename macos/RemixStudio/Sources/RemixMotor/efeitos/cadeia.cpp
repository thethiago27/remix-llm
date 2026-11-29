// Processamento em blocos do pedalboard 0.9.26 (process.h) e o Chain, com reset a cada chamada e compensação de latência.
// Conferido contra o pedalboard com o AddLatency interno dele: cadeias aninhadas, latência maior que o bloco, blocos de 1.000 e
// reset=False (tarefa 13.6).
#include "efeitos/cadeia.hpp"

#include <algorithm>
#include <cstring>
#include <functional>
#include <stdexcept>

#include "comum/erros.hpp"

namespace remix::efeitos {
namespace {

// O ioBuffer do process.h. Ou é uma cópia da entrada (processFloat32), que pode crescer com zeros no fim, ou são os canais
// emprestados de um bloco (Chain::process), que nunca crescem porque ali a chamada não é a última.
class BufferDeProcesso {
public:
    explicit BufferDeProcesso(const Audio &entrada) : amostras_(entrada.amostras) {
        proprios_.resize(static_cast<std::size_t>(entrada.canais));
        for (std::size_t c = 0; c < proprios_.size(); ++c) {
            const float *origem = entrada.canal(static_cast<std::int32_t>(c));
            proprios_[c].assign(origem, origem + amostras_);
        }
        apontar();
    }

    BufferDeProcesso(float *const *canais, std::size_t n_canais, std::int64_t amostras)
        : ponteiros_(canais, canais + n_canais), amostras_(amostras), emprestado_(true) {}

    std::size_t canais() const noexcept { return ponteiros_.size(); }
    std::int64_t amostras() const noexcept { return amostras_; }
    float *canal(std::size_t c) const noexcept { return ponteiros_[c]; }
    float *const *ponteiros() const noexcept { return ponteiros_.data(); }

    // AudioBuffer::setSize(canais, n, keepExistingContent = true, clearExtraSpace = true): o trecho novo vem zerado.
    void crescer(std::int64_t n) {
        if (n <= amostras_) return;
        if (emprestado_) throw std::logic_error("efeitos: o buffer de um bloco emprestado não pode crescer.");
        for (auto &canal : proprios_) {
            canal.resize(static_cast<std::size_t>(amostras_));  // o que ficou além do tamanho lógico não volta
            canal.resize(static_cast<std::size_t>(n), 0.0f);
        }
        amostras_ = n;
        apontar();
    }

    // O setSize final do process.h, com avoidReallocating: só o tamanho lógico muda.
    void aparar(std::int64_t n) noexcept { amostras_ = std::min(amostras_, n); }

private:
    void apontar() {
        ponteiros_.resize(proprios_.size());
        for (std::size_t c = 0; c < proprios_.size(); ++c) ponteiros_[c] = proprios_[c].data();
    }

    std::vector<VetorAlinhado<float>> proprios_;
    std::vector<float *> ponteiros_;
    std::int64_t amostras_ = 0;
    bool emprestado_ = false;
};

// Pedalboard::process (process.h). Cada efeito roda sobre o buffer inteiro, em blocos de spec.bloco_maximo, a partir do início da
// saída válida do efeito anterior. As amostras que faltam num bloco viram latência; se `ultima_chamada`, o buffer cresce com zeros
// para o efeito entregar a cauda. Devolve quantas amostras válidas o buffer tem no fim (as primeiras `latência` são descartadas).
std::int64_t processar_no_buffer(BufferDeProcesso &io, const Especificacao &spec, const std::vector<Efeito *> &efeitos,
                                 bool ultima_chamada) {
    std::int64_t latencia_esperada = 0;
    for (const Efeito *efeito : efeitos) {
        if (efeito) latencia_esperada += efeito->latencia_estimada();
    }

    std::int64_t tamanho_pretendido = io.amostras();
    if (latencia_esperada > 0 && ultima_chamada) io.crescer(io.amostras() + latencia_esperada);  // só uma dica de tamanho

    const auto bloco_maximo = static_cast<std::int64_t>(spec.bloco_maximo);
    if (bloco_maximo == 0 && tamanho_pretendido > 0) {
        throw std::logic_error("efeitos: processamento com bloco máximo zero (o efeito não foi preparado).");
    }

    std::int64_t latencia_total = 0;
    std::int64_t inicio_da_saida = 0;
    for (Efeito *efeito : efeitos) {
        if (!efeito) continue;
        std::int64_t recebidas = 0;
        std::int64_t tamanho_do_bloco = bloco_maximo;
        for (std::int64_t inicio = inicio_da_saida; inicio < tamanho_pretendido; inicio += tamanho_do_bloco) {
            const std::int64_t fim = std::min(inicio + bloco_maximo, tamanho_pretendido);
            tamanho_do_bloco = fim - inicio;

            const int produzidas = efeito->processar(BlocoDeAudio{io.ponteiros(), io.canais(), static_cast<std::size_t>(inicio),
                                                                  static_cast<std::size_t>(tamanho_do_bloco)});
            if (produzidas < 0) throw std::logic_error("efeitos: um efeito devolveu um número negativo de amostras.");
            recebidas += produzidas;
            const std::int64_t faltantes = tamanho_do_bloco - produzidas;
            if (faltantes < 0) throw std::logic_error("efeitos: um efeito devolveu mais amostras do que recebeu.");

            if (faltantes > 0 && recebidas > 0) {
                // Um efeito que devolve mais de um bloco incompleto deixaria buracos na saída. O que ele entregou antes deste bloco é
                // encostado à esquerda do que acabou de entregar (o áudio válido fica alinhado à direita dentro de cada bloco).
                const std::int64_t mover = recebidas - produzidas;
                for (std::size_t c = 0; c < io.canais(); ++c) {
                    float *base = io.canal(c);
                    float *fim_esperado = base + fim - produzidas;
                    std::memmove(fim_esperado - mover, base + latencia_total, sizeof(float) * static_cast<std::size_t>(mover));
                }
            }

            inicio_da_saida += faltantes;
            latencia_total += faltantes;

            if (faltantes > 0 && ultima_chamada) {  // mais espaço no fim para a saída atrasada
                tamanho_pretendido += faltantes;
                if (tamanho_pretendido > io.amostras()) io.crescer(tamanho_pretendido);
            }
        }
    }

    io.aparar(tamanho_pretendido);
    return tamanho_pretendido - latencia_total;
}

std::vector<Efeito *> filhos_de(const CadeiaOffline &cadeia) {
    std::vector<Efeito *> filhos;
    filhos.reserve(cadeia.tamanho());
    for (std::size_t i = 0; i < cadeia.tamanho(); ++i) filhos.push_back(&cadeia.efeito(i));
    return filhos;
}

// Todos os efeitos da lista, com os filhos das cadeias, para a checagem de duplicatas do processFloat32.
void coletar(const std::vector<Efeito *> &efeitos, std::vector<const Efeito *> &todos) {
    for (Efeito *efeito : efeitos) {
        if (!efeito) continue;
        todos.push_back(efeito);
        if (const auto *cadeia = dynamic_cast<const CadeiaOffline *>(efeito)) coletar(filhos_de(*cadeia), todos);
    }
}

}  // namespace

Audio processar_efeitos(const Audio &entrada, const std::vector<Efeito *> &efeitos, std::uint32_t tamanho_bloco, bool resetar) {
    if (tamanho_bloco == 0) throw ErroDeEntrada("efeitos: o tamanho do bloco precisa ser positivo.");
    if (!(entrada.taxa > 0.0)) throw ErroDeEntrada("efeitos: a taxa de amostragem precisa ser positiva.");
    if (entrada.canais <= 0) return Audio(0, entrada.amostras, entrada.taxa);  // sem canais, o pedalboard devolve a forma sem processar

    std::vector<const Efeito *> todos;
    coletar(efeitos, todos);
    std::sort(todos.begin(), todos.end(), std::less<const Efeito *>());
    if (std::adjacent_find(todos.begin(), todos.end()) != todos.end()) {
        throw ErroDeEntrada("efeitos: o mesmo efeito aparece mais de uma vez na cadeia, o que daria um resultado indefinido.");
    }

    BufferDeProcesso io(entrada);
    if (resetar) {
        for (Efeito *efeito : efeitos) {
            if (efeito) efeito->resetar();
        }
    }
    const Especificacao spec{entrada.taxa, static_cast<std::uint32_t>(std::min<std::int64_t>(tamanho_bloco, entrada.amostras)),
                             static_cast<std::uint32_t>(entrada.canais)};
    for (Efeito *efeito : efeitos) {
        if (efeito) efeito->preparar(spec);
    }

    const std::int64_t devolvidas = std::max<std::int64_t>(processar_no_buffer(io, spec, efeitos, resetar), 0);
    const std::int64_t latencia = io.amostras() - devolvidas;
    Audio saida(entrada.canais, devolvidas, entrada.taxa);
    for (std::int32_t c = 0; c < entrada.canais; ++c) {
        std::memcpy(saida.canal(c), io.canal(static_cast<std::size_t>(c)) + latencia,
                    sizeof(float) * static_cast<std::size_t>(devolvidas));
    }
    return saida;
}

Audio processar_efeito(const Audio &entrada, Efeito &efeito, std::uint32_t tamanho_bloco, bool resetar) {
    return processar_efeitos(entrada, {&efeito}, tamanho_bloco, resetar);
}

// ---------- CadeiaOffline ----------

void CadeiaOffline::adicionar(std::unique_ptr<Efeito> efeito) {
    if (efeito) efeitos_.push_back(std::move(efeito));
}

Audio CadeiaOffline::processar(const Audio &entrada, std::uint32_t tamanho_bloco, bool resetar) {
    return processar_efeitos(entrada, {this}, tamanho_bloco, resetar);
}

void CadeiaOffline::preparar(const Especificacao &spec) {
    for (auto &efeito : efeitos_) efeito->preparar(spec);
    ultima_spec_ = spec;
}

int CadeiaOffline::processar(BlocoDeAudio bloco) {
    // Chain::process: o process.h sobre os canais do bloco, com a spec do último prepare e sem ser a última chamada
    std::vector<float *> canais(bloco.n_canais);
    for (std::size_t c = 0; c < bloco.n_canais; ++c) canais[c] = bloco.canal(c);
    BufferDeProcesso io(canais.data(), canais.size(), static_cast<std::int64_t>(bloco.n_amostras));
    return static_cast<int>(processar_no_buffer(io, ultima_spec_, filhos_de(*this), false));
}

void CadeiaOffline::resetar() {
    for (auto &efeito : efeitos_) efeito->resetar();
}

int CadeiaOffline::latencia_estimada() const noexcept {
    int soma = 0;
    for (const auto &efeito : efeitos_) soma += efeito->latencia_estimada();
    return soma;
}

}  // namespace remix::efeitos
