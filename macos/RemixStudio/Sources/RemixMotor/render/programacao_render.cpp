// Partes programadas do render: bateria, rolo de caixa, baixo, camadas de sinte e chops, e o tratamento dos sintes.
#include <algorithm>
#include <cmath>
#include <memory>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "efeitos/efeitos.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/flags/groove_simbolico.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/programacao.hpp"
#include "render/renderizador_interno.hpp"
#include "sintese/instrumentos.hpp"

namespace remix {
namespace {

struct TratamentoDeSinte {
    double ganho, profundidade, sala, molhado, delay;  // delay: mistura do delay pontuado (0 = sem delay)
};

TratamentoDeSinte tratamentoDe(Instrumento instrumento) {
    switch (instrumento) {
        case Instrumento::supersaw: return {0.5, 0.75, 0.75, 0.22, 0.0};
        case Instrumento::pluck: return {0.8, 0.45, 0.5, 0.15, 0.25};
        case Instrumento::piano: return {0.9, 0.3, 0.4, 0.12, 0.0};
        case Instrumento::orgao: return {0.7, 0.45, 0.3, 0.08, 0.0};
        // paleta 2 (F-PALETA-2, tarefa 46.8): o pad bombeia e abre a sala; o stab e o sino levam o eco pontuado; o acid fica quase seco
        case Instrumento::pad: return {0.45, 0.8, 0.85, 0.3, 0.0};
        case Instrumento::stab: return {0.7, 0.5, 0.5, 0.15, 0.2};
        case Instrumento::lead: return {0.6, 0.4, 0.6, 0.18, 0.2};
        case Instrumento::acid: return {0.6, 0.35, 0.3, 0.08, 0.15};
        case Instrumento::sino: return {0.7, 0.3, 0.6, 0.2, 0.25};
        // Guitarra de ataque rápido: pouca sala e sem delay para preservar as palhetadas.
        case Instrumento::guitarra: return {0.62, 0.25, 0.18, 0.04, 0.0};
    }
    throw ErroDeEntrada("render: instrumento desconhecido.");
}

double ganhoDaBateria(int indice) {  // kick, clap, hat, perc
    constexpr double ganhos[4] = {1.0, 0.55, 0.4, 0.5};
    return ganhos[indice];
}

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

bool temEfeito(const SecaoDoPlano &secao, Efeito e) { return std::ranges::find(secao.fx, e) != secao.fx.end(); }

}  // namespace

std::vector<std::int64_t> Renderizador::programarBateria(const SecaoDoPlano &secao, int inicio, Audio &bus, int indiceDaSecao) {
    if (opcoes_.groove) return programarBateriaComGroove(secao, inicio, bus, indiceDaSecao);
    std::vector<std::int64_t> kicks;
    const Audio *sons[4] = {&kit_.kick, &kit_.clap, &kit_.hat, &kit_.perc};
    const std::string *padroesDaSecao[4] = {&secao.kick, &secao.clap, &secao.hat, &secao.perc};
    for (int k = 0; k < secao.compassos; ++k) {
        const bool virada = temEfeito(secao, Efeito::virada) && k == secao.compassos - 1;
        for (int nome = 0; nome < 4; ++nome) {
            std::string padrao(padraoDoCompasso(*padroesDaSecao[nome], k));
            if (virada && nome == 1) padrao = std::string(PASSOS_POR_COMPASSO, 'x');
            for (std::size_t i = 0; i < padrao.size(); ++i) {
                if (padrao[i] == '.') continue;
                double ganho = ganhoDaBateria(nome) * velocidadeDoSimbolo(padrao[i]);
                if (nome == 1 && virada) ganho *= 0.3 + 0.7 * static_cast<double>(i) / (PASSOS_POR_COMPASSO - 1);  // rufar crescendo
                const std::int64_t posicao = grade_.passo(inicio + k, static_cast<int>(i));
                somar(bus, posicao, *sons[nome], ganho);
                if (aereosProgramados_ && (nome == 2 || nome == 3)) somar(*aereosProgramados_, posicao, *sons[nome], ganho);  // hat e perc
                if (nome == 0) kicks.push_back(posicao);
            }
        }
        if (temEfeito(secao, Efeito::roloDeCaixa)) roloDeCaixa(k, secao.compassos, inicio, bus);
    }
    return kicks;
}

std::vector<std::int64_t> Renderizador::programarBateriaComGroove(const SecaoDoPlano &secao, int inicio, Audio &bus, int indiceDaSecao) {
    constexpr double GANHO_DA_CAIXA = 0.5;  // a caixa do rolo nos fills, entre o clap e o perc
    std::vector<std::int64_t> kicks;
    const Audio *sons[5] = {&kit_.kick, &kit_.clap, &kit_.hat, &kit_.perc, caixasDeRolo_.empty() ? nullptr : &caixasDeRolo_.front()};
    const std::string *padroesDaSecao[4] = {&secao.kick, &secao.clap, &secao.hat, &secao.perc};
    const auto indice = static_cast<std::size_t>(indiceDaSecao);
    const flags::GrooveDaSecao groove = opcoes_.groove->daSecao(indice);
    for (int k = 0; k < secao.compassos; ++k) {
        const bool virada = temEfeito(secao, Efeito::virada) && k == secao.compassos - 1;
        std::array<std::string, 4> padroes;
        for (int nome = 0; nome < 4; ++nome) padroes[static_cast<std::size_t>(nome)] = std::string(padraoDoCompasso(*padroesDaSecao[nome], k));
        if (virada) padroes[1] = std::string(PASSOS_POR_COMPASSO, 'x');
        const bool ocupado = flags::ultimoCompassoOcupado(secao, k, opcoes_.groove->temBreque(indice));
        for (const auto &golpe : flags::bateriaComGroove(padroes, secao, plano_.kit, k, groove, ocupado)) {
            const int peca = static_cast<int>(golpe.peca);
            if (sons[peca] == nullptr) continue;
            double ganho = (peca < 4 ? ganhoDaBateria(peca) : GANHO_DA_CAIXA) * velocidadeDoSimbolo(golpe.simbolo) * golpe.ganho;
            if (peca == 1 && virada) ganho *= 0.3 + 0.7 * static_cast<double>(golpe.passo) / (PASSOS_POR_COMPASSO - 1);  // rufar crescendo
            const std::int64_t posicao =
                std::max<std::int64_t>(0, grade_.passo(inicio + k, golpe.passo) + std::llround(golpe.atrasoS * SR_MIX));
            somar(bus, posicao, *sons[peca], ganho);
            if (aereosProgramados_ && (peca == 2 || peca == 3)) somar(*aereosProgramados_, posicao, *sons[peca], ganho);  // hat e perc
            if (peca == 0) kicks.push_back(posicao);
        }
        if (temEfeito(secao, Efeito::roloDeCaixa)) roloDeCaixa(k, secao.compassos, inicio, bus);
    }
    return kicks;
}

void Renderizador::roloDeCaixa(int compasso, int total, int inicio, Audio &bus) {
    // rufar de build que acelera e sobe levemente o tom perto do drop
    const double fracao = static_cast<double>(compasso) / total;
    const double passo = fracao < 0.25 ? 4.0 : (fracao < 0.5 ? 2.0 : (compasso < total - 1 ? 1.0 : 0.5));
    const int repeticoes = static_cast<int>(PASSOS_POR_COMPASSO / passo);
    for (int j = 0; j < repeticoes; ++j) {
        const double deslocamento = static_cast<double>(j) * passo / PASSOS_POR_COMPASSO;
        const double progresso = (compasso + deslocamento) / total;
        const std::int64_t posicao = grade_.amostra((inicio + compasso) + deslocamento);
        const double nivel = std::max(0.0, (progresso - 0.5) / 0.5);  // sobe a afinação na metade final do build
        const auto indice = std::min(static_cast<std::size_t>(nivel * static_cast<double>(caixasDeRolo_.size())), caixasDeRolo_.size() - 1);
        somar(bus, posicao, caixasDeRolo_[indice], 0.15 + 0.6 * progresso);
    }
}

std::optional<Audio> Renderizador::sintetizarExterno(std::string_view instrumento, const std::vector<double> &notas,
                                                      std::int64_t duracao, double desvio, bool acento, int canaisEsperados) const {
    if (!contexto_.sintetizarNota) return std::nullopt;
    return contexto_.sintetizarNota(instrumento, notas, duracao, SR_MIX, desvio, acento, canaisEsperados);
}

void Renderizador::programarBaixo(const SecaoDoPlano &secao, int inicio, Audio &bus, bool seco, bool comFlags, int indiceDaSecao) {
    if (secao.baixo.padrao.empty()) return;
    const Secao *fonte = secao.fonte.empty() ? nullptr : analise_.secao(secao.fonte);
    const Analise &notas = comFlags && analiseDoBaixoComFlags_ ? *analiseDoBaixoComFlags_ : analise_;
    const Escala *escala = comFlags && opcoes_.escalaComFlags ? &*opcoes_.escalaComFlags : nullptr;
    const double desvio = comFlags ? opcoes_.desvioDaAfinacao.value_or(0.0) : 0.0;  // F-AFINACAO-REFERENCIA (tarefa 36.15)
    std::vector<int> midis;
    // F-HARMONIA-VITERBI (tarefa 47.4): os acordes de meio compasso, só na segunda programação (a das flags harmônicas)
    const std::vector<Acorde> *meio = comFlags && opcoes_.acordesDeMeioCompasso ? &*opcoes_.acordesDeMeioCompasso : nullptr;
    for (int k = 0; k < secao.compassos; ++k) midis.push_back(resolverNotaBaixo(notas, tom_, secao, fonte, k, plano_.transporSemitons, escala, meio));
    // as batidas com a nota de cada uma: a do compasso, ou, com a F-GROOVE-SIMBOLICO (tarefa 47.1), as aproximações
    std::vector<flags::BatidaDoBaixo> batidas;
    if (opcoes_.groove) {
        std::vector<std::tuple<int, int, char>> doPadrao;
        for (const auto &b : batidasDoPadrao(secao.baixo.padrao, secao.compassos)) doPadrao.emplace_back(b.compasso, b.passo, b.simbolo);
        batidas = flags::baixoComGroove(doPadrao, midis, opcoes_.groove->daSecao(static_cast<std::size_t>(indiceDaSecao)), tom_, escala);
    } else {
        for (const auto &b : batidasDoPadrao(secao.baixo.padrao, secao.compassos)) {
            batidas.push_back({b.compasso, b.passo, b.simbolo, midis[static_cast<std::size_t>(b.compasso)]});
        }
    }
    for (std::size_t n = 0; n < batidas.size(); ++n) {
        const auto [k, i, simbolo, midi] = batidas[n];
        const std::int64_t a = grade_.passo(inicio + k, i);
        std::int64_t b;
        if (n + 1 < batidas.size()) {
            const auto &prox = batidas[n + 1];
            b = grade_.passo(inicio + prox.compasso, prox.passo);
            // não deixa a nota atravessar uma troca de acorde/nota no compasso seguinte
            if (prox.compasso > k && midis[static_cast<std::size_t>(k) + 1] != midis[static_cast<std::size_t>(k)]) {
                b = std::min(b, grade_.amostra(inicio + k + 1));
            }
        } else {
            b = grade_.amostra(inicio + secao.compassos);
        }
        const std::int64_t duracao = static_cast<std::int64_t>(
            static_cast<double>(std::min(b - a, grade_.amostra(inicio + k + 1) - grade_.amostra(inicio + k))) * 0.97);
        if (contexto_.sintetizarNota) {
            const std::int64_t duracaoCache = ((duracao + 3) / 4) * 4;
            const auto desvioKey = static_cast<std::int64_t>(std::llround(desvio * 10000.0));
            const bool acento = simbolo == 'x';
            const auto chave = std::make_tuple(static_cast<int>(secao.baixo.timbre), midi, duracaoCache, seco, acento, desvioKey);
            auto it = notasBaixoCache_.find(chave);
            if (it == notasBaixoCache_.end()) {
                const double notaMidi = static_cast<double>(midi) + desvio;
                auto externo = sintetizarExterno(nome(secao.baixo.timbre), {notaMidi}, duracaoCache, desvio, acento, 1);
                if (externo) {
                    it = notasBaixoCache_.emplace(chave, std::move(*externo)).first;
                }
            }
            if (it != notasBaixoCache_.end()) {
                somar(bus, a, it->second, velocidadeDoSimbolo(simbolo) * secao.baixo.volume, duracao);
                continue;
            }
        }
        Audio nota = secao.baixo.timbre == TimbreDoBaixo::b808           ? sintese::nota_808(midi, duracao, SR_MIX, seco, desvio)
                     : secao.baixo.timbre == TimbreDoBaixo::slap         ? sintese::nota_slap(midi, duracao, SR_MIX, desvio)
                     : secao.baixo.timbre == TimbreDoBaixo::reese        ? sintese::nota_reese(midi, duracao, SR_MIX, desvio)
                     : secao.baixo.timbre == TimbreDoBaixo::baixoEletrico ? sintese::nota_baixo_eletrico(midi, duracao, SR_MIX, desvio)
                                                                         : sintese::nota_de_baixo(midi, duracao, SR_MIX, desvio);
        somar(bus, a, nota, velocidadeDoSimbolo(simbolo) * secao.baixo.volume);
    }
}

void Renderizador::programarSinte(const Sinte &camada, const SecaoDoPlano &secao, int inicio, Audio &bus, bool comFlags, int indiceDaSecao) {
    const Secao *fonte = secao.fonte.empty() ? nullptr : analise_.secao(secao.fonte);
    // F-GROOVE-SIMBOLICO (tarefa 47.2): o piso da condução de vozes, a dobra na oitava e o micro-timing dos arpejos
    std::optional<flags::GrooveDaSecao> groove;
    if (opcoes_.groove) groove = opcoes_.groove->daSecao(static_cast<std::size_t>(indiceDaSecao));
    const int piso = groove ? flags::pisoDaConducao(secao) : 0;
    const auto indiceDaCamada = static_cast<std::size_t>(&camada - secao.sintes.data());
    // F-HARMONIA-VITERBI (tarefa 47.4): os acordes de meio compasso, só na segunda programação (a das flags harmônicas)
    const std::vector<Acorde> *meio = comFlags && opcoes_.acordesDeMeioCompasso ? &*opcoes_.acordesDeMeioCompasso : nullptr;
    const Escala *escala = comFlags && opcoes_.escalaComFlags ? &*opcoes_.escalaComFlags : nullptr;
    const double desvio = comFlags ? opcoes_.desvioDaAfinacao.value_or(0.0) : 0.0;
    const auto batidas = batidasDoPadrao(camada.padrao, secao.compassos);
    std::vector<double> acordeAnterior;
    double notaAnterior = -1.0;  // a nota mais aguda do toque anterior da camada, de onde o lead desliza (paleta 2); negativa no primeiro
    for (std::size_t n = 0; n < batidas.size(); ++n) {
        const auto [k, i, simbolo] = batidas[n];
        const std::int64_t a = grade_.passo(inicio + k, i);
        const std::int64_t proxima = n + 1 < batidas.size() ? grade_.passo(inicio + batidas[n + 1].compasso, batidas[n + 1].passo)
                                                            : grade_.amostra(inicio + secao.compassos);
        const std::int64_t duracao = proxima - a;
        auto notas = resolverNotasCamada(analise_, tom_, camada, secao, fonte, k, static_cast<int>(n), plano_.transporSemitons, acordeAnterior,
                                         escala, piso, meio, i);
        if (camada.papel == Papel::acordes) acordeAnterior = notas;
        // com o groove, só o começo do toque sai da grade (a duração fica a da grade, e o cache das notas também)
        std::int64_t comeco = a;
        if (groove) {
            if (flags::comDobra(secao, camada, k, *groove)) flags::dobrarNaOitava(notas);
            comeco = std::max<std::int64_t>(0, a + std::llround(flags::atrasoDoSinte(secao, indiceDaCamada, k, i, *groove) * SR_MIX));
        }
        // F-AFINACAO-REFERENCIA (tarefa 36.15): a síntese sobe com a afinação de referência; a condução de vozes segue nas notas de sempre
        if (desvio != 0.0) {
            for (double &nota : notas) nota += desvio;
        }
        // quantiza a duração em múltiplos de 4 amostras (~0,09 ms) para evitar misses de ±1 amostra da grade
        const std::int64_t duracaoCache = ((duracao + 3) / 4) * 4;
        if (daPaleta2(camada.instrumento)) {
            // a paleta 2 (F-PALETA-2, tarefa 46.8): o lead depende da nota anterior e o acid do acento, então os dois entram na chave
            const bool acento = simbolo == 'x';
            auto chaveDasNotas = notas;
            if (camada.instrumento == Instrumento::lead) chaveDasNotas.push_back(notaAnterior);
            if (camada.instrumento == Instrumento::acid) chaveDasNotas.push_back(acento ? 1.0 : 0.0);
            const auto chave = std::make_tuple(static_cast<int>(camada.instrumento), std::move(chaveDasNotas), duracaoCache);
            auto it = notasCache_.find(chave);
            if (it == notasCache_.end()) {
                auto externo = sintetizarExterno(nome(camada.instrumento), notas, duracaoCache, desvio, acento, 2);
                if (externo) {
                    it = notasCache_.emplace(chave, std::move(*externo)).first;
                } else {
                    it = notasCache_.emplace(chave, sintese::tocar_paleta_2(std::string(nome(camada.instrumento)), notas, duracaoCache, SR_MIX,
                                                                            notaAnterior, acento)).first;
                }
            }
            if (!notas.empty()) notaAnterior = *std::ranges::max_element(notas);
            somar(bus, comeco, it->second, velocidadeDoSimbolo(simbolo) * camada.volume, duracao);
            continue;
        }
        const auto chave = std::make_tuple(static_cast<int>(camada.instrumento), notas, duracaoCache);
        auto it = notasCache_.find(chave);
        if (it == notasCache_.end()) {
            auto externo = sintetizarExterno(nome(camada.instrumento), notas, duracaoCache, desvio, simbolo == 'x', 2);
            if (externo) {
                it = notasCache_.emplace(chave, std::move(*externo)).first;
            } else {
                it = notasCache_.emplace(chave, sintese::tocar(std::string(nome(camada.instrumento)), notas, duracaoCache, SR_MIX)).first;
            }
        }
        somar(bus, comeco, it->second, velocidadeDoSimbolo(simbolo) * camada.volume, duracao);
    }
}

void Renderizador::programarChops(const SecaoDoPlano &secao, int inicio, Audio &bus, double limiteSemitons, bool todasAsCandidatas,
                                  bool comFlags) {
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
        const double velocidade = velocidadeDoSimbolo(simbolo) * chops.volume;
        somar(bus, a, banco.tocar(silaba, alvo, static_cast<std::int64_t>(static_cast<double>(duracao) * 0.95), plano_.transporSemitons,
                                  limiteSemitons, desvio),
              velocidade);
    }
}

