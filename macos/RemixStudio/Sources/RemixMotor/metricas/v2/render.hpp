// Métricas v2 (tarefas 30.2 e 30.3, Modelo 8): o `metricas-v2.json` de um áudio qualquer (`rm_medir_audio`) e do render com
// `"metricas": "v2"`. São sempre adicionais: as métricas v1 do `render.json` (as da crítica do Python) não mudam. Os métodos seguem os
// scripts da triagem de 28/11 (`m1_remixes.py`, `m6_esticamento.py` e `m7_render_curto.py`), para a Propriedade 35 comparar número
// com número; o que a triagem não mediu (fluxo espectral, ataques da voz contra a grade e choque por compasso) está definido aqui.
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "ponte/dominio.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::v2 {

// Grade de compassos para medir: o compasso k começa em nearbyint((inicioS + k · 240 / bpm) · taxa), a mesma conta da `Grade` do render
// quando inicioS = 0; o swing atrasa as semicolcheias ímpares, como no render.
struct GradeDeMedicao {
    double bpm = 120.0;
    double inicioS = 0.0;
    double taxa = 44100.0;
    double swing = 0.0;

    std::int64_t amostra(double compasso) const;
    std::int64_t passo(int compasso, int passo) const;
};

struct SecaoDeMedicao {
    std::string nome;
    int inicio = 0;      // compasso da grade onde a seção começa
    int compassos = 0;
    bool temVoz = true;  // emendas e ataques só nas seções com voz
};

enum class Metrica { lufsIntegrado, momentary, shortTerm, truePeak, plr, lra, bandas, impacto, emendas, ataques };
std::optional<Metrica> metricaPeloNome(std::string_view nome);

struct PedidoDeMedicao {
    std::vector<Metrica> metricas{Metrica::lufsIntegrado};
    std::vector<SecaoDeMedicao> secoes;  // consecutivas desde o compasso 0 da grade
    GradeDeMedicao grade;
    bool temGrade = false;

    bool pede(Metrica m) const;
};

// `rm_medir_audio`: {"global": {...}, "secoes": [...]}, só com as métricas pedidas; as de seção precisam da grade e das seções.
// O áudio inteiro é a faixa medida; "emendas" e "ataques" tratam o áudio como a voz.
nlohmann::json medirAudio(const Audio &audio, const PedidoDeMedicao &pedido, const Cancelamento *cancelamento);

// O que o render entrega às métricas v2, antes de liberar os buses.
struct EntradaDasMetricasDoRender {
    const Audio *master = nullptr;
    const Audio *preLimiter = nullptr;  // o mix que entra no primeiro limiter do master, já com o ganho de normalização
    double compensacaoDb = 0.0;         // ganho da segunda passada do master (0 quando ela não acontece)
    std::int64_t fimMusical = 0;
    const Plano *plano = nullptr;
    int sr = 44100;
    std::vector<std::pair<std::string, const Audio *>> buses;  // na ordem do render (bateria, baixo, harmonia, chops, sintes, vocal, fx)
};

// O `metricas-v2.json` do render: tudo o que `medirAudio` dá sobre o master em [0, fimMusical), mais a redução de ganho do limiter, o
// dono do grave, o LUFS por bus, a voz contra o resto em 1,6–4 kHz, as emendas e os ataques do bus vocal e o choque por compasso.
nlohmann::json medirRender(const EntradaDasMetricasDoRender &entrada, const Cancelamento *cancelamento);

}  // namespace remix::v2
