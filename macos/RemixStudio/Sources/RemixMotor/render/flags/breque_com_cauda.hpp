// F-BREQUE-COM-CAUDA (tarefa 34.12, Componente 12, Modelo 9): no breque, a base para, mas um reverb do último tempo antes do corte fica soando
// em médios e agudos (acima de `L-BREQUE-CAUDA-CORTE-HZ`), no bus `fx`, como a cauda de um efeito depois do fader sobrevive ao corte; ou segue
// `secoes[].breque`. Buses `fx`, `vocal` e master.
//
// O breque de `secoes[].breque` silencia a música e os efeitos, mas não os buses de instrumento: eles ficam como no render sem a flag, que
// ignora o campo, para a flag só mudar o que declara (Propriedade 28). shortcut: nesse trecho, os buses da base têm som que o master não tem, e
// as métricas por bus o medem; quando o A/B aprovar a flag, declarar os buses da base nela e silenciá-los também.
#pragma once

#include <cstdint>
#include <optional>
#include <string_view>
#include <vector>

#include "comum/audio.hpp"
#include "ponte/dominio.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

struct ReverbDoPlano;

inline constexpr std::string_view F_BREQUE_COM_CAUDA = "F-BREQUE-COM-CAUDA";

// Um breque: quantos tempos a base fica parada antes do fim da seção, e se a cauda soa.
struct BrequeDaSecao {
    int tempos = 1;
    bool cauda = true;
};

// O `breque` de cada seção do plano JSON, na ordem das seções; nullopt na seção sem o campo ou com ele nulo. Um breque mal formado, ou com
// `pausa_antes_do_drop` na mesma seção, é ErroDeEntrada com o caminho: o validador do Swift recusa o mesmo antes.
std::vector<std::optional<BrequeDaSecao>> lerBreque(const nlohmann::json &plano);

// O breque de uma seção num render com a flag: o do campo, ou o da `pausa_antes_do_drop` (1 tempo, com cauda), que silencia também os buses
// de instrumento, como sem a flag.
struct BrequeDoRender {
    int tempos = 1;
    bool cauda = true;
    bool daPausa = false;
};

std::vector<std::optional<BrequeDoRender>> brequesDoRender(const Plano &plano, const std::vector<std::optional<BrequeDaSecao>> &campo);

// A cauda de um breque: o reverb (só o molhado) do último tempo da música antes do corte, sem o que fica abaixo de L-BREQUE-CAUDA-CORTE-HZ, do
// corte até `fim`, com rampas curtas na entrada e na saída. `musica` é a música antes do silêncio do breque.
Audio caudaDoBreque(const Audio &musica, std::int64_t corte, std::int64_t fim, std::int64_t tempo, int sr,
                    const ReverbDoPlano *reverbEstudio = nullptr);

void registrar_breque_com_cauda(Catalogo &catalogo);

}  // namespace remix::flags
