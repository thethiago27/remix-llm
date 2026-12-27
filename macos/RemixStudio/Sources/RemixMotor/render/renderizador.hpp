// Algoritmo 3 (design.md): o render com os buses. Determinístico: o mesmo plano com os mesmos
// stems dá os mesmos bits, com qualquer número de threads (só o esticamento roda em paralelo, e cada compasso é independente).
#pragma once

#include <array>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "chops/chops.hpp"
#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/pool.hpp"
#include "comum/progresso.hpp"
#include "metricas/metricas_render.hpp"
#include "ponte/dominio.hpp"
#include "render/esticamento.hpp"
#include "render/flags/flags.hpp"
#include "render/flags/instrumentos.hpp"
#include "render/flags/bateria_pecas.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/master_estudio.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/flags/sat_neural.hpp"
#include "render/flags/sons_do_catalogo.hpp"
#include "render/flags/volumes.hpp"
#include "render/grade.hpp"
#include "render/mix.hpp"
#include "render/programacao.hpp"

namespace remix {

inline constexpr std::int64_t PASSOS_DO_RENDER = 16;

// Os sub-buses espaciais do master Atmos (tarefa 48.1): só existem quando algum deles é pedido em `OpcoesDoRender::buses`. Não entram nas
// métricas nem em `nomesDosBuses`, e os buses de sempre ficam bit a bit iguais com ou sem eles. `bateria_aereos` e `vocal_ambiencia` são
// acompanhados; `bateria_chao` e `vocal_seco` são o resíduo (o bus de sempre menos o acompanhado), então cada par soma o bus de sempre.
inline constexpr std::array<std::string_view, 8> SUB_BUSES_ESPACIAIS = {
    "bateria_chao", "bateria_aereos", "baixo_espacial", "harmonia_espacial", "sintes_espacial", "chops_espacial", "vocal_seco", "vocal_ambiencia",
};

// Os sub-buses da escuta ao vivo do editor (ABI 16): a bateria original sem os loops, a harmonia e os chops, com os efeitos de seção (os buses
// comuns saem sem os filtros). Opcionais como os espaciais: só existem se pedidos em `OpcoesDoRender::buses`.
inline constexpr std::array<std::string_view, 3> SUB_BUSES_DA_ESCUTA = {"escuta_bateria", "escuta_harmonia", "escuta_chops"};

struct Marco {
    std::string nome;
    double inicioS = 0.0;
    int compassos = 0;
    std::string fonte;
    std::string vocal;
};

// Pedaço de vocal já posicionado: `audio` começa em `posicao`; só [inicioSom, fimSom) soa.
struct TrechoDeVocal {
    std::int64_t posicao = 0;
    Audio audio;
    std::int64_t inicioSom = 0;
    std::int64_t fimSom = 0;
    bool picotado = false;  // stutter: o corte é proposital, então é ele quem cede numa sobreposição
    int secao = -1;         // o índice da seção do plano que o criou (o ganho da voz por seção da F-VOZ-POR-SECAO, tarefa 34.8)
};

struct CorteDeVocal {
    std::int64_t cabeca = 0;
    std::int64_t cauda = 0;
    std::int64_t rampaCabeca = 0;
    std::int64_t rampaCauda = 0;
};

// `_DetectorDePausas`: acha pausas da voz (respirações, fim de frase) para cortar sem picotar palavras.
class DetectorDePausas {
public:
    DetectorDePausas(const Audio &vocal, int sr);

    CorteDeVocal aparar(const Audio &audio, std::int64_t comeco, std::int64_t fim, std::int64_t antes, std::int64_t depois,
                        std::int64_t janela) const;
    // Amostra onde começa a última pausa da voz em [desde, ate), ou -1 se já está quieto em `ate` ou não há pausa.
    std::int64_t pausaAntes(const Audio &audio, std::int64_t ate, std::int64_t desde) const;

private:
    std::vector<bool> quietoEm(const Audio &audio) const;

