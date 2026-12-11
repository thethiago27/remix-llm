#include "comum/pool.hpp"

#include <algorithm>

namespace remix {

PoolDeThreads::PoolDeThreads(std::size_t threads) : threads_(std::max<std::size_t>(threads, 1)) {
    for (std::size_t i = 1; i < threads_; ++i) {  // a thread de quem chama também trabalha
        workers_.emplace_back([this](std::stop_token parar) {
            std::size_t vista = 0;
            while (true) {
                std::shared_ptr<Lote> lote;
                {
                    std::unique_lock<std::mutex> trava(mutex_);
                    if (!acordar_.wait(trava, parar, [&] { return geracao_ != vista; })) return;  // pediram para parar
                    vista = geracao_;
                    lote = lote_;
                }
                if (lote) consumir(*lote);
            }
        });
    }
}

PoolDeThreads::~PoolDeThreads() {
    for (auto &w : workers_) w.request_stop();
    acordar_.notify_all();
    workers_.clear();  // junta as threads ANTES de mutex_ e acordar_ morrerem (os membros são destruídos em ordem inversa)
}

void PoolDeThreads::consumir(Lote &lote) {
    while (true) {
        const std::size_t i = lote.proximo.fetch_add(1, std::memory_order_relaxed);
        if (i >= lote.total) break;
        if (!lote.abortar.load(std::memory_order_relaxed)) {
            try {
                (*lote.tarefa)(i);
            } catch (...) {
                lote.erros[i] = std::current_exception();  // cada tarefa escreve só a própria posição
                lote.abortar.store(true, std::memory_order_relaxed);
            }
        }
        std::lock_guard<std::mutex> trava(lote.mutex);
        if (++lote.concluidas == lote.total) lote.terminou.notify_all();
    }
}

void PoolDeThreads::executar(std::size_t n, const std::function<void(std::size_t)> &tarefa) {
    if (n == 0) return;
    auto lote = std::make_shared<Lote>();
    lote->tarefa = &tarefa;
    lote->total = n;
    lote->erros.assign(n, nullptr);
    {
        std::lock_guard<std::mutex> trava(mutex_);
        lote_ = lote;
        ++geracao_;
    }
    acordar_.notify_all();
    consumir(*lote);
    std::exception_ptr primeiro;
    {
        std::unique_lock<std::mutex> trava(lote->mutex);
        lote->terminou.wait(trava, [&] { return lote->concluidas == lote->total; });
        for (auto &e : lote->erros) {
            if (e) {
                primeiro = e;
                break;  // menor índice
            }
        }
    }
    {
        // O lote terminou (todos contaram em concluidas): soltar a referência do pool antes de voltar, para lote_ não guardar o ponteiro
        // para `tarefa`, que é de quem chamou e morre ao sair de executar. Higiene: um worker atrasado que pegasse esse lote veria
        // proximo >= total e sairia sem tocar em `tarefa`. Se outra chamada já pôs o lote dela em lote_, ele fica.
        std::lock_guard<std::mutex> trava(mutex_);
        if (lote_ == lote) lote_.reset();
    }
    if (primeiro) std::rethrow_exception(primeiro);
}

}  // namespace remix
