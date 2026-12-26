// F-SAT-NEURAL-V3: o registro da flag e a conferência do pacote `sat-bnns-v3`. O efeito está em render/flags/sat_neural.cpp.
#include "render/flags/sat_neural_v3.hpp"

#include <algorithm>
#include <array>
#include <filesystem>
#include <fstream>
#include <set>
#include <string>

#include "render/flags/sat_neural.hpp"

namespace remix::flags {
namespace {

using nlohmann::json;

constexpr std::array PERFIS{PerfilDeSaturacao::calor, PerfilDeSaturacao::fita, PerfilDeSaturacao::clube};

std::filesystem::path caminhoDoModelo(const std::filesystem::path &pasta, PerfilDeSaturacao perfil) {
    return pasta / (std::string(nome(perfil)) + ".mlmodelc");
}

// Um metadado que o exportador gravou no modelo; vazio sem ele (os pacotes v1 e v2 não têm nenhum).
std::string metadado(const std::filesystem::path &modelo, const char *chave) {
    std::ifstream arquivo(modelo / "metadata.json");
    const json lido = json::parse(arquivo, nullptr, false);
    if (!lido.is_array() || lido.empty() || !lido[0].is_object()) return {};
    const auto metadados = lido[0].find("userDefinedMetadata");
    if (metadados == lido[0].end() || !metadados->is_object()) return {};
    const auto valor = metadados->find(chave);
    return valor != metadados->end() && valor->is_string() ? valor->get<std::string>() : std::string();
}

// Por que a pasta não serve como `sat-bnns-v3`, sem ponto final; vazio quando serve.
std::string motivoDoPacote(const std::filesystem::path &pasta) {
    std::set<std::string> variantes;
    for (const auto perfil : PERFIS) {
        const std::string qual(nome(perfil));
        const auto modelo = caminhoDoModelo(pasta, perfil);
        std::error_code semErro;
        if (!std::filesystem::is_directory(modelo, semErro)) return "o pacote " + std::string(PESOS_DA_SATURACAO_V3) + " não tem o perfil " + qual;
        const std::string variante = metadado(modelo, "variante");
        if (metadado(modelo, "pesos") != PESOS_DA_SATURACAO_V3 || metadado(modelo, "perfil") != qual || variante.empty()) {
            return "o modelo " + qual + " não é da " + std::string(PESOS_DA_SATURACAO_V3);
        }
        variantes.insert(variante);
    }
    if (variantes.size() > 1) {
        return "o pacote " + std::string(PESOS_DA_SATURACAO_V3) + " mistura as variantes " + *variantes.begin() + " e " + *variantes.rbegin();
    }
    return {};
}

void desligar(FlagsDoRender &flags, std::string_view id, const std::string &motivo) {
    std::erase(flags.efetivas, std::string(id));
    flags.avisos.push_back("Flag " + std::string(id) + " ignorada: " + motivo + ".");
}

}  // namespace

void conferirSaturacaoV3(FlagsDoRender &flags, const json &opcoes) {
    const auto pesos = opcoes.find("pesos_saturacao");
    const bool temPasta = pesos != opcoes.end() && pesos->is_string();
    const std::filesystem::path pasta = temPasta ? pesos->get<std::string>() : std::string();
    if (flags.ligada(F_SAT_NEURAL_V3)) {
        const std::string motivo = !flags.ligada(F_SAT_NEURAL) ? "ela depende da " + std::string(F_SAT_NEURAL)
                                   : !temPasta ? "pesos " + std::string(PESOS_DA_SATURACAO_V3) + " não instalados"
                                               : motivoDoPacote(pasta);
        if (!motivo.empty()) desligar(flags, F_SAT_NEURAL_V3, motivo);
    }
    if (temPasta && flags.ligada(F_SAT_NEURAL) && !flags.ligada(F_SAT_NEURAL_V3) && std::ranges::any_of(PERFIS, [&](const auto perfil) {
            return metadado(caminhoDoModelo(pasta, perfil), "pesos") == PESOS_DA_SATURACAO_V3;
        })) {
        desligar(flags, F_SAT_NEURAL,
                 "os pesos são da " + std::string(PESOS_DA_SATURACAO_V3) + ", que só a " + std::string(F_SAT_NEURAL_V3) + " usa");
    }
}

void registrar_sat_neural_v3(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_SAT_NEURAL_V3);
    flag.sintomas = {3, 6};
    flag.buses = {"bateria", "baixo", "master"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
