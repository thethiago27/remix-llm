// F-ESTICAR-CONTINUO (tarefa 36.1): o registro da flag. O efeito (a passada contínua por região) está em render/renderizador.cpp
// (Renderizador::regiaoContinua e compassosPorOrigem), porque é a montagem dos compassos esticados que muda, não um filtro de áudio à parte.
#include "render/flags/esticar_continuo.hpp"

#include <string>

namespace remix::flags {

void registrar_esticar_continuo(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_ESTICAR_CONTINUO);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {4};
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
