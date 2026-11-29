// Primitivas de diagnóstico da separação (tarefa 25.2).
#include "diagnostico/registro.hpp"
#include "separacao/separacao.hpp"

namespace remix::diagnostico {

void registrar_separacao(Registro &r) {
    // Quantos segmentos a separação usa para `amostras` quando pede `segmentos`.
    r["separacao_segmentos_efetivos"] = [](Contexto &c) {
        const auto amostras = c.parametros.at("amostras").get<int64_t>();
        const auto pedidos = c.parametros.at("segmentos").get<int>();
        c.saida = {{"segmentos", separacao::segmentosEfetivos(amostras, pedidos)}};
    };
}

}  // namespace remix::diagnostico
