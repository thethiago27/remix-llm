// F-GRAVE-DUCK (tarefa 34.1): o registro da flag, a leitura de `secoes[].grave` e os bombeados do baixo com a flag.
#include "render/flags/grave_duck.hpp"

#include <cmath>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "render/mix.hpp"

namespace remix::flags {
namespace {

// A profundidade e a recuperação de um bombeado; profundidade 0 é nenhum.
struct Bombeado {
    double profundidade = 0.0;
    double recuperacaoS = SIDECHAIN_RECUPERACAO_S;
};

GraveDaSecao lerGraveDaSecao(const nlohmann::json &grave, const std::string &caminho) {
    if (!grave.is_object()) throw ErroDeEntrada("Plano: " + caminho + " precisa ser um objeto com 'dono' e, se quiser, 'ducking'.");
    for (auto it = grave.begin(); it != grave.end(); ++it) {
        if (it.key() != "dono" && it.key() != "ducking") {
            throw ErroDeEntrada("Plano: " + caminho + " só aceita 'dono' e 'ducking' (recebi '" + it.key() + "').");
        }
    }
    GraveDaSecao lido;
    bool temDono = false;
    if (const auto dono = grave.find("dono"); dono != grave.end() && !dono->is_null()) {
        const std::string texto = dono->is_string() ? dono->get<std::string>() : std::string();
        if (texto == "kick") lido.dono = DonoDoGrave::kick;
        else if (texto == "808") lido.dono = DonoDoGrave::b808;
        else if (texto == "baixo") lido.dono = DonoDoGrave::baixo;
        else if (texto == "compartilhado") lido.dono = DonoDoGrave::compartilhado;
        else throw ErroDeEntrada("Plano: " + caminho + ".dono aceita kick, 808, baixo ou compartilhado.");
        temDono = lido.dono != DonoDoGrave::compartilhado;
    }
    if (const auto ducking = grave.find("ducking"); ducking != grave.end() && !ducking->is_null()) {
        const double valor = ducking->is_number() ? ducking->get<double>() : NAN;
        if (!(valor >= 0.0 && valor <= 1.0)) throw ErroDeEntrada("Plano: " + caminho + ".ducking precisa ser um número entre 0 e 1.");
        if (!temDono) throw ErroDeEntrada("Plano: " + caminho + ".ducking só vale com " + caminho + ".dono kick, 808 ou baixo.");
        lido.ducking = valor;
    }
    return lido;
}

// O bombeado de cada baixo numa seção com a flag. Sem `grave`, o 808 abaixa sob o kick em todo kit, e o baixo sintetizado segue como sem a
// flag; com dono compartilhado, a seção é a do render sem a flag (no funk, o 808 não abaixa).
std::pair<Bombeado, Bombeado> bombeadosDaSecao(const std::optional<GraveDaSecao> &grave, Kit kit) {
    const Bombeado baixoDeSempre{SIDECHAIN_PROFUNDIDADE, SIDECHAIN_RECUPERACAO_S};
    const Bombeado oitoDaFlag{calibraveis::GRAVE_DUCK_PROFUNDIDADE, calibraveis::GRAVE_DUCK_RECUPERACAO_S};
    if (!grave) return {baixoDeSempre, oitoDaFlag};
    switch (grave->dono) {
    case DonoDoGrave::compartilhado:
        return {baixoDeSempre, kit == Kit::funk ? Bombeado{0.0, SIDECHAIN_808_RECUPERACAO_S}
                                                : Bombeado{SIDECHAIN_808_PROFUNDIDADE, SIDECHAIN_808_RECUPERACAO_S}};
    case DonoDoGrave::kick:
        return {Bombeado{grave->ducking.value_or(SIDECHAIN_PROFUNDIDADE), SIDECHAIN_RECUPERACAO_S},
                Bombeado{grave->ducking.value_or(calibraveis::GRAVE_DUCK_PROFUNDIDADE), calibraveis::GRAVE_DUCK_RECUPERACAO_S}};
    case DonoDoGrave::b808:
    case DonoDoGrave::baixo:
        return {Bombeado{grave->ducking.value_or(0.0), SIDECHAIN_RECUPERACAO_S},
                Bombeado{grave->ducking.value_or(0.0), calibraveis::GRAVE_DUCK_RECUPERACAO_S}};
    }
    return {baixoDeSempre, oitoDaFlag};
}

}  // namespace

std::vector<std::optional<GraveDaSecao>> lerGrave(const nlohmann::json &plano) {
    std::vector<std::optional<GraveDaSecao>> lidos;
    const auto secoes = plano.find("secoes");
    if (secoes == plano.end() || !secoes->is_array()) return lidos;
    for (std::size_t i = 0; i < secoes->size(); ++i) {
        const auto &secao = (*secoes)[i];
        const auto grave = secao.is_object() ? secao.find("grave") : secao.end();
        if (!secao.is_object() || grave == secao.end() || grave->is_null()) {
            lidos.emplace_back(std::nullopt);
            continue;
        }
        lidos.emplace_back(lerGraveDaSecao(*grave, "secoes[" + std::to_string(i) + "].grave"));
    }
    return lidos;
}

EnvelopesDoGrave envelopesDoGrave(const Plano &plano, const std::vector<std::optional<GraveDaSecao>> &grave,
                                  const std::vector<std::vector<std::int64_t>> &kicksPorSecao, std::int64_t n, int sr) {
    EnvelopesDoGrave envelopes{std::vector<float>(static_cast<std::size_t>(n), 1.0f), std::vector<float>(static_cast<std::size_t>(n), 1.0f)};
    for (std::size_t s = 0; s < kicksPorSecao.size() && s < plano.secoes.size(); ++s) {
        const auto [baixo, oito] = bombeadosDaSecao(s < grave.size() ? grave[s] : std::nullopt, plano.kit);
        if (baixo.profundidade > 0.0) aplicarSidechain(envelopes.baixo, kicksPorSecao[s], sr, baixo.profundidade, baixo.recuperacaoS);
        if (oito.profundidade > 0.0) aplicarSidechain(envelopes.b808, kicksPorSecao[s], sr, oito.profundidade, oito.recuperacaoS);
    }
    return envelopes;
}

void registrar_grave_duck(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_GRAVE_DUCK);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {3};
    flag.buses = {"baixo", "master"};
    flag.camposDoPlano = {"grave"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
