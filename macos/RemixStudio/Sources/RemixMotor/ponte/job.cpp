#include "ponte/tipos.hpp"

extern "C" RMJob *rm_job_criar(RMProgresso progresso, void *contexto) noexcept {
    try {
        return new RMJob(progresso, contexto);
    } catch (...) {
        return nullptr;
    }
}

extern "C" void rm_job_cancelar(RMJob *job) noexcept {
    if (job) job->cancelamento.pedir();
}

extern "C" void rm_job_destruir(RMJob *job) noexcept { delete job; }
