// F-REVERB-ESTUDIO: adaptador fino da flag que substitui o Freeverb por efeitos::ReverbFDN nos buses vocal, chops, sintes e fx (breque).
#pragma once

#include <optional>
#include <string_view>

#include "efeitos/reverb_fdn.hpp"
#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_REVERB_ESTUDIO = "F-REVERB-ESTUDIO";

// Campo opcional `plano.reverb` (Formato 2, nível raiz): `sala`, `pre_delay_ms`, `mono_maker_hz`.
// Quando omitidos, cada bus usa seu preset musical dedicado.
struct ReverbDoPlano {
    std::optional<efeitos::SalaFDN> sala;
    std::optional<float> preDelayMs;
    std::optional<float> monoMakerHz;
};

std::string_view nome(efeitos::SalaFDN sala);

// Lê `plano.reverb`. Chaves desconhecidas ou valores fora da faixa lançam ErroDeEntrada.
ReverbDoPlano lerReverb(const nlohmann::json &plano);

// Construtores de parâmetros calibrados para paridade de nível seco/molhado com o Freeverb nos call-sites do motor.
efeitos::ParametrosFDN parametrosReverbVocalLeve(const ReverbDoPlano &config, float molhado);
efeitos::ParametrosFDN parametrosReverbVocalDistante(const ReverbDoPlano &config);
efeitos::ParametrosFDN parametrosReverbChops(const ReverbDoPlano &config);
efeitos::ParametrosFDN parametrosReverbSintes(const ReverbDoPlano &config, float salaOriginal, float molhado);
efeitos::ParametrosFDN parametrosReverbBreque(const ReverbDoPlano &config, float molhado);

void registrar_reverb_estudio(Catalogo &catalogo);

}  // namespace remix::flags
