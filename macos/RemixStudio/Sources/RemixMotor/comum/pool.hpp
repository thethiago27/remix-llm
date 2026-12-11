// Pool de threads (std::jthread) com junção em ordem fixa: `executar(n, f)` roda f(0..n-1) e só volta quando todas terminaram.
// Cada tarefa escreve num destino próprio, então o resultado não depende do número de threads nem da ordem de agendamento.
// Se alguma tarefa lançar, as ainda não iniciadas são puladas e a exceção da tarefa de MENOR índice é relançada (determinístico).
// Qualquer thread pode chamar `executar`, inclusive ao mesmo tempo que outra ou de dentro de uma tarefa do próprio pool: cada chamada
// tem o seu lote e quem chama consome esse lote até o fim, enquanto os workers passam para o lote mais novo. Não há trava entre chamadas
// (uma trava faria a chamada aninhada esperar para sempre a tarefa que a fez).
#pragma once

#include <atomic>
#include <condition_variable>
#include <cstddef>
#include <exception>
#include <functional>
#include <memory>
#include <mutex>
#include <thread>
#include <vector>

namespace remix {

class PoolDeThreads {
public:
    explicit PoolDeThreads(std::size_t threads);  // threads >= 1; 1 roda tudo na thread de quem chama
    ~PoolDeThreads();
    PoolDeThreads(const PoolDeThreads &) = delete;
    PoolDeThreads &operator=(const PoolDeThreads &) = delete;

    std::size_t threads() const noexcept { return threads_; }
    void executar(std::size_t n, const std::function<void(std::size_t)> &tarefa);

private:
    // Um lote por chamada de `executar`. Cada worker segura o seu, então um worker atrasado nunca toca o estado do lote seguinte.
    struct Lote {
        const std::function<void(std::size_t)> *tarefa = nullptr;
        std::size_t total = 0;
        std::atomic<std::size_t> proximo{0};
        std::atomic<bool> abortar{false};
        std::vector<std::exception_ptr> erros;
        std::mutex mutex;
        std::condition_variable terminou;
        std::size_t concluidas = 0;
    };
    static void consumir(Lote &lote);

    std::size_t threads_;
    std::vector<std::jthread> workers_;
    std::mutex mutex_;
    std::condition_variable_any acordar_;
    std::shared_ptr<Lote> lote_;  // protegido por mutex_
    std::size_t geracao_ = 0;
};

}  // namespace remix
