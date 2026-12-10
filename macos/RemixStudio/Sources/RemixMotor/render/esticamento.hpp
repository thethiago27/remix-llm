// Algoritmo 2 (design.md): compassos esticados em paralelo, com cache LRU compartilhado no RMMotor.
// Equivale a Renderizador._compasso_esticado, _ajustar_tamanho e _aplicar_fades de remixer/render.py.
#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <list>
#include <map>
#include <memory>
#include <mutex>
#include <span>
#include <vector>

#include "comum/audio.hpp"
#include "comum/cancelamento.hpp"
#include "comum/pool.hpp"
#include "comum/progresso.hpp"
#include "ponte/dominio.hpp"
#include "render/grade.hpp"
#include "render/time_stretch.hpp"

namespace remix {

inline constexpr int SR_RENDER = 44100;
inline constexpr std::int64_t CROSSFADE = static_cast<std::int64_t>(0.006 * SR_RENDER);  // 264 amostras (6 ms a 44,1 kHz)
inline constexpr std::int64_t MINIMO_AMOSTRAS_STRETCH = 2048;

// Identidade monotônica de um RMAudio selado (evita colisões no cache entre renders caso um endereço seja reutilizado).
using IdDoAudio = std::uint64_t;
IdDoAudio proximoIdDoAudio() noexcept;

// Chave do cache de compassos esticados (Algoritmo 2). Ordenação total estável para sort/unique e std::map.
struct ChaveDeCompasso {
    IdDoAudio stem = 0;                   // identidade do RMAudio selado (vocal, bateria ou harmonia)
    TipoDeStem tipo = TipoDeStem::vocal;  // escolhe as opções do Rubber Band (_opcoes_time_stretch)
    int indice = 0;                       // compasso da original
    std::int64_t alvo = 0;                // amostras do compasso na grade nova
    int transpor = 0;                     // semitons

    auto operator<=>(const ChaveDeCompasso &) const = default;
};

struct StemIdentificado {
    IdDoAudio id = 0;
    const Audio *audio = nullptr;
};

struct StemsParaEsticar {
    StemIdentificado vocal;
    StemIdentificado bateria;
    StemIdentificado harmonia;
    std::array<StemIdentificado, 4> bateriaPecas{};  // kick, snare, toms, cymbals (F-BATERIA-PECAS, ABI 7)

    const Audio *buscar(IdDoAudio id) const noexcept;
    const Audio *porTipo(TipoDeStem tipo) const noexcept;
};

struct ContextoDeEsticamento {
    const Cancelamento *cancelamento = nullptr;  // verificado a cada compasso
    Progresso *progresso = nullptr;
    PoolDeThreads *pool = nullptr;
    double progressoBase = 0.0;
    double progressoFaixa = 1.0;
};

// Helpers de fatia, ajuste de tamanho e rampas lineares (paridade com remixer/render.py e NumPy).
Audio fatiarComoNumPy(const Audio &audio, std::int64_t inicio, std::int64_t fim);
Audio ajustarTamanho(Audio audio, std::int64_t n);
void aplicarFades(Audio &audio, std::int64_t n);

std::size_t bytesDoAudio(const Audio &audio) noexcept;

// Cache thread-safe de compassos esticados com orçamento em bytes/MB e despejo LRU, mantido no RMMotor entre renders.
class CacheDeCompassos {
public:
    static constexpr std::size_t kBytesPorMB = 1024ULL * 1024ULL;

    static std::size_t bytesDeMB(std::size_t mb) noexcept;

    explicit CacheDeCompassos(std::size_t orcamentoBytes = 1024ULL * kBytesPorMB);
    static CacheDeCompassos comOrcamentoMB(std::size_t mb);

    CacheDeCompassos(const CacheDeCompassos &) = delete;
    CacheDeCompassos &operator=(const CacheDeCompassos &) = delete;

    // Busca no cache e promove para mais recente (LRU). Devolve nullptr se ausente.
    std::shared_ptr<const Audio> obter(const ChaveDeCompasso &chave);

    // Devolve as chaves ausentes preservando a ordem de entrada (e promove no LRU as presentes).
    std::vector<ChaveDeCompasso> ausentes(const std::vector<ChaveDeCompasso> &chaves);

    // Insere sob mutex, despejando entradas menos recentes até caber no orçamento.
    // Se a entrada exceder o orçamento (ou orçamento == 0), não é retida no cache, mas o ponteiro é devolvido.
    std::shared_ptr<const Audio> inserir(const ChaveDeCompasso &chave, Audio audio);

    void limpar();
    void definirOrcamentoBytes(std::size_t bytes);

    bool contem(const ChaveDeCompasso &chave) const;
    std::size_t orcamentoBytes() const;
    std::size_t bytesUsados() const;
    std::size_t quantidade() const;
    std::size_t despejos() const;
    std::size_t acertos() const;
    std::size_t faltas() const;

private:
    struct Entrada {
        ChaveDeCompasso chave;
        std::shared_ptr<const Audio> audio;
        std::size_t bytes = 0;
    };

    void despejarAte(std::size_t limiteBytes);

    mutable std::mutex mutex_;
    std::size_t orcamentoBytes_ = 0;
    std::size_t bytesUsados_ = 0;
    std::size_t despejos_ = 0;
    std::size_t acertos_ = 0;
    std::size_t faltas_ = 0;
    std::list<Entrada> lru_;
    std::map<ChaveDeCompasso, std::list<Entrada>::iterator> indice_;
};

// Estica um único compasso (função pura): devolve exatamente k.alvo + CROSSFADE amostras por canal;
// entrada silenciosa ou < 2.048 amostras -> silêncio. Com `r2`, usa o motor R2 (faster) do Rubber Band no lugar do R3 (finer), onde as opções
// por stem mudam a saída (F-ESTICAR-OPCOES, tarefa 36.3).
Audio esticarCompasso(const Audio &stem, std::span<const double> iniciosCompasso,
                      const ChaveDeCompasso &k, double sr = static_cast<double>(SR_RENDER), bool r2 = false);
Audio esticarCompasso(const Audio &stem, const Analise &analise,
                      const ChaveDeCompasso &k, double sr = static_cast<double>(SR_RENDER), bool r2 = false);

// Ordenação e unicidade estável de chaves de compasso.
std::vector<ChaveDeCompasso> normalizarChaves(std::vector<ChaveDeCompasso> chaves);

// Algoritmo 2: ordena e deduplica `chaves`, estica os ausentes em paralelo no pool verificando cancelamento
// a cada compasso, insere no `cache` e devolve o mapa de todas as chaves pedidas para o render atual.
std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> prepararEsticamentos(
    std::vector<ChaveDeCompasso> chaves,
    const Analise &analise,
    const StemsParaEsticar &stems,
    CacheDeCompassos &cache,
    const ContextoDeEsticamento &ctx = {},
    double sr = static_cast<double>(SR_RENDER),
    bool r2 = false);

// Coleta todas as chaves de compasso necessárias para um plano (como no início do Algoritmo 3).
// Com `bateriaPecasPorSecao`, inclui também as chaves dos sub-stems de bateria pedidos em cada seção (`F-BATERIA-PECAS`).
std::vector<ChaveDeCompasso> chavesNecessarias(const Plano &plano, const Analise &analise,
                                               const Grade &grade, const StemsParaEsticar &stems,
                                               const std::vector<std::array<bool, 4>> *bateriaPecasPorSecao = nullptr);

}  // namespace remix
