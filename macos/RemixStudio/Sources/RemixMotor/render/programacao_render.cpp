// Os vocal chops (sílabas da voz original) e o tratamento dos loops harmônicos do render.
#include <algorithm>
#include <cmath>
#include <memory>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "efeitos/efeitos.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/programacao.hpp"
#include "render/renderizador_interno.hpp"

namespace remix {
namespace {

struct Batida {
    int compasso;
    int passo;
    char simbolo;
};

std::vector<Batida> batidasDoPadrao(const std::string &padrao, int compassos) {
    std::vector<Batida> batidas;
    for (int k = 0; k < compassos; ++k) {
        const auto p = padraoDoCompasso(padrao, k);
        for (std::size_t i = 0; i < p.size(); ++i) {
            if (p[i] != '.') batidas.push_back({k, static_cast<int>(i), p[i]});
        }
    }
    return batidas;
}

}  // namespace

void Renderizador::programarChops(const SecaoDoPlano &secao, int inicio, Audio &bus, double limiteSemitons, bool todasAsCandidatas,
                                  bool comFlags, bool semVolume) {
    const Chops &chops = *secao.chops;
    const Escala *escala = comFlags && opcoes_.escalaComFlags ? &*opcoes_.escalaComFlags : nullptr;
    const double desvio = comFlags ? opcoes_.desvioDaAfinacao.value_or(0.0) : 0.0;  // F-AFINACAO-REFERENCIA (tarefa 36.15)
    const Secao *fonte = analise_.secao(chops.fonte.empty() ? secao.fonte : chops.fonte);
    if (!fonte) throw ErroDeEntrada("render: seção-fonte dos chops inexistente.");
    BancoDeSilabas &banco = (comFlags && silabasComFlags_) ? *silabasComFlags_ : silabas_;
    const auto silabas = banco.silabas(*fonte);
    if (silabas.empty()) return;
    const int base = banco.notaBase(silabas);  // a nota base vem sempre das 5 melhores sílabas
    // F-CHOPS-LIMITE (tarefa 36.5): com `todasAsCandidatas`, cada chop escolhe entre todas as sílabas da seção, para pegar a mais próxima do
    // alvo e afinar o mínimo possível; sem a flag, só entre as 5 melhores, como sempre.
    const std::vector<Silaba> &paraEscolher = todasAsCandidatas ? banco.candidatas(*fonte) : silabas;
    const auto batidas = batidasDoPadrao(chops.padrao, secao.compassos);
    for (std::size_t n = 0; n < batidas.size(); ++n) {
        const auto [k, i, simbolo] = batidas[n];
        const std::int64_t a = grade_.passo(inicio + k, i);
        const std::int64_t proxima = n + 1 < batidas.size() ? grade_.passo(inicio + batidas[n + 1].compasso, batidas[n + 1].passo)
                                                            : grade_.amostra(inicio + secao.compassos);
        const std::int64_t duracao = duracaoMaximaDoChop(grade_, inicio + k, i, proxima);  // no máximo uma colcheia
        const int alvo = banco.alvo(base, chops.graus[n % chops.graus.size()], escala);
        const Silaba &silaba = escolherSilabaPorZona(paraEscolher, alvo, plano_.transporSemitons);  // zona de tecla: afina o mínimo possível
        const double velocidade = velocidadeDoSimbolo(simbolo) * (semVolume ? 1.0 : chops.volume);
        somar(bus, a, banco.tocar(silaba, alvo, static_cast<std::int64_t>(static_cast<double>(duracao) * 0.95), plano_.transporSemitons,
                                  limiteSemitons, desvio),
              velocidade);
    }
}

Audio Renderizador::tratarLoopsHarmonicos(const Audio &bus, Audio *semSubNoMolhado, const flags::ReverbDoPlano *reverbEstudio) const {
    constexpr float GANHO = 0.45f, SALA = 0.85f, MOLHADO = 0.3f, CORTE_HZ = 150.0f;
    efeitos::CadeiaOffline cadeia;
    cadeia.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(CORTE_HZ));
    double ganhoDoSeco = 1.0;  // o quanto do seco atravessa o reverb (F-FX-SEM-SUB)
    if (reverbEstudio) {
        auto reverb = std::make_unique<efeitos::ReverbFDN>(flags::parametrosReverbSintes(*reverbEstudio, SALA, MOLHADO));
        ganhoDoSeco = static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    } else {
        auto reverb = std::make_unique<efeitos::Reverb>(SALA, 0.5f, MOLHADO, 0.9f, 1.0f);
        ganhoDoSeco = static_cast<double>(reverb->ganho_seco());
        cadeia.adicionar(std::move(reverb));
    }
    Audio tratado = cadeia.processar(bus);
    if (semSubNoMolhado) {
        efeitos::FiltroPassaAlta filtro(CORTE_HZ);
        *semSubNoMolhado = tratado;
        flags::tirarOSubDoMolhado(*semSubNoMolhado, efeitos::processar_efeito(bus, filtro), ganhoDoSeco, calibraveis::FX_SEM_SUB_CROSSOVER_HZ,
                                  SR_MIX);
        multiplicarPorEscalar(*semSubNoMolhado, GANHO);
    }
    multiplicarPorEscalar(tratado, GANHO);
    verificarCancelamento();
    return tratado;
}

}  // namespace remix
