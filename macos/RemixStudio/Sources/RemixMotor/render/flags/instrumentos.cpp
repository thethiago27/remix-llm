#include "render/flags/instrumentos.hpp"

#include <string>

namespace remix::flags {

std::optional<BusDoInstrumento> busDoInstrumento(std::string_view tipo) {
    if (tipo == "baixo") return BusDoInstrumento::baixo;
    if (tipo == "teclas" || tipo == "pad") return BusDoInstrumento::sintes;
    if (tipo == "bateria") return BusDoInstrumento::bateria;
    return std::nullopt;
}

void registrar_instrumentos(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_INSTRUMENTOS);
    flag.sintomas = {2, 5};
    flag.buses = {"bateria", "baixo", "sintes", "master"};
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde o começo, por decisão do usuário (26/12/2026): o app sempre a liga
    flag.camposDoPlano = {"instrumentos"};
    flag.camposDaRaiz = {"memento"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
