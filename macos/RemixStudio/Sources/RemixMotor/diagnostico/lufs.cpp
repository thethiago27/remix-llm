#include "diagnostico/registro.hpp"
#include "metricas/lufs.hpp"

namespace remix::diagnostico {

void registrar_lufs(Registro &r) {
    // O áudio de entrada é o `entrada` (1 a 5 canais). {} -> {"lufs": número ou null (o -inf do Python)}
    r["lufs"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("lufs: falta o áudio de entrada.");
        const auto valor = lufs_integrado(*c.entrada);
        c.saida["lufs"] = valor ? nlohmann::json(*valor) : nlohmann::json(nullptr);
    };
    // Coeficientes do filtro K (para conferir contra o IIRfilter do pyloudnorm): {"taxa"} -> {"high_shelf": {b, a}, "high_pass": {b, a}}
    r["lufs_filtro_k"] = [](Contexto &c) {
        const double taxa = c.parametros.at("taxa").get<double>();
        const auto hs = iir_high_shelf(4.0, 1.0 / std::sqrt(2.0), 1500.0, taxa);
        const auto hp = iir_high_pass(0.0, 0.5, 38.0, taxa);
        c.saida["high_shelf"] = {{"b", hs.b}, {"a", hs.a}};
        c.saida["high_pass"] = {{"b", hp.b}, {"a", hp.a}};
    };
}

}  // namespace remix::diagnostico
