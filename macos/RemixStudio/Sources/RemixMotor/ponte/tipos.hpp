// Definições dos handles opacos da ABI (RMMotor, RMJob, RMAudio, RMTexto, RMRender).
#pragma once

#include <map>
#include <memory>
#include <string>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/pool.hpp"
#include "comum/progresso.hpp"
#include "remix_motor.h"
#include "render/esticamento.hpp"

struct RMMotor {
    explicit RMMotor(std::size_t threads, std::size_t cache_compassos_mb);
    remix::PoolDeThreads pool;
    std::size_t cache_compassos_mb;
    remix::CacheDeCompassos cache_compassos;
};

struct RMJob {
    RMJob(RMProgresso cb, void *contexto)
        : progresso([cb, contexto](double fracao, const std::string &etapa) {
              if (cb) cb(contexto, fracao, etapa.c_str());
          }) {}
    remix::Cancelamento cancelamento;
    remix::Progresso progresso;
};

struct RMAudio {
    RMAudio(int32_t canais, int64_t amostras, double taxa)
        : id(remix::proximoIdDoAudio()), audio(canais, amostras, taxa) {}
    explicit RMAudio(remix::Audio &&a)
        : id(remix::proximoIdDoAudio()), audio(std::move(a)) {}
    remix::IdDoAudio id;
    remix::Audio audio;
    bool selado = false;
};

struct RMTexto {
    explicit RMTexto(std::string s) : texto(std::move(s)) {}
    std::string texto;
};

struct RMRender {
    std::string json;
    std::string metricas_v2;  // metricas-v2.json (Modelo 8) com `"metricas": "v2"`; vazio sem ele
    std::unique_ptr<RMAudio> master;
    std::map<std::string, std::unique_ptr<RMAudio>> buses;  // só os pedidos em opcoes_render.json
};
