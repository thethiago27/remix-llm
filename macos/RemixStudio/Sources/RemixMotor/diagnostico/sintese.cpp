#include "diagnostico/registro.hpp"
#include "sintese/sintese.hpp"

namespace remix::diagnostico {

void registrar_sintese(Registro &r) {
    // {"estilo": "house"|"funk", "som": "kick"|"clap"|"hat"|"perc"} -> áudio mono float32
    r["sintese_kit"] = [](Contexto &c) {
        const auto kit = sintese::kit_sintetizado(c.parametros.at("estilo").get<std::string>());
        const auto som = c.parametros.at("som").get<std::string>();
        const Audio *escolhido = som == "kick" ? &kit.kick : som == "clap" ? &kit.clap : som == "hat" ? &kit.hat : &kit.perc;
        c.audio_saida = std::make_unique<Audio>(*escolhido);
    };
    r["sintese_808"] = [](Contexto &c) {  // {"midi", "n", "seco"}
        c.audio_saida = std::make_unique<Audio>(sintese::nota_808(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>(),
                                                                  sintese::SR, c.parametros.value("seco", false)));
    };
    r["sintese_baixo"] = [](Contexto &c) {  // {"midi", "n"}
        c.audio_saida = std::make_unique<Audio>(sintese::nota_de_baixo(c.parametros.at("midi").get<int>(), c.parametros.at("n").get<std::int64_t>()));
    };
    r["sintese_sirene"] = [](Contexto &c) {  // {"n", "tempo_s"}
        c.audio_saida = std::make_unique<Audio>(sintese::sirene(c.parametros.at("n").get<std::int64_t>(), c.parametros.at("tempo_s").get<double>()));
    };
    r["sintese_ruido_branco"] = [](Contexto &c) {  // {"n", "semente"}
        c.audio_saida = std::make_unique<Audio>(sintese::ruido_branco(c.parametros.at("n").get<std::int64_t>(), c.parametros.value("semente", 7)));
    };
}

}  // namespace remix::diagnostico
