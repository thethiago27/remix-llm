// Progresso com limite de frequência: no máximo ~20 atualizações por segundo, sempre passando a primeira e a final (fracao >= 1).
#pragma once

#include <chrono>
#include <functional>
#include <mutex>
#include <string>

namespace remix {

class Progresso {
public:
    using Callback = std::function<void(double fracao, const std::string &etapa)>;

    explicit Progresso(Callback cb = {}, std::chrono::milliseconds intervalo = std::chrono::milliseconds(50))
        : cb_(std::move(cb)), intervalo_(intervalo) {}

    // Pode ser chamado de qualquer thread. O callback roda um de cada vez, sob trava, e precisa voltar rápido.
    void informar(double fracao, const std::string &etapa) {
        if (!cb_) return;
        std::lock_guard<std::mutex> trava(mutex_);
        const auto agora = std::chrono::steady_clock::now();
        const bool final = fracao >= 1.0;
        if (enviado_ && !final && agora - ultimo_ < intervalo_) return;
        enviado_ = true;
        ultimo_ = agora;
        cb_(fracao < 0.0 ? 0.0 : (fracao > 1.0 ? 1.0 : fracao), etapa);
    }

private:
    Callback cb_;
    std::chrono::milliseconds intervalo_;
    std::mutex mutex_;
    bool enviado_ = false;
    std::chrono::steady_clock::time_point ultimo_{};
};

}  // namespace remix
