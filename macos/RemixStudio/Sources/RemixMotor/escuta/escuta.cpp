#include "escuta/escuta.hpp"

#include <algorithm>
#include <cmath>

namespace remix::escuta {

std::int64_t Partitura::mapear(std::int64_t p) const noexcept {
    const std::int64_t base = escala == 1.0 ? p : std::llround(static_cast<double>(p) * escala);
    return std::max<std::int64_t>(0, base + deslocamento);
}

void somarTrechos(const std::vector<Trecho> &trechos, std::int64_t posicao, float *esquerda, float *direita, std::int32_t quadros, float ganho0,
                  float ganho1) noexcept {
    const float passo = (ganho1 - ganho0) / static_cast<float>(std::max(1, quadros));
    for (const auto &t : trechos) {
        const std::int64_t a = std::max(posicao, t.posicao);
        const std::int64_t b = std::min(posicao + quadros, t.posicao + t.duracao);
        if (a >= b) continue;
        const std::int64_t naFonte = t.inicioNaFonte - t.posicao;
        const float *x0 = t.audio->canal(0) + naFonte;
        const float *x1 = t.audio->canal(std::min(1, t.audio->canais - 1)) + naFonte;
        const bool nasBordas = a - t.posicao < t.fadeEntrada || t.posicao + t.duracao - b < t.fadeSaida;
        for (std::int64_t i = a; i < b; ++i) {
            const auto k = static_cast<std::int32_t>(i - posicao);
            float g = t.ganho * (ganho0 + passo * static_cast<float>(k));
            if (nasBordas) {
                const std::int64_t doComeco = i - t.posicao, doFim = t.duracao - 1 - doComeco;
                if (doComeco < t.fadeEntrada) g *= static_cast<float>(doComeco) / static_cast<float>(t.fadeEntrada);
                if (doFim < t.fadeSaida) g *= static_cast<float>(doFim) / static_cast<float>(t.fadeSaida);
            }
            esquerda[k] += x0[i] * g;
            direita[k] += x1[i] * g;
        }
    }
}

void Escuta::publicar(std::unique_ptr<Partitura> nova) {
    Partitura *ptr = nova.get();
    // um salto ainda não atendido foi pedido na linha do tempo de antes: segue só o mapa desta, sem o das anteriores
    const std::int64_t salto = salto_.exchange(-1);
    const std::int64_t saltoDaqui = salto >= 0 ? ptr->mapear(salto) : -1;
    // a que a thread de áudio ainda não pegou nunca vai tocar: o mapa de posição dela entra no da nova
    if (Partitura *velha = pendente_.exchange(nullptr)) {
        ptr->deslocamento += ptr->escala == 1.0 ? velha->deslocamento : std::llround(static_cast<double>(velha->deslocamento) * ptr->escala);
        ptr->escala *= velha->escala;
        velha->liberada.store(true);
    }
    vivas_.push_back(std::move(nova));
    pendente_.store(ptr);
    if (saltoDaqui >= 0) salto_.store(saltoDaqui);
}

void Escuta::recolher() {
    std::erase_if(vivas_, [](const auto &p) { return p->liberada.load(); });
}

bool Escuta::emUso(std::int64_t serie) const {
    return std::ranges::any_of(vivas_, [serie](const auto &p) { return p->serie == serie; });
}

void Escuta::buscar(std::int64_t posicao) { salto_.store(std::max<std::int64_t>(0, posicao)); }

std::int64_t Escuta::posicao() const {
    if (const std::int64_t salto = salto_.load(); salto >= 0) return salto;
    const std::int64_t p = posicaoPublicada_.load();
    const Partitura *nova = pendente_.load();  // só esta thread apaga partituras: o ponteiro vale
    return nova ? nova->mapear(p) : p;
}

void Escuta::soltarAQueSai() noexcept {
    if (saindo_ && saindo_ != atual_) saindo_->liberada.store(true);
    saindo_ = nullptr;
}

void Escuta::comecarFusao(std::int32_t duracao) noexcept {
    soltarAQueSai();  // a volta do ciclo pode vir na mesma amostra em que outra fusão acabou
    saindo_ = atual_;
    posicaoQueSai_ = posicao_;
    duracaoDaFusao_ = duracao;
    fusao_ = envelope_ > 0 && atual_ ? duracao : 0;
}

void Escuta::receberOsPedidos() noexcept {
    soltarAQueSai();
    if (Partitura *nova = pendente_.exchange(nullptr)) {
        comecarFusao(kFusao);
        atual_ = nova;
        posicao_ = nova->mapear(posicao_);
    }
    if (const std::int64_t salto = salto_.exchange(-1); salto >= 0) {
        if (!saindo_) comecarFusao(kFusao);
        posicao_ = salto;
    }
    if (fusao_ == 0) soltarAQueSai();
}

void Escuta::renderizar(float *esquerda, float *direita, std::int32_t quadros) noexcept {
    std::fill_n(esquerda, quadros, 0.0f);
    std::fill_n(direita, quadros, 0.0f);
    std::int32_t feito = 0;
    while (feito < quadros) {
        if (fusao_ == 0) receberOsPedidos();
        const std::int32_t alvo = tocando_.load() && atual_ ? kTransporte : 0;
        if (!atual_ || (envelope_ == 0 && alvo == 0)) break;
        if (posicao_ >= atual_->fim && fusao_ == 0) {
            tocando_.store(false);
            envelope_ = 0;
            break;
        }
        std::int32_t n = quadros - feito;
        const auto limitar = [&n](std::int64_t ate) { if (ate > 0 && ate < n) n = static_cast<std::int32_t>(ate); };
        limitar(fusao_);
        limitar(std::abs(alvo - envelope_));
        limitar(atual_->fim - posicao_);
        const bool temCiclo = atual_->cicloFim > atual_->cicloInicio;
        if (temCiclo) limitar(atual_->cicloFim - posicao_);

        const std::int32_t envelopeDepois = envelope_ < alvo ? envelope_ + n : envelope_ > alvo ? envelope_ - n : envelope_;
        const float e0 = static_cast<float>(envelope_) / kTransporte, e1 = static_cast<float>(envelopeDepois) / kTransporte;
        const auto total = static_cast<float>(duracaoDaFusao_);
        const float f0 = static_cast<float>(fusao_) / total, f1 = static_cast<float>(std::max(0, fusao_ - n)) / total;
        somarTrechos(atual_->trechos, posicao_, esquerda + feito, direita + feito, n, (1.0f - f0) * e0, (1.0f - f1) * e1);
        if (fusao_ > 0) {
            somarTrechos(saindo_->trechos, posicaoQueSai_, esquerda + feito, direita + feito, n, f0 * e0, f1 * e1);
            posicaoQueSai_ += n;
            fusao_ = std::max(0, fusao_ - n);
        }
        envelope_ = envelopeDepois;
        posicao_ += n;
        feito += n;
        // só quem chega ao fim do ciclo tocando volta; quem buscou um ponto depois dele segue adiante
        if (temCiclo && posicao_ == atual_->cicloFim) voltaDevida_ = true;
        // no meio de outra fusão, a volta espera ela acabar e desconta o atraso, para não sair da grade
        if (voltaDevida_ && fusao_ == 0) {
            comecarFusao(kFusaoDoCiclo);
            posicao_ = atual_->cicloInicio + (posicao_ - atual_->cicloFim) % (atual_->cicloFim - atual_->cicloInicio);
            voltaDevida_ = false;
        }
    }
    posicaoPublicada_.store(posicao_);
}

}  // namespace remix::escuta
