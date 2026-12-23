// F-CHOPS-LIMITE (tarefa 36.5): o registro da flag. O efeito (o teto da transposição e a escolha entre todas as sílabas) está em
// render/programacao_render.cpp (Renderizador::programarChops) e em chops/chops.cpp (ajusteDeAfinacao), porque é parâmetro da programação dos
// chops, não um filtro de áudio à parte.
#include "render/flags/chops_limite.hpp"

#include <string>

namespace remix::flags {

void registrar_chops_limite(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_CHOPS_LIMITE);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {4, 2};
    flag.buses = {"chops", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
