// F-ESTICAR-OPCOES (tarefa 36.3): o registro da flag. O efeito (a segunda passada do esticamento no motor R2) está em
// render/renderizador.cpp e render/esticamento.cpp, porque é o motor do esticamento que muda, não um filtro de áudio à parte.
#include "render/flags/esticar_opcoes.hpp"

#include <string>

namespace remix::flags {

void registrar_esticar_opcoes(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_ESTICAR_OPCOES);
    flag.sintomas = {4};
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
