// F-CHOPS-PITCH-NEURAL (Frente 2): validação do contorno `detalhes.f0_vocal` e registro da flag no catálogo.
#include "render/flags/chops_pitch_neural.hpp"

#include <cmath>
#include <string>

#include "comum/erros.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

const json *f0DosDetalhes(const json &detalhes) {
    const auto f0 = detalhes.find("f0_vocal");
    return (f0 == detalhes.end() || !f0->is_object()) ? nullptr : &*f0;
}

std::string motivo(const ContextoDasFlags &contexto) {
    if (auto sem = semOsDetalhes(contexto); !sem.empty()) return sem;
    if (!f0DosDetalhes(*contexto.detalhes)) return "pesos do modelo de pitch vocal não instalados";
    return {};
}

}  // namespace

F0VocalNeural lerF0VocalNeural(const json &detalhes) {
    const json *obj = f0DosDetalhes(detalhes);
    if (!obj) throw ErroDeEntrada("detalhes: 'f0_vocal' precisa ser o objeto com f0_hz e confianca.");

    F0VocalNeural saida;
    saida.modelo = obj->value("modelo", std::string());

    const auto taxa = obj->find("taxa_hz");
    if (taxa == obj->end() || !taxa->is_number() || taxa->is_boolean() || !std::isfinite(taxa->get<double>()) || !(taxa->get<double>() > 0.0)) {
        throw ErroDeEntrada("detalhes.f0_vocal.taxa_hz precisa ser um número positivo.");
    }
    saida.taxaHz = taxa->get<double>();

    const auto hop = obj->find("hop_amostras");
    if (hop == obj->end() || !hop->is_number_integer() || hop->get<int>() <= 0) {
        throw ErroDeEntrada("detalhes.f0_vocal.hop_amostras precisa ser um inteiro positivo.");
    }
    saida.hopAmostras = hop->get<int>();

    const auto f0s = obj->find("f0_hz");
    const auto confs = obj->find("confianca");
    if (f0s == obj->end() || !f0s->is_array() || f0s->empty() || confs == obj->end() || !confs->is_array() ||
        f0s->size() != confs->size()) {
        throw ErroDeEntrada("detalhes.f0_vocal.f0_hz e confianca precisam ser listas não vazias do mesmo tamanho.");
    }

    saida.f0Hz.reserve(f0s->size());
    saida.confianca.reserve(confs->size());
    for (std::size_t i = 0; i < f0s->size(); ++i) {
        const json &f = (*f0s)[i];
        const json &c = (*confs)[i];
        if (!f.is_number() || f.is_boolean() || !std::isfinite(f.get<double>()) || f.get<double>() < 0.0) {
            throw ErroDeEntrada("detalhes.f0_vocal.f0_hz precisa ter apenas números não negativos.");
        }
        if (!c.is_number() || c.is_boolean() || !std::isfinite(c.get<double>()) || c.get<double>() < 0.0 || c.get<double>() > 1.0) {
            throw ErroDeEntrada("detalhes.f0_vocal.confianca precisa ter apenas números de 0 a 1.");
        }
        saida.f0Hz.push_back(f.get<double>());
        saida.confianca.push_back(c.get<double>());
    }
    return saida;
}

void registrar_chops_pitch_neural(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_CHOPS_PITCH_NEURAL);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {2, 4};
    flag.buses = {"chops", "master"};
    flag.motivoParaIgnorar = motivo;
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
