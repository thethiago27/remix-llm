#pragma once

#include <atomic>

#include "comum/erros.hpp"

namespace remix {

class Cancelamento {
public:
    void pedir() noexcept { pedido_.store(true, std::memory_order_relaxed); }  // qualquer thread, idempotente
    bool pedido() const noexcept { return pedido_.load(std::memory_order_relaxed); }
    void verificar() const {
        if (pedido()) throw Cancelado{};
    }

private:
    std::atomic<bool> pedido_{false};
};

}  // namespace remix
