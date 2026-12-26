// F-SAT-NEURAL-V3 (experimental): os pesos `sat-bnns-v3` de tools/treino-bnns na F-SAT-NEURAL, de que ela depende. A interface do modelo é a com
// estado da v2, então SaturacaoBNNS::versao() continua 2; quem diz quais pesos são é o metadata.json de cada .mlmodelc (`pesos`, `variante` e
// `perfil`, gravados pelo exportador). O processamento é o de render/flags/sat_neural.cpp, sem desvio nenhum.
#pragma once

#include <string_view>

#include "render/flags/flags.hpp"
#include "terceiros/nlohmann/json.hpp"

namespace remix::flags {

inline constexpr std::string_view F_SAT_NEURAL_V3 = "F-SAT-NEURAL-V3";
inline constexpr std::string_view PESOS_DA_SATURACAO_V3 = "sat-bnns-v3";

// Confere a dependência e o pacote de "pesos_saturacao" antes de qualquer modelo abrir. Sem a F-SAT-NEURAL, sem os pesos ou com um pacote que não
// tem os três perfis da mesma variante da v3, a flag sai das efetivas com o motivo. E os pesos da v3 não soam sem a flag dela: se ela não vale e
// a pasta tem algum, a F-SAT-NEURAL também sai.
void conferirSaturacaoV3(FlagsDoRender &flags, const nlohmann::json &opcoes);

void registrar_sat_neural_v3(Catalogo &catalogo);

}  // namespace remix::flags
