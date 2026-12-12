#include "diagnostico/registro.hpp"
#include "sintese/instrumentos.hpp"
#include "sintese/sintese.hpp"

namespace remix::diagnostico {

void registrar_sintese(Registro &r) {
    // {"estilo": "house"|"funk"|"rock", "som": "kick"|"clap"|"hat"|"perc"} -> áudio mono float32
    r["sintese_kit"] = [](Contexto &c) {
        const auto kit = sintese::kit_sintetizado(c.parametros.at("estilo").get<std::string>());
        const auto som = c.parametros.at("som").get<std::string>();
        const Audio *escolhido = som == "kick" ? &kit.kick : som == "clap" ? &kit.clap : som == "hat" ? &kit.hat : &kit.perc;
        c.audio_saida = std::make_unique<Audio>(*escolhido);
    };
    r["sintese_808"] = [](Contexto &c) {  // {"midi", "n", "seco", "desvio_semitons"? (F-AFINACAO-REFERENCIA, 36.15)}
        c.audio_saida = std::make_unique<Audio>(sintese::nota_808(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                  sintese::SR, c.parametros.value("seco", false),
                                                                  c.parametros.value("desvio_semitons", 0.0)));
    };
    r["sintese_baixo"] = [](Contexto &c) {  // {"midi", "n", "desvio_semitons"?}
        c.audio_saida = std::make_unique<Audio>(sintese::nota_de_baixo(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                       sintese::SR, c.parametros.value("desvio_semitons", 0.0)));
    };
    r["sintese_baixo_eletrico"] = [](Contexto &c) {
        c.audio_saida = std::make_unique<Audio>(sintese::nota_baixo_eletrico(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                             sintese::SR, c.parametros.value("desvio_semitons", 0.0)));
    };
    r["sintese_sirene"] = [](Contexto &c) {  // {"n", "tempo_s"}
        c.audio_saida = std::make_unique<Audio>(sintese::sirene(c.parametros.at("n").get<std::int64_t>(), c.parametros.at("tempo_s").get<double>()));
    };
    r["sintese_ruido_branco"] = [](Contexto &c) {  // {"n", "semente"}
        c.audio_saida = std::make_unique<Audio>(sintese::ruido_branco(c.parametros.at("n").get<std::int64_t>(), c.parametros.value("semente", 7)));
    };
}

// Tarefa 14.4: remixer/instrumentos.py. Substitui o registro fraco de registro.cpp.
void registrar_instrumentos(Registro &r) {
    // {"instrumento": "supersaw"|"pluck"|"piano"|"orgao", "notas": [midi, ...], "n"} -> áudio estéreo float32
    r["sintese_tocar"] = [](Contexto &c) {
        c.audio_saida = std::make_unique<Audio>(sintese::tocar(c.parametros.at("instrumento").get<std::string>(),
                                                               c.parametros.at("notas").get<std::vector<double>>(),
                                                               c.parametros.at("n").get<std::int64_t>()));
    };
    r["sintese_slap"] = [](Contexto &c) {  // {"midi", "n", "desvio_semitons"? (F-AFINACAO-REFERENCIA, 36.15)} -> áudio mono float32
        c.audio_saida = std::make_unique<Audio>(sintese::nota_slap(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                   sintese::SR, c.parametros.value("desvio_semitons", 0.0)));
    };
    r["sintese_caixa_de_rolo"] = [](Contexto &c) {  // {"pitch_semitons"} -> áudio mono float32
        c.audio_saida = std::make_unique<Audio>(sintese::caixa_de_rolo(sintese::SR, c.parametros.value("pitch_semitons", 0.0)));
    };
    r["sintese_impacto"] = [](Contexto &c) {  // {"n"} -> áudio estéreo float32
        c.audio_saida = std::make_unique<Audio>(sintese::impacto(c.parametros.at("n").get<std::int64_t>()));
    };
    // Paleta 2 (F-PALETA-2): {"instrumento": "pad"|"stab"|"lead"|"acid"|"sino"|"guitarra", "notas", "n", "anterior"?, "acento"?} -> estéreo
    r["sintese_tocar_paleta_2"] = [](Contexto &c) {
        c.audio_saida = std::make_unique<Audio>(sintese::tocar_paleta_2(
            c.parametros.at("instrumento").get<std::string>(), c.parametros.at("notas").get<std::vector<double>>(),
            c.parametros.at("n").get<std::int64_t>(), sintese::SR, c.parametros.value("anterior", -1.0), c.parametros.value("acento", true)));
    };
    r["sintese_reese"] = [](Contexto &c) {  // {"midi", "n", "desvio_semitons"?} -> áudio mono float32
        c.audio_saida = std::make_unique<Audio>(sintese::nota_reese(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                    sintese::SR, c.parametros.value("desvio_semitons", 0.0)));
    };
}

}  // namespace remix::diagnostico
