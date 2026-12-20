// F-SONS-DO-CATALOGO (Catálogo de Sons, ABI 9): loops explícitos por seção (`secoes[].loops`) e timbres na raiz (`timbres`).
#pragma once

#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_SONS_DO_CATALOGO = "F-SONS-DO-CATALOGO";

enum class PapelDoLoop { percussao, bateria, baixo, harmonico, textura };

std::optional<PapelDoLoop> parsearPapelDoLoop(std::string_view texto) noexcept;
std::string_view nomeDoPapelDoLoop(PapelDoLoop papel) noexcept;

struct LoopCitadoNaSecao {
    std::string id;
    double volume = 1.0;
    std::optional<PapelDoLoop> papel;  // vazio: usa o papel padrão da tabela ABI 9
};

struct LoopsDaSecao {
    std::vector<LoopCitadoNaSecao> itens;
};

/// Lê e valida `secoes[].loops` contra os IDs disponíveis na tabela da ABI 9 (Requisito 14.9).
/// Chamado somente quando `F-SONS-DO-CATALOGO` está ligada.
std::vector<LoopsDaSecao> lerLoopsDoPlano(const nlohmann::json &plano, const std::unordered_map<std::string, PapelDoLoop> &tabelaIDs);

/// Valida o formato básico de `timbres` na raiz do plano quando a flag está ligada.
void validarTimbresDoPlano(const nlohmann::json &plano);

void registrar_sons_do_catalogo(Catalogo &catalogo);

}  // namespace remix::flags
