#include "comum/calibraveis.hpp"
#include "diagnostico/registro.hpp"

namespace remix::diagnostico {

void registrar_calibraveis(Registro &r) {
    // Os números calibráveis que o motor usa de verdade (comum/calibraveis.hpp), por id de `limiares.json`. {} -> {"L-...": valor}
    r["limiares_do_motor"] = [](Contexto &c) {
        namespace k = remix::calibraveis;
        c.saida = {{"L-VOZ-PAUSA-DB", k::LIMIAR_DA_VOZ_DB},
                   {"L-VOZ-PAUSA-MIN-S", k::PAUSA_MINIMA_S},
                   {"L-PRESENCA-DE-HZ", k::PRESENCA_DE_HZ},
                   {"L-PRESENCA-ATE-HZ", k::PRESENCA_ATE_HZ},
                   {"L-CHOQUE-RMS-MIN", k::RMS_MINIMO_DO_CHOQUE},
                   {"L-EMENDA-VOZ-QUIETA-DB", k::VOZ_QUIETA_DB},
                   {"L-LIMITER-FAIXA-ATIVA-DB", k::FAIXA_ATIVA_LIMITER_DB},
                   {"L-GRAVE-FAIXA-ATIVA-DB", k::FAIXA_ATIVA_GRAVE_DB},
                   {"L-GRAVE-CORTE-HZ", k::CORTE_DO_GRAVE_HZ},
                   {"L-GRAVE-DUCK-PROFUNDIDADE", k::GRAVE_DUCK_PROFUNDIDADE},
                   {"L-GRAVE-DUCK-RECUPERACAO-S", k::GRAVE_DUCK_RECUPERACAO_S},
                   {"L-GRAVE-SAT-CROSSOVER-HZ", k::GRAVE_SAT_CROSSOVER_HZ},
                   {"L-MASTER-DINAMICO-REDUCAO-MAX-DB", k::MASTER_DINAMICO_REDUCAO_MAX_DB},
                   {"L-MASTER-DINAMICO-LUFS-FUNK", k::MASTER_DINAMICO_LUFS_FUNK}};
    };
}

}  // namespace remix::diagnostico
