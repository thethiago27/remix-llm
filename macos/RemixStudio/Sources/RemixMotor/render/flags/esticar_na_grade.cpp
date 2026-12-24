// F-ESTICAR-NA-GRADE: o registro da flag. O efeito está em render/renderizador.cpp e em render/time_stretch.cpp.
#include "render/flags/esticar_na_grade.hpp"

#include <string>

namespace remix::flags {

void registrar_esticar_na_grade(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_ESTICAR_NA_GRADE);
    flag.sintomas = {1};
    // os da F-ESTICAR-CONTINUO, pelas regiões contínuas, e os da F-SONS-DO-CATALOGO, pelos loops
    flag.buses = {"vocal", "bateria", "harmonia", "chops", "baixo", "sintes", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
