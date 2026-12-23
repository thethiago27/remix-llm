// F-BREQUE-COM-CAUDA (tarefa 34.12): o registro da flag, a leitura de `secoes[].breque` e a cauda do breque.
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/reverb_estudio.hpp"

#include <algorithm>
#include <string>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "efeitos/efeitos.hpp"
#include "render/flags/fx_sem_sub.hpp"

namespace remix::flags {
namespace {

// O reverb da cauda: uma sala grande e o molhado de L-BREQUE-CAUDA-MOLHADO, sem o seco.
constexpr float SALA_DA_CAUDA = 0.8f;
constexpr float AMORTECIMENTO_DA_CAUDA = 0.5f;
constexpr double RAMPA_DA_CAUDA_S = 0.005;  // a mesma rampa de 5 ms do silêncio do breque

BrequeDaSecao lerBrequeDaSecao(const nlohmann::json &breque, const nlohmann::json &secao, const std::string &caminho) {
    if (!breque.is_object()) throw ErroDeEntrada("Plano: " + caminho + " precisa ser um objeto com 'tempos' e 'cauda'.");
    for (auto it = breque.begin(); it != breque.end(); ++it) {
        if (it.key() != "tempos" && it.key() != "cauda") {
            throw ErroDeEntrada("Plano: " + caminho + " só aceita 'tempos' e 'cauda' (recebi '" + it.key() + "').");
        }
    }
    BrequeDaSecao lido;
    if (const auto tempos = breque.find("tempos"); tempos != breque.end() && !tempos->is_null()) {
        const bool valido = tempos->is_number_integer() && (*tempos == 1 || *tempos == 2 || *tempos == 4);
        if (!valido) throw ErroDeEntrada("Plano: " + caminho + ".tempos aceita 1, 2 ou 4.");
        lido.tempos = tempos->get<int>();
    }
    if (const auto cauda = breque.find("cauda"); cauda != breque.end() && !cauda->is_null()) {
        if (!cauda->is_boolean()) throw ErroDeEntrada("Plano: " + caminho + ".cauda precisa ser true ou false.");
        lido.cauda = cauda->get<bool>();
    }
    if (const auto fx = secao.find("fx"); fx != secao.end() && fx->is_array() &&
        std::ranges::any_of(*fx, [](const nlohmann::json &e) { return e == "pausa_antes_do_drop"; })) {
        throw ErroDeEntrada("Plano: " + caminho + " e pausa_antes_do_drop na mesma seção; use um só.");
    }
    // a parada de fita da paleta 2 (F-PALETA-2, tarefa 46.8) também age no último tempo da seção
    if (const auto fx = secao.find("fx"); fx != secao.end() && fx->is_array() &&
        std::ranges::any_of(*fx, [](const nlohmann::json &e) { return e == "parada_de_fita"; })) {
        throw ErroDeEntrada("Plano: " + caminho + " e parada_de_fita na mesma seção; use um só.");
    }
    return lido;
}

}  // namespace

std::vector<std::optional<BrequeDaSecao>> lerBreque(const nlohmann::json &plano) {
    std::vector<std::optional<BrequeDaSecao>> lidos;
    const auto secoes = plano.find("secoes");
    if (secoes == plano.end() || !secoes->is_array()) return lidos;
    for (std::size_t i = 0; i < secoes->size(); ++i) {
        const auto &secao = (*secoes)[i];
        const auto breque = secao.is_object() ? secao.find("breque") : secao.end();
        if (!secao.is_object() || breque == secao.end() || breque->is_null()) {
            lidos.emplace_back(std::nullopt);
            continue;
        }
        lidos.emplace_back(lerBrequeDaSecao(*breque, secao, "secoes[" + std::to_string(i) + "].breque"));
    }
    return lidos;
}

std::vector<std::optional<BrequeDoRender>> brequesDoRender(const Plano &plano, const std::vector<std::optional<BrequeDaSecao>> &campo) {
    std::vector<std::optional<BrequeDoRender>> breques;
    for (std::size_t i = 0; i < plano.secoes.size(); ++i) {
        if (i < campo.size() && campo[i]) {
            breques.emplace_back(BrequeDoRender{campo[i]->tempos, campo[i]->cauda, false});
        } else if (std::ranges::find(plano.secoes[i].fx, Efeito::pausaAntesDoDrop) != plano.secoes[i].fx.end()) {
            breques.emplace_back(BrequeDoRender{1, true, true});
        } else {
            breques.emplace_back(std::nullopt);
        }
    }
    return breques;
}

Audio caudaDoBreque(const Audio &musica, std::int64_t corte, std::int64_t fim, std::int64_t tempo, int sr,
                    const ReverbDoPlano *reverbEstudio) {
    const std::int64_t de = std::clamp<std::int64_t>(corte - tempo, 0, musica.amostras);
    corte = std::clamp<std::int64_t>(corte, de, musica.amostras);
    fim = std::max(fim, corte);
    Audio entrada(2, fim - de, sr);
    for (std::int32_t c = 0; c < 2; ++c) {
        const float *origem = musica.canal(std::min<std::int32_t>(c, musica.canais - 1));
        std::copy(origem + de, origem + corte, entrada.canal(c));
    }
    Audio molhado;
    if (reverbEstudio) {
        efeitos::ReverbFDN reverb(parametrosReverbBreque(*reverbEstudio, static_cast<float>(calibraveis::BREQUE_CAUDA_MOLHADO)));
        molhado = efeitos::processar_efeito(entrada, reverb);
    } else {
        efeitos::Reverb reverb(SALA_DA_CAUDA, AMORTECIMENTO_DA_CAUDA, static_cast<float>(calibraveis::BREQUE_CAUDA_MOLHADO), 0.0f, 1.0f);
        molhado = efeitos::processar_efeito(entrada, reverb);
    }
    tirarOSub(molhado, calibraveis::BREQUE_CAUDA_CORTE_HZ, sr);
    const std::int64_t n = fim - corte;
    Audio cauda(2, n, sr);
    const auto rampa = std::min<std::int64_t>(static_cast<std::int64_t>(RAMPA_DA_CAUDA_S * sr), n / 2);
    for (std::int32_t c = 0; c < 2; ++c) {
        const float *x = molhado.canal(c) + (corte - de);
        float *y = cauda.canal(c);
        for (std::int64_t i = 0; i < n; ++i) {
            double ganho = 1.0;
            if (i < rampa) ganho = static_cast<double>(i) / static_cast<double>(rampa);
            if (n - 1 - i < rampa) ganho = std::min(ganho, static_cast<double>(n - 1 - i) / static_cast<double>(rampa));
            y[i] = static_cast<float>(static_cast<double>(x[i]) * ganho);
        }
    }
    return cauda;
}

void registrar_breque_com_cauda(Catalogo &catalogo) {
    DefinicaoDeFlag flag;
    flag.id = std::string(F_BREQUE_COM_CAUDA);
    flag.estado = EstadoDaFlag::padraoDoV2;  // fixa desde 22/12/2026: o app sempre a liga
    flag.sintomas = {5};
    flag.buses = {"fx", "vocal", "master"};
    flag.camposDoPlano = {"breque"};
    catalogo.push_back(std::move(flag));
}

}  // namespace remix::flags
