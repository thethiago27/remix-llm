// F-SONS-DO-CATALOGO (Catálogo de Sons, ABI 9): loops explícitos por seção (`secoes[].loops`) e, desde a ABI 15, batidas avulsas
// (`secoes[].batidas`).
#pragma once

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_SONS_DO_CATALOGO = "F-SONS-DO-CATALOGO";

enum class PapelDoLoop { percussao, bateria, baixo, harmonico, textura };

std::optional<PapelDoLoop> parsearPapelDoLoop(std::string_view texto) noexcept;
std::string_view nomeDoPapelDoLoop(PapelDoLoop papel) noexcept;

/// Quantos loops uma seção cita; o mesmo número de `LimitesDoPlano.maximoDeLoops`, no núcleo.
inline constexpr std::size_t MAXIMO_DE_LOOPS_POR_SECAO = 6;

struct LoopCitadoNaSecao {
    std::string id;
    double volume = 1.0;
    std::optional<PapelDoLoop> papel;  // vazio: usa o papel padrão da tabela ABI 9
    int entra = 1;                     // o primeiro compasso da seção em que o loop toca, a partir de 1
    int sai = 0;                       // o último, inclusive; sem o campo, o último da seção
};

struct LoopsDaSecao {
    std::vector<LoopCitadoNaSecao> itens;
};

/// Lê e valida `secoes[].loops` contra os IDs disponíveis na tabela da ABI 9 (Requisito 14.9).
/// Chamado somente quando `F-SONS-DO-CATALOGO` está ligada.
std::vector<LoopsDaSecao> lerLoopsDoPlano(const nlohmann::json &plano, const std::unordered_map<std::string, PapelDoLoop> &tabelaIDs);

/// Uma batida avulsa: toca uma vez, no compasso (a partir de 1) e no tempo (1 a menos de 5, com fração) da seção.
struct BatidaCitadaNaSecao {
    std::string id;
    int compasso = 1;
    double tempo = 1.0;
    double volume = 1.0;
};

/// Lê e valida `secoes[].batidas` contra os IDs das batidas da tabela (`compassos == 0`). Só com `F-SONS-DO-CATALOGO` ligada.
std::vector<std::vector<BatidaCitadaNaSecao>> lerBatidasDoPlano(const nlohmann::json &plano, const std::unordered_set<std::string> &ids);

void registrar_sons_do_catalogo(Catalogo &catalogo);

}  // namespace remix::flags
