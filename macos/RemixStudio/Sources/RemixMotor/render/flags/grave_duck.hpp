// F-GRAVE-DUCK (tarefa 34.1, Componente 12, Modelo 9): abaixa o 808 sob o kick também no kit funk, com a profundidade e a recuperação de
// `comum/calibraveis.hpp`, ou segue `secoes[].grave` do plano. Buses `baixo` e master: os outros buses seguem os ganhos do render sem a flag
// (renderizador.cpp), para a flag só mudar o que declara (Propriedade 28).
#pragma once

#include <cstdint>
#include <optional>
#include <string_view>
#include <vector>

#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_GRAVE_DUCK = "F-GRAVE-DUCK";

// Quem fica com o sub numa seção (`secoes[].grave.dono`). `compartilhado`, o padrão, é o render sem a flag naquela seção.
enum class DonoDoGrave { kick, b808, baixo, compartilhado };

struct GraveDaSecao {
    DonoDoGrave dono = DonoDoGrave::compartilhado;
    // O quanto o baixo da seção (808, sintetizado ou slap) abaixa sob cada kick, de 0 (nada) a 1 (some no ataque); só com dono kick, 808
    // ou baixo. Sem ele, o dono kick usa a profundidade de sempre de cada baixo, e o dono 808 ou baixo não abaixa.
    std::optional<double> ducking;
};

// O `grave` de cada seção do plano JSON, na ordem das seções; nullopt na seção sem o campo ou com ele nulo. Um grave mal formado é
// ErroDeEntrada, com o caminho: o validador do Swift recusa o mesmo antes, e o motor confere de novo, como faz com o resto do plano.
std::vector<std::optional<GraveDaSecao>> lerGrave(const nlohmann::json &plano);

// Os bombeados do baixo com a flag, em todo o render: o do baixo sintetizado e do slap, e o do 808. Cada kick usa a profundidade e a
// recuperação da seção em que cai, e o bombeado dele pode entrar na seção seguinte, como no render sem a flag.
struct EnvelopesDoGrave {
    std::vector<float> baixo;
    std::vector<float> b808;
};

EnvelopesDoGrave envelopesDoGrave(const Plano &plano, const std::vector<std::optional<GraveDaSecao>> &grave,
                                  const std::vector<std::vector<std::int64_t>> &kicksPorSecao, std::int64_t n, int sr);

void registrar_grave_duck(Catalogo &catalogo);

}  // namespace remix::flags