    int sr_;
    std::int64_t hop_;
    float limiar_ = 0.0f;
};

struct OpcoesDoRender {
    std::vector<std::string> buses;           // os buses que o chamador quer receber; a crítica usa os outros e depois os libera
    bool metricas = true;
    bool metricasV2 = false;                  // `"metricas": "v2"`: as métricas v1 de sempre e, à parte, o metricas-v2.json (tarefa 30.3)
    std::uint64_t limiteDeMemoriaBytes = 0;   // 0: 80% da memória física
    flags::FlagsDoRender flags;               // as flags efetivas (tarefa 33.1); o padrão é sem flags
    std::vector<std::optional<flags::BrequeDaSecao>> breque;  // `secoes[].breque`, lido só com a F-BREQUE-COM-CAUDA (tarefa 34.12)
    std::optional<flags::SaturacaoNeural> saturacaoNeural;  // F-SAT-NEURAL (tarefa 47.9): o campo e o modelo aberto; sem a flag, nenhum
    std::optional<flags::MasterDoPlano> masterEstudio;    // F-MASTER-ESTUDIO v2: config de `plano.master` quando a flag está ligada
    std::optional<flags::ReverbDoPlano> reverbEstudio;    // F-REVERB-ESTUDIO: config de `plano.reverb` quando a flag está ligada
    // A escala dos graus com a F-TOM-CONFIANCA (tarefa 36.13), tirada dos detalhes; sem a flag, nenhuma
    std::optional<Escala> escalaComFlags;
    // O quanto os chops sobem, em semitons, com a F-AFINACAO-REFERENCIA (tarefa 36.15); sem a flag, ou abaixo do limiar, nenhum
    std::optional<double> desvioDaAfinacao;
    // O contorno de pitch vocal da F-CHOPS-PITCH-NEURAL (Frente 2), tirado de `detalhes.f0_vocal`; sem a flag, nenhum
    std::optional<F0VocalNeural> f0VocalNeural;
    // Peças da bateria original por seção (`secoes[].bateria_pecas`), lido só com F-BATERIA-PECAS (Frente 3)
    std::vector<std::optional<flags::BateriaPecasDaSecao>> bateriaPecas;
    // Loops citados em `secoes[].loops`, lidos e validados só com F-SONS-DO-CATALOGO (ABI 9)
    std::vector<flags::LoopsDaSecao> loopsDoPlano;
    // Batidas avulsas citadas em `secoes[].batidas`, com a mesma flag (ABI 15)
    std::vector<std::vector<flags::BatidaCitadaNaSecao>> batidasDoPlano;
    // `secoes[].volumes`: a voz, a bateria e a harmonia originais, lidos só com a F-VOZ-POR-SECAO
    std::vector<flags::VolumesDaSecao> volumesDoPlano;
};

struct ContextoDoRender {
    const Cancelamento *cancelamento = nullptr;
    Progresso *progresso = nullptr;
    PoolDeThreads *pool = nullptr;
    CacheDeCompassos *cache = nullptr;  // sem cache, o render usa um próprio, só dele
};

struct LoopDoCatalogo {
    std::string id;
    const Audio *audio = nullptr;
    int compassos = 0;  // 1, 2, 4 ou 8; 0 numa batida avulsa, que toca uma vez e sem esticar (ABI 15)
    double semitons = 0.0;
    double ganho = 1.0;
    flags::PapelDoLoop papel = flags::PapelDoLoop::percussao;
};

// O som pronto de um instrumentista numa seção (ABI 17)
struct ParteDoRender {
    int secao = 0;
    flags::BusDoInstrumento bus = flags::BusDoInstrumento::sintes;
    const Audio *audio = nullptr;
    double volume = 1.0;
};

struct EntradaDoRender {
    const Analise *analise = nullptr;
    StemsParaEsticar stems;
    std::vector<LoopDoCatalogo> loops;       // opcional (ABI 9): tabela de loops do Catálogo de Sons
    std::vector<ParteDoRender> partes;       // opcional (ABI 17): tocadas só com a F-INSTRUMENTOS
};

struct ResultadoDoRender {
    Audio audio;
    std::vector<Marco> marcos;
    std::map<std::string, Audio> buses;  // só os pedidos em OpcoesDoRender::buses (e que existem)
    std::vector<std::string> nomesDosBuses;  // todos os que existiram, em ordem alfabética
    std::int64_t fimMusical = 0;
    double lufsAlvo = 0.0;
    MetricasDoRender metricas;
    std::string metricasV2;                                 // o metricas-v2.json (Modelo 8), vazio sem `"metricas": "v2"`
    std::optional<flags::RelatorioMasterEstudio> masterEstudio;  // preenchido só quando F-MASTER-ESTUDIO está ligada
    std::vector<CorteDeVocal> cortes;                       // argumentos de `_recortar`, na ordem das chamadas
    std::vector<std::vector<TrechoDeVocal>> sobreposicoes;  // resultado de `_resolver_sobreposicoes`
};

ResultadoDoRender renderizar(const Plano &plano, const EntradaDoRender &entrada, const OpcoesDoRender &opcoes,
                             const ContextoDoRender &contexto);

}  // namespace remix
