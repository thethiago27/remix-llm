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
                   {"L-MASTER-DINAMICO-LUFS-FUNK", k::MASTER_DINAMICO_LUFS_FUNK},
                   {"L-VOZ-POR-SECAO-ALVO-FUNK-LU", k::VOZ_POR_SECAO_ALVO_FUNK_LU},
                   {"L-VOZ-POR-SECAO-ALVO-HOUSE-LU", k::VOZ_POR_SECAO_ALVO_HOUSE_LU},
                   {"L-VOZ-DESMASCARAR-DB", k::VOZ_DESMASCARAR_DB},
                   {"L-VOZ-POR-SECAO-DESVIO-MAX-DB", k::VOZ_POR_SECAO_DESVIO_MAX_DB},
                   {"L-FX-SEM-SUB-CROSSOVER-HZ", k::FX_SEM_SUB_CROSSOVER_HZ},
                   {"L-BREQUE-CAUDA-CORTE-HZ", k::BREQUE_CAUDA_CORTE_HZ},
                   {"L-BREQUE-CAUDA-MOLHADO", k::BREQUE_CAUDA_MOLHADO},
                   {"L-SWING-VOCAL-FRACAO", k::SWING_VOCAL_FRACAO},
                   {"L-CHOPS-LIMITE-SEMITONS", k::CHOPS_LIMITE_SEMITONS},
                   {"L-ESTICAR-OPCOES-MOTOR-R2", k::ESTICAR_OPCOES_MOTOR_R2},
                   {"L-BAIXO-CONFIANCA-MIN", k::BAIXO_CONFIANCA_MIN},
                   {"L-TOM-MARGEM", k::TOM_MARGEM},
                   {"L-GRADE-LOCAL-CONTRASTE-MIN", k::GRADE_LOCAL_CONTRASTE_MIN},
                   {"L-AFINACAO-REFERENCIA-CENTS", k::AFINACAO_REFERENCIA_CENTS},
                   {"L-VOZ-QUANT-MAX-MS", k::VOZ_QUANT_MAX_MS},
                   {"L-VOZ-QUANT-CAPTURA-MS", k::VOZ_QUANT_CAPTURA_MS},
                   {"L-VOZ-QUANT-FORCA", k::VOZ_QUANT_FORCA}};
    };
}

}  // namespace remix::diagnostico
