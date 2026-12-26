// `secoes[].volumes`: a leitura do campo e a aplicação por seção.
#include "render/flags/volumes.hpp"

#include <algorithm>
#include <cmath>
#include <string>

#include "comum/erros.hpp"
#include "render/flags/bateria_pecas.hpp"

namespace remix::flags {

std::vector<VolumesDaSecao> lerVolumesDoPlano(const nlohmann::json &plano) {
    std::vector<VolumesDaSecao> saida;
    if (!plano.is_object() || !plano.contains("secoes") || !plano.at("secoes").is_array()) return saida;
    const auto &secoes = plano.at("secoes");
    saida.resize(secoes.size());
    for (std::size_t i = 0; i < secoes.size(); ++i) {
        const auto &secao = secoes[i];
        if (!secao.is_object() || !secao.contains("volumes") || secao.at("volumes").is_null()) continue;
        const std::string prefixo = "secoes[" + std::to_string(i) + "].volumes";
        const auto &objeto = secao.at("volumes");
        if (!objeto.is_object()) throw ErroDeEntrada(prefixo + ": deve ser um objeto.");
        auto &lidos = saida[i];
        for (const auto &[chave, valor] : objeto.items()) {
            double *destino = nullptr;
            if (chave == "voz") destino = &lidos.voz;
            if (chave == "bateria") destino = &lidos.bateria;
            if (chave == "harmonia") destino = &lidos.harmonia;
            for (std::size_t p = 0; p < NOMES_PECAS_BATERIA.size(); ++p) {
                if (chave == NOMES_PECAS_BATERIA[p]) destino = &lidos.pecas[p];
            }
            if (!destino) throw ErroDeEntrada(prefixo + ": só aceita voz, bateria, harmonia, kick, snare, toms e cymbals.");
            const double numero = valor.is_number() ? valor.get<double>() : -1.0;
            if (!(numero >= 0.2 && numero <= 1.5)) throw ErroDeEntrada(prefixo + "." + chave + ": deve ser um número entre 0.2 e 1.5.");
            *destino = numero;
        }
    }
    return saida;
}

void aplicarVolumesPorSecao(Audio &bus, const Plano &plano, const Grade &grade, const std::vector<VolumesDaSecao> &volumes,
                            double VolumesDaSecao::*campo, int sr) {
    if (std::ranges::all_of(volumes, [&](const auto &v) { return v.*campo == 1.0; })) return;
    const auto rampa = static_cast<std::int64_t>(0.010 * sr);
    int inicio = 0;
    double anterior = 1.0;
    for (std::size_t s = 0; s < plano.secoes.size(); ++s) {
        const double volume = s < volumes.size() ? volumes[s].*campo : 1.0;
        if (s == 0) anterior = volume;
        const std::int64_t a = std::min(grade.amostra(inicio), bus.amostras);
        inicio += plano.secoes[s].compassos;
        const std::int64_t b = s + 1 == plano.secoes.size() ? bus.amostras : std::min(grade.amostra(inicio), bus.amostras);
        for (std::int32_t c = 0; c < bus.canais; ++c) {
            float *x = bus.canal(c);
            for (std::int64_t i = a; i < b; ++i) {
                const double t = std::min(1.0, static_cast<double>(i - a + 1) / static_cast<double>(rampa));
                x[i] *= static_cast<float>(anterior + (volume - anterior) * t);
            }
        }
        anterior = volume;
    }
}

}  // namespace remix::flags
