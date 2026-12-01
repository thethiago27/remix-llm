// O catálogo das flags do perfil v2 (tarefa 33.1). O registro é explícito, como o do diagnóstico (diagnostico/registro.cpp), porque
// inicializadores estáticos de bibliotecas estáticas podem ser descartados pelo linker. Uma flag nova é um arquivo render/flags/<flag>.cpp
// com os desvios e um `void registrar_<flag>(Catalogo &)`, a declaração dele aqui e uma linha na lista abaixo. O catálogo começa vazio;
// a primeira flag é a F-GRAVE-DUCK (tarefa 34.1).
#include <string>

#include "render/flags/flags.hpp"

namespace remix::flags {

namespace {

std::string nome(EstadoDaFlag estado) {
    switch (estado) {
    case EstadoDaFlag::experimental: return "experimental";
    case EstadoDaFlag::aprovada: return "aprovada";
    case EstadoDaFlag::padraoDoV2: return "padrao_do_v2";
    }
    return "experimental";
}

}  // namespace

const Catalogo &catalogo() {
    static const Catalogo tabela = [] {
        Catalogo registradas;
        return registradas;
    }();
    return tabela;
}

nlohmann::json paraJSON(const Catalogo &catalogo) {
    nlohmann::json lista = nlohmann::json::array();
    for (const auto &flag : catalogo) {
        lista.push_back({{"id", flag.id}, {"sintomas", flag.sintomas}, {"buses", flag.buses}, {"altera_analise", flag.alteraAnalise},
                         {"estado", nome(flag.estado)}});
    }
    return nlohmann::json{{"flags", std::move(lista)}};
}

}  // namespace remix::flags