Audio Renderizador::tratarSintes(const std::vector<std::pair<Instrumento, Audio>> &camadas, const std::vector<std::int64_t> &kicks,
                                Audio *semSubNoMolhado, const flags::ReverbDoPlano *reverbEstudio) {
    const double tempo = 60.0 / grade_.bpm;
    Audio total;
    bool primeiro = true;
    for (const auto &[instrumento, bus] : camadas) {
        const auto t = tratamentoDe(instrumento);
        efeitos::CadeiaOffline cadeia;
        cadeia.adicionar(std::make_unique<efeitos::FiltroPassaAlta>(150.0f));
        double ganhoDoSeco = 1.0;  // o quanto do seco atravessa o eco e o reverb (F-FX-SEM-SUB)
        if (t.delay != 0.0) {
            auto eco = std::make_unique<efeitos::Delay>(static_cast<float>(0.75 * tempo), 0.3f, static_cast<float>(t.delay));
            ganhoDoSeco = static_cast<double>(1.0f - eco->mix());
            cadeia.adicionar(std::move(eco));
        }
        if (reverbEstudio) {
            auto reverb = std::make_unique<efeitos::ReverbFDN>(
                flags::parametrosReverbSintes(*reverbEstudio, static_cast<float>(t.sala), static_cast<float>(t.molhado)));
            ganhoDoSeco *= static_cast<double>(reverb->ganho_seco());
            cadeia.adicionar(std::move(reverb));
        } else {
            auto reverb = std::make_unique<efeitos::Reverb>(static_cast<float>(t.sala), 0.5f, static_cast<float>(t.molhado), 0.9f, 1.0f);
            ganhoDoSeco *= static_cast<double>(reverb->ganho_seco());
            cadeia.adicionar(std::move(reverb));
        }
        Audio tratado = cadeia.processar(bus);
        const auto envelope = sidechain(kicks, bus.amostras, SR_MIX, t.profundidade, 0.15);
        if (semSubNoMolhado) {
            // F-FX-SEM-SUB (tarefa 34.10): a mesma camada sem o sub do eco e do reverb, com o mesmo ganho e o mesmo bombeado
            efeitos::FiltroPassaAlta filtro(150.0f);
            Audio semSub = tratado;
            flags::tirarOSubDoMolhado(semSub, efeitos::processar_efeito(bus, filtro), ganhoDoSeco, calibraveis::FX_SEM_SUB_CROSSOVER_HZ, SR_MIX);
            multiplicarPorEscalar(semSub, static_cast<float>(t.ganho));
            multiplicarPorEnvelope(semSub, envelope);
            if (primeiro) {
                *semSubNoMolhado = std::move(semSub);
            } else {
                somarBus(*semSubNoMolhado, semSub);
            }
        }
        multiplicarPorEscalar(tratado, static_cast<float>(t.ganho));
        multiplicarPorEnvelope(tratado, envelope);
        if (primeiro) {
            total = std::move(tratado);
            primeiro = false;
        } else {
            somarBus(total, tratado);
        }
        verificarCancelamento();
    }
    return total;
}

}  // namespace remix
