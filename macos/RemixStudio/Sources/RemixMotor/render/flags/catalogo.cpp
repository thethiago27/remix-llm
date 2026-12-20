// O catálogo das flags do motor (tarefa 33.1). O registro é explícito, como o do diagnóstico (diagnostico/registro.cpp), porque
// inicializadores estáticos de bibliotecas estáticas podem ser descartados pelo linker. Uma flag nova é um arquivo render/flags/<flag>.cpp
// com os desvios e um `void registrar_<flag>(Catalogo &)`, a declaração dele aqui e uma linha na lista abaixo. O catálogo nasceu vazio
// (33.1); a primeira flag é a F-GRAVE-DUCK (tarefa 34.1).
#include <string>

#include "render/flags/flags.hpp"

namespace remix::flags {

void registrar_grave_duck(Catalogo &catalogo);  // render/flags/grave_duck.cpp (tarefa 34.1)
void registrar_grave_sat(Catalogo &catalogo);   // render/flags/grave_sat.cpp (tarefa 34.4)
void registrar_master_dinamico(Catalogo &catalogo);  // render/flags/master_dinamico.cpp (tarefa 34.6)
void registrar_voz_por_secao(Catalogo &catalogo);    // render/flags/voz_por_secao.cpp (tarefa 34.8)
void registrar_fx_sem_sub(Catalogo &catalogo);       // render/flags/fx_sem_sub.cpp (tarefa 34.10)
void registrar_breque_com_cauda(Catalogo &catalogo); // render/flags/breque_com_cauda.cpp (tarefa 34.12)
void registrar_swing_vocal(Catalogo &catalogo);      // render/flags/swing_vocal.cpp (tarefa 36.7)
void registrar_chops_limite(Catalogo &catalogo);     // render/flags/chops_limite.cpp (tarefa 36.5)
void registrar_esticar_opcoes(Catalogo &catalogo);   // render/flags/esticar_opcoes.cpp (tarefa 36.3)
void registrar_esticar_continuo(Catalogo &catalogo); // render/flags/esticar_continuo.cpp (tarefa 36.1)
void registrar_baixo_robusto(Catalogo &catalogo);    // render/flags/baixo_robusto.cpp (tarefa 36.11)
void registrar_tom_confianca(Catalogo &catalogo);    // render/flags/tom_confianca.cpp (tarefa 36.13)
void registrar_grade_local(Catalogo &catalogo);      // render/flags/grade_local.cpp (tarefa 36.9)
void registrar_afinacao_referencia(Catalogo &catalogo);  // render/flags/afinacao_referencia.cpp (tarefa 36.15)
void registrar_paleta_2(Catalogo &catalogo);             // render/flags/paleta_2.cpp (tarefa 46.8)
void registrar_groove_simbolico(Catalogo &catalogo);     // render/flags/groove_simbolico.cpp (tarefa 47.1)
void registrar_harmonia_viterbi(Catalogo &catalogo);     // render/flags/harmonia_viterbi.cpp (tarefa 47.4)
void registrar_master_estudio(Catalogo &catalogo);       // render/flags/master_estudio.cpp
void registrar_voz_estudio(Catalogo &catalogo);          // render/flags/voz_estudio.cpp
void registrar_smart_tempo(Catalogo &catalogo);          // render/flags/smart_tempo.cpp
void registrar_grade_neural(Catalogo &catalogo);         // render/flags/grade_neural.cpp (tarefa 47.8)
void registrar_sat_neural(Catalogo &catalogo);           // render/flags/sat_neural.cpp (tarefa 47.9)
void registrar_voz_micro_quant(Catalogo &catalogo);      // render/flags/voz_micro_quant.cpp (Frente 2)
void registrar_chops_pitch_neural(Catalogo &catalogo);   // render/flags/chops_pitch_neural.cpp (Frente 2)
void registrar_bateria_pecas(Catalogo &catalogo);        // render/flags/bateria_pecas.cpp (Frente 3)
void registrar_reverb_estudio(Catalogo &catalogo);       // render/flags/reverb_estudio.cpp (MADSP FDN)
void registrar_comp_estudio(Catalogo &catalogo);         // render/flags/comp_estudio.cpp (MADSP Opto/VCA/FET)
void registrar_sons_do_catalogo(Catalogo &catalogo);     // render/flags/sons_do_catalogo.cpp (Catálogo de Sons, ABI 9)

namespace {

std::string nome(EstadoDaFlag estado) {
    switch (estado) {
    case EstadoDaFlag::experimental: return "experimental";
    case EstadoDaFlag::aprovada: return "aprovada";
    case EstadoDaFlag::padraoDoV2: return "padrao_do_v2";
    }
    return "experimental";
}

}  // namespace

const Catalogo &catalogo() {
    static const Catalogo tabela = [] {
        Catalogo registradas;
        registrar_grave_duck(registradas);
        registrar_grave_sat(registradas);
        registrar_master_dinamico(registradas);
        registrar_voz_por_secao(registradas);
        registrar_fx_sem_sub(registradas);
        registrar_breque_com_cauda(registradas);
        registrar_swing_vocal(registradas);
        registrar_chops_limite(registradas);
        registrar_esticar_opcoes(registradas);
        registrar_esticar_continuo(registradas);
        registrar_baixo_robusto(registradas);
        registrar_tom_confianca(registradas);
        registrar_grade_local(registradas);
        registrar_afinacao_referencia(registradas);
        registrar_paleta_2(registradas);
        registrar_groove_simbolico(registradas);
        registrar_harmonia_viterbi(registradas);
        registrar_master_estudio(registradas);
        registrar_voz_estudio(registradas);
        registrar_smart_tempo(registradas);
        registrar_grade_neural(registradas);
        registrar_sat_neural(registradas);
        registrar_voz_micro_quant(registradas);
        registrar_chops_pitch_neural(registradas);
        registrar_bateria_pecas(registradas);
        registrar_reverb_estudio(registradas);
        registrar_comp_estudio(registradas);
        registrar_sons_do_catalogo(registradas);
        return registradas;
    }();
    return tabela;
}

nlohmann::json paraJSON(const Catalogo &catalogo) {
    nlohmann::json lista = nlohmann::json::array();
    for (const auto &flag : catalogo) {
        // os campos das seções e os da raiz numa lista só: os nomes são o que os dois catálogos (o do motor e o do Swift) comparam
        std::vector<std::string> campos = flag.camposDoPlano;
        campos.insert(campos.end(), flag.camposDaRaiz.begin(), flag.camposDaRaiz.end());
        lista.push_back({{"id", flag.id}, {"sintomas", flag.sintomas}, {"buses", flag.buses}, {"altera_analise", flag.alteraAnalise},
                         {"estado", nome(flag.estado)}, {"campos", campos}});
    }
    return nlohmann::json{{"flags", std::move(lista)}};
}

}  // namespace remix::flags
