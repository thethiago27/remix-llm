#include "render/renderizador.hpp"

#include <unistd.h>

#include <algorithm>
#include <cmath>
#include <new>
#include <tuple>
#include <unordered_map>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "metricas/v2/render.hpp"
#include "render/flags/afinacao_referencia.hpp"
#include "render/flags/baixo_robusto.hpp"
#include "render/flags/grave_sat.hpp"
#include "render/flags/harmonia_viterbi.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/chops_limite.hpp"
#include "render/flags/chops_pitch_neural.hpp"
#include "render/flags/comp_estudio.hpp"
#include "render/flags/esticar_continuo.hpp"
#include "render/flags/esticar_opcoes.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/flags/master_dinamico.hpp"
#include "render/flags/master_estudio.hpp"
#include "render/flags/paleta_2.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/flags/swing_vocal.hpp"
#include "render/flags/tom_confianca.hpp"
#include "render/flags/voz_estudio.hpp"
#include "render/flags/voz_micro_quant.hpp"
#include "render/flags/voz_por_secao.hpp"
#include "render/master.hpp"
#include "render/programacao.hpp"
#include "render/renderizador_interno.hpp"
#include "sintese/instrumentos.hpp"

namespace remix {
namespace {

constexpr double HOP_S = 0.01;
constexpr double LIMIAR_DB = -24.0;
constexpr double PAUSA_DE_FRASE_S = 0.12;
constexpr double PAUSA_DE_PALAVRA_S = 0.05;

using Pausa = std::pair<std::int64_t, std::int64_t>;  // [início, fim) em frames

std::int64_t inteiro(double v) { return static_cast<std::int64_t>(v); }  // trunca em direção ao zero

std::int64_t divisaoPiso(std::int64_t a, std::int64_t b) {
    std::int64_t q = a / b;
    if ((a % b != 0) && ((a < 0) != (b < 0))) --q;
    return q;
}

// `_envelope` do detector: raiz da média do quadrado, por bloco de `hop`, em float32 como o NumPy.
std::vector<float> envelopeDaVoz(const Audio &audio, std::int64_t hop) {
    const std::int64_t n = audio.amostras / hop;
    std::vector<float> envelope(static_cast<std::size_t>(n));
    std::vector<float> bloco(static_cast<std::size_t>(hop));
    for (std::int64_t b = 0; b < n; ++b) {
        for (std::int64_t i = 0; i < hop; ++i) {
            const std::int64_t k = b * hop + i;
            const float mono = audio.canais == 2 ? (audio.canal(0)[k] + audio.canal(1)[k]) / 2.0f : audio.canal(0)[k];
            bloco[static_cast<std::size_t>(i)] = mono * mono;
        }
        envelope[static_cast<std::size_t>(b)] = std::sqrt(media(bloco.data(), hop));
    }
    return envelope;
}

bool quietoEmFrame(const std::vector<bool> &quieto, std::int64_t frame) {
    const std::int64_t lo = std::max<std::int64_t>(frame - 2, 0);
    const std::int64_t hi = std::min<std::int64_t>(frame + 3, static_cast<std::int64_t>(quieto.size()));
    if (lo >= hi) return false;
    for (std::int64_t i = lo; i < hi; ++i) {
        if (!quieto[static_cast<std::size_t>(i)]) return false;
    }
    return true;
}

std::vector<Pausa> pausasDe(const std::vector<bool> &quieto, std::int64_t de, std::int64_t ate, double minimo) {
    de = std::max<std::int64_t>(de, 0);
    ate = std::min<std::int64_t>(ate, static_cast<std::int64_t>(quieto.size()));
    std::vector<Pausa> pausas;
    std::int64_t inicio = -1;
    for (std::int64_t i = de; i < ate; ++i) {
        const bool q = quieto[static_cast<std::size_t>(i)];
        if (q && inicio < 0) {
            inicio = i;
        } else if (!q && inicio >= 0) {
            pausas.emplace_back(inicio, i);
            inicio = -1;
        }
    }
    if (inicio >= 0) pausas.emplace_back(inicio, ate);
    const std::int64_t minimos = inteiro(minimo / HOP_S);
    std::erase_if(pausas, [&](const Pausa &p) { return p.second - p.first < minimos; });
    return pausas;
}

bool primeiraPausa(const std::vector<bool> &quieto, std::int64_t de, std::int64_t ate, Pausa &saida) {
    for (double minimo : {PAUSA_DE_FRASE_S, PAUSA_DE_PALAVRA_S}) {
        const auto pausas = pausasDe(quieto, de, ate, minimo);
        if (!pausas.empty()) {
            saida = pausas.front();
            return true;
        }
    }
    return false;
}

bool ultimaPausa(const std::vector<bool> &quieto, std::int64_t de, std::int64_t ate, Pausa &saida) {
    for (double minimo : {PAUSA_DE_FRASE_S, PAUSA_DE_PALAVRA_S}) {
        const auto pausas = pausasDe(quieto, de, ate, minimo);
        if (!pausas.empty()) {
            saida = pausas.back();
            return true;
        }
    }
    return false;
}

Audio estereoZerado(std::int64_t n) { return Audio(2, n, SR_MIX); }

// Os sub-buses espaciais (tarefa 48.1): o corte da banda de cima da bateria original sem as peças, e o passa-alta final dos aéreos, que
// impede qualquer sub de subir ao teto, faça o que fizer a pegada, a saturação ou o modelo com a soma.
constexpr double CORTE_DOS_AEREOS_ORIGINAIS_HZ = 250.0;
constexpr double CORTE_FINAL_DOS_AEREOS_HZ = 120.0;

// bus - outro, amostra a amostra (o resíduo de um sub-bus espacial).
void subtrairBus(Audio &bus, const Audio &outro) {
    for (std::int32_t c = 0; c < std::min(bus.canais, outro.canais); ++c) {
        float *d = bus.canal(c);
        const float *o = outro.canal(c);
        for (std::int64_t i = 0; i < std::min(bus.amostras, outro.amostras); ++i) d[i] -= o[i];
    }
}

// bateria + bateria original · 0,9, a soma do bus "bateria" do render.
Audio somarABateriaOriginal(Audio bateria, const Audio &original) {
    for (std::int32_t c = 0; c < 2; ++c) {
        for (std::int64_t i = 0; i < bateria.amostras; ++i) bateria.canal(c)[i] = bateria.canal(c)[i] + original.canal(c)[i] * 0.9f;
    }
    return bateria;
}

// baixo + 808 · GANHO_808, a soma do bus "baixo" do render.
Audio somarO808(Audio baixo, const Audio &baixo808) {
    for (std::int32_t c = 0; c < 2; ++c) {
        for (std::int64_t i = 0; i < baixo.amostras; ++i) {
            baixo.canal(c)[i] = baixo.canal(c)[i] + baixo808.canal(c)[i] * static_cast<float>(GANHO_808);
        }
    }
    return baixo;
}

}  // namespace

// ---------- DetectorDePausas ----------

DetectorDePausas::DetectorDePausas(const Audio &vocal, int sr) : sr_(sr), hop_(inteiro(HOP_S * sr)) {
    const auto envelope = envelopeDaVoz(vocal, hop_);
    std::vector<float> acima;
    for (float e : envelope) {
        if (e > 1e-6f) acima.push_back(e);
    }
    if (!acima.empty()) {
        const float p95 = percentil<float>(acima, 95.0);
        limiar_ = static_cast<float>(static_cast<double>(p95) * std::pow(10.0, LIMIAR_DB / 20.0));
    }
}

std::vector<bool> DetectorDePausas::quietoEm(const Audio &audio) const {
    const auto envelope = envelopeDaVoz(audio, hop_);
    std::vector<bool> quieto(envelope.size());
    for (std::size_t i = 0; i < envelope.size(); ++i) quieto[i] = envelope[i] < limiar_;
    return quieto;
}

CorteDeVocal DetectorDePausas::aparar(const Audio &audio, std::int64_t comeco, std::int64_t fim, std::int64_t antes,
                                      std::int64_t depois, std::int64_t janela) const {
    const auto quieto = quietoEm(audio);
    const auto tamanho = static_cast<std::int64_t>(quieto.size());
    const auto f = [&](std::int64_t amostra) { return std::min(std::max(divisaoPiso(amostra, hop_), std::int64_t{0}), tamanho); };
    const auto a = [&](std::int64_t frame) { return frame * hop_; };
    const std::int64_t curta = inteiro(0.01 * sr_);
    const std::int64_t longa = inteiro(0.08 * sr_);
    Pausa pausa;

    // começo: já está quieto? senão a frase começou antes (anacruse) ou é um pedaço a pular
    std::int64_t cabeca = comeco, rampaCabeca = curta;
    if (!quietoEmFrame(quieto, f(comeco))) {
        if (ultimaPausa(quieto, f(comeco - antes), f(comeco), pausa)) {
            cabeca = a(pausa.second);  // começa onde a frase começa, mesmo antes do compasso
        } else if (primeiraPausa(quieto, f(comeco), f(comeco + janela), pausa)) {
            cabeca = a(pausa.first);
            rampaCabeca = curta;
        } else {
            cabeca = comeco;
            rampaCabeca = longa;
        }
    }

    // fim: já está quieto? senão deixa a frase terminar ou corta antes de ela começar
    std::int64_t cauda = fim, rampaCauda = inteiro(0.025 * sr_);
    if (!quietoEmFrame(quieto, f(fim))) {
        if (primeiraPausa(quieto, f(fim), f(fim + depois), pausa)) {
            cauda = a(pausa.first) + inteiro(0.03 * sr_);
        } else if (ultimaPausa(quieto, f(std::max(cabeca, fim - janela)), f(fim), pausa)) {
            cauda = a(pausa.second);
            rampaCauda = curta;
        } else {
            cauda = fim;
            rampaCauda = longa;
        }
    }
    return CorteDeVocal{cabeca, std::max(cauda, cabeca), rampaCabeca, rampaCauda};
}

std::int64_t DetectorDePausas::pausaAntes(const Audio &audio, std::int64_t ate, std::int64_t desde) const {
    ate = std::min(std::max<std::int64_t>(ate, 0), audio.amostras);
    desde = std::min(std::max<std::int64_t>(desde, 0), ate);
    const auto quieto = quietoEm(audio);
    if (quietoEmFrame(quieto, ate / hop_)) return -1;
    Pausa pausa;
    if (!ultimaPausa(quieto, desde / hop_, ate / hop_, pausa)) return -1;
    return std::min(pausa.first * hop_ + inteiro(0.03 * sr_), ate);
}

// ---------- Renderizador: vocal, bateria original e harmonia ----------

Renderizador::Renderizador(const Plano &plano, const EntradaDoRender &entrada, const OpcoesDoRender &opcoes,
                           const ContextoDoRender &contexto)
    : plano_(plano),
      analise_(*entrada.analise),
      entrada_(entrada),
      opcoes_(opcoes),
      contexto_(contexto),
      grade_{plano.bpm, SR_MIX, plano.swing},
      tom_(plano.tom.value_or(entrada.analise->tonalidade)),
      pausas_(*entrada.stems.vocal.audio, SR_MIX),
      silabas_(*entrada.stems.vocal.audio, SR_MIX, *entrada.analise) {
    for (double afinacao : {0.0, 0.75, 1.5, 2.25, 3.0}) caixasDeRolo_.push_back(sintese::caixa_de_rolo(SR_MIX, afinacao));
    if (contexto_.cache) {
        cache_ = contexto_.cache;
    } else {
        cachePropria_ = std::make_unique<CacheDeCompassos>();
        cache_ = cachePropria_.get();
    }
}

void Renderizador::verificarCancelamento() const {
    if (contexto_.cancelamento) contexto_.cancelamento->verificar();
}

void Renderizador::informar(double fracao, const std::string &etapa) const {
    if (contexto_.progresso) contexto_.progresso->informar(fracao, etapa);
}

void Renderizador::conferirMemoria(std::int64_t n, std::size_t camadas) const {
    // buses de trabalho vivos ao mesmo tempo: 8 do início, 5 misturados, as camadas (mais as cópias das flags do grave), a soma e o master
    const std::uint64_t estimativa = static_cast<std::uint64_t>(n) * 2 * sizeof(float) * (16 + camadas);
    std::uint64_t limite = opcoes_.limiteDeMemoriaBytes;
    if (limite == 0) {
        const long paginas = sysconf(_SC_PHYS_PAGES);
        const long tamanhoDaPagina = sysconf(_SC_PAGESIZE);
        limite = static_cast<std::uint64_t>(static_cast<double>(paginas) * static_cast<double>(tamanhoDaPagina) * 0.8);
    }
    if (estimativa > limite) throw ErroDeMemoria("Memória insuficiente para reservar os buses do render.");
}

double velocidadeDoSimbolo(char simbolo) noexcept { return simbolo == 'x' ? 1.0 : 0.45; }

const Audio &Renderizador::compassoEsticadoStem(const StemIdentificado &stem, TipoDeStem tipo, int indice, std::int64_t alvo, int transpor) {
    if (!stem.audio) throw ErroDeEntrada("render: o plano usa um stem que não foi entregue.");
    const ChaveDeCompasso chave{stem.id, tipo, indice, alvo, transpor};
    // F-ESTICAR-OPCOES (tarefa 36.3): a segunda passada lê o mapa do R2, computando fresco o que faltar (sem o cache compartilhado, que é do R3)
    if (esticarComFlags_) {
        if (const auto it = esticadosComFlags_.find(chave); it != esticadosComFlags_.end()) return *it->second;
        auto audio = std::make_shared<const Audio>(esticarCompasso(*stem.audio, analise_, chave, SR_MIX, true));
        return *esticadosComFlags_.emplace(chave, std::move(audio)).first->second;
    }
    if (const auto it = esticados_.find(chave); it != esticados_.end()) return *it->second;
    auto audio = cache_->obter(chave);
    if (!audio) audio = cache_->inserir(chave, esticarCompasso(*stem.audio, analise_, chave));
    return *esticados_.emplace(chave, std::move(audio)).first->second;
}

const Audio &Renderizador::compassoEsticado(TipoDeStem tipo, int indice, std::int64_t alvo, int transpor) {
    const StemIdentificado &stem = tipo == TipoDeStem::vocal ? entrada_.stems.vocal
                                   : tipo == TipoDeStem::bateria ? entrada_.stems.bateria
                                                                 : entrada_.stems.harmonia;
    return compassoEsticadoStem(stem, tipo, indice, alvo, transpor);
}

Audio Renderizador::compassosPorOrigemStem(const StemIdentificado &stem, TipoDeStem tipo, const std::vector<int> &origens, int inicio, int transpor) {
    const std::int64_t a0 = grade_.amostra(inicio);
    Audio buffer = estereoZerado(grade_.amostra(inicio + static_cast<int>(origens.size())) - a0 + CROSSFADE);
    if (!stem.audio) throw ErroDeEntrada("render: o plano usa um stem que não foi entregue.");
    // F-ESTICAR-CONTINUO (tarefa 36.1): com compassos de origem consecutivos, uma passada do Rubber Band pela região toda, sem as emendas do
    // compasso a compasso; senão (ou sem a flag), o compasso a compasso de sempre.
    if (esticarContinuo_ && origens.size() > 1 && regiaoContinuaStem(*stem.audio, tipo, origens, inicio, transpor, a0, buffer)) return buffer;
    for (std::size_t k = 0; k < origens.size(); ++k) {
        const int origem = origens[k];
        if (!(0 <= origem && origem < analise_.nCompassos())) continue;
        const std::int64_t a = grade_.amostra(inicio + static_cast<int>(k));
        const std::int64_t alvo = grade_.amostra(inicio + static_cast<int>(k) + 1) - a;
        somar(buffer, a - a0, compassoEsticadoStem(stem, tipo, origem, alvo, transpor));
    }
    return buffer;
}

Audio Renderizador::compassosPorOrigem(const std::vector<int> &origens, int inicio, int transpor, TipoDeStem stem) {
    const StemIdentificado &identificado = stem == TipoDeStem::vocal ? entrada_.stems.vocal
                                           : stem == TipoDeStem::bateria ? entrada_.stems.bateria
                                                                         : entrada_.stems.harmonia;
    return compassosPorOrigemStem(identificado, stem, origens, inicio, transpor);
}

bool Renderizador::regiaoContinuaStem(const Audio &fonte, TipoDeStem tipo, const std::vector<int> &origens, int inicio, int transpor,
                                      std::int64_t a0, Audio &buffer) {
    for (std::size_t k = 1; k < origens.size(); ++k) {
        if (origens[k] != origens[k - 1] + 1) return false;  // há um corte: a região não é contínua
    }
    const int o0 = origens.front();
    const int m = static_cast<int>(origens.size());
    const int lo = std::max(o0, 0), hi = std::min(o0 + m, analise_.nCompassos());  // os compassos da origem que existem
    if (hi <= lo) return true;  // toda a região fica fora da faixa: o buffer segue silencioso, como no compasso a compasso
    const auto &inicios = analise_.iniciosCompasso;
    const std::int64_t s0 = static_cast<std::int64_t>(arredondar_par(inicios[static_cast<std::size_t>(lo)] * SR_MIX));
    const std::int64_t s1 = static_cast<std::int64_t>(arredondar_par(inicios[static_cast<std::size_t>(hi)] * SR_MIX));
    const std::int64_t tIni = grade_.amostra(inicio + (lo - o0)) - a0;        // onde a região começa no buffer
    const std::int64_t tgtTotal = (grade_.amostra(inicio + (hi - o0)) - a0) - tIni;
    if (tgtTotal <= 0 || s1 <= s0) return true;
    const double fator = static_cast<double>(s1 - s0) / static_cast<double>(tgtTotal);  // > 1 acelera
    const std::int64_t extra = static_cast<std::int64_t>(arredondar_par(static_cast<double>(CROSSFADE) * fator));
    const Audio trecho = fatiarComoNumPy(fonte, s0, s1 + extra);
    if (trecho.amostras < MINIMO_AMOSTRAS_STRETCH || !(fator > 0.0) || !std::isfinite(fator) || !temSom(trecho)) return true;
    Audio esticado = timeStretch(trecho, SR_MIX, fator, static_cast<double>(transpor), opcoesTimeStretchPorStem(tipo));
    Audio ajustado = ajustarTamanho(std::move(esticado), tgtTotal + CROSSFADE);
    aplicarFades(ajustado, CROSSFADE);
    somar(buffer, tIni, ajustado);
    return true;
}

bool Renderizador::regiaoContinua(const std::vector<int> &origens, int inicio, int transpor, TipoDeStem stem, std::int64_t a0, Audio &buffer) {
    const Audio *fonte = entrada_.stems.porTipo(stem);
    if (!fonte) throw ErroDeEntrada("render: o plano usa um stem que não foi entregue.");
    return regiaoContinuaStem(*fonte, stem, origens, inicio, transpor, a0, buffer);
}

void Renderizador::colocarHarmonia(const SecaoDoPlano &secao, int inicio, Audio &bus) {
    const Secao *fonte = analise_.secao(secao.fonte);
    const int ciclo = cicloDaSecao(secao, fonte->compassos);
    std::vector<int> origens;
    for (int k = 0; k < secao.compassos; ++k) origens.push_back(fonte->compassoInicio + k % ciclo);
    Audio trecho = compassosPorOrigem(origens, inicio, plano_.transporSemitons, TipoDeStem::harmonia);
    aplicarFades(trecho, inteiro(0.015 * SR_MIX));
    somar(bus, grade_.amostra(inicio), trecho);
}

void Renderizador::colocarBateriaOriginal(const SecaoDoPlano &secao, int inicio, Audio &bus) {
    const Secao *fonte = analise_.secao(secao.fonte);
    std::vector<int> origens;
    for (int k = 0; k < secao.compassos; ++k) origens.push_back(fonte->compassoInicio + k % fonte->compassos);
    Audio trecho = compassosPorOrigem(origens, inicio, 0, TipoDeStem::bateria);
    if (!secao.kick.empty() && trecho.amostras >= 16) {
        trecho = filtroPassaAltaDeQuartaOrdem(trecho, 140.0, SR_MIX);  // limpa o sub-grave para evitar choque de fase com o kick novo
    }
    somar(bus, grade_.amostra(inicio), trecho);
    // tarefa 48.1: sem as peças, os aéreos da bateria original são a banda de cima, por um passa-alta de fase zero (o complemento, por
    // subtração, é o passa-baixa de fase zero correspondente)
    if (aereosOriginais_ && trecho.amostras >= 16) {
        somar(*aereosOriginais_, grade_.amostra(inicio), filtroPassaAltaDeQuartaOrdem(trecho, CORTE_DOS_AEREOS_ORIGINAIS_HZ, SR_MIX));
    }
}

void Renderizador::colocarBateriaPecas(const SecaoDoPlano &secao, const flags::BateriaPecasDaSecao &pecas, int inicio, Audio &bus) {
    const Secao *fonte = analise_.secao(secao.fonte);
    if (!fonte || fonte->compassos <= 0) return;
    std::vector<int> origens;
    origens.reserve(static_cast<std::size_t>(secao.compassos));
    for (int k = 0; k < secao.compassos; ++k) origens.push_back(fonte->compassoInicio + k % fonte->compassos);
    const std::int64_t pos = grade_.amostra(inicio);
    for (std::size_t p = 0; p < 4; ++p) {
        if (!pecas.pecas[p]) continue;
        const StemIdentificado &subStem = entrada_.stems.bateriaPecas[p];
        if (!subStem.audio) continue;
        Audio trecho = compassosPorOrigemStem(subStem, TipoDeStem::bateria, origens, inicio, 0);
        // Só o sub-stem `kick` (p == 0) recebe passa-alta quando há kick novo na seção; snare/toms/cymbals preservam espectro integral
        if (p == 0 && !secao.kick.empty() && trecho.amostras >= 16) {
            trecho = filtroPassaAltaDeQuartaOrdem(trecho, 140.0, SR_MIX);
        }
        somar(bus, pos, trecho);
        if (aereosOriginais_ && (p == 2 || p == 3)) somar(*aereosOriginais_, pos, trecho);  // tarefa 48.1: os toms e os pratos
    }
}

Audio Renderizador::recortar(const Audio &audio, const CorteDeVocal &corte) {
    if (registrarCortes_) resultado_.cortes.push_back(corte);
    Audio saida = audio;
    const std::int64_t n = saida.amostras;
    const std::int64_t cabeca = std::clamp<std::int64_t>(corte.cabeca, 0, n);
    const std::int64_t cauda = std::clamp<std::int64_t>(corte.cauda, 0, n);
    const std::int64_t fimIn = std::clamp<std::int64_t>(std::min(cabeca + corte.rampaCabeca, cauda), 0, n);
    const std::int64_t iniOut = std::clamp<std::int64_t>(std::max(cauda - corte.rampaCauda, fimIn), 0, n);
    for (std::int32_t c = 0; c < saida.canais; ++c) {
        float *p = saida.canal(c);
        std::fill(p, p + cabeca, 0.0f);
        std::fill(p + cauda, p + n, 0.0f);
        if (fimIn > cabeca) {
            const auto r = linspace(0.0, 1.0, fimIn - cabeca, true);
            for (std::int64_t i = cabeca; i < fimIn; ++i) p[i] *= static_cast<float>(r[static_cast<std::size_t>(i - cabeca)]);
        }
        if (cauda > iniOut) {
            const auto r = linspace(1.0, 0.0, cauda - iniOut, true);
            for (std::int64_t i = iniOut; i < cauda; ++i) p[i] *= static_cast<float>(r[static_cast<std::size_t>(i - iniOut)]);
        }
    }
    return saida;
}

std::vector<TrechoDeVocal> Renderizador::resolverSobreposicoes(std::vector<TrechoDeVocal> trechos, std::int64_t janela) {
    std::ranges::stable_sort(trechos, [](const TrechoDeVocal &x, const TrechoDeVocal &y) {
        return std::tie(x.inicioSom, x.picotado) < std::tie(y.inicioSom, y.picotado);
    });
    const std::int64_t rampa = inteiro(0.02 * SR_MIX);
    for (std::size_t idx = 0; idx < trechos.size(); ++idx) {
        TrechoDeVocal &seguinte = trechos[idx];
        for (std::size_t j = 0; j < idx; ++j) {
            TrechoDeVocal &anterior = trechos[j];
            if (anterior.fimSom <= seguinte.inicioSom) continue;
            if (seguinte.picotado && !anterior.picotado) {  // a frase termina, o picotado entra depois
                const std::int64_t inicio = std::clamp<std::int64_t>(anterior.fimSom - seguinte.posicao, 0, seguinte.audio.amostras);
                for (std::int32_t c = 0; c < seguinte.audio.canais; ++c) std::fill(seguinte.audio.canal(c), seguinte.audio.canal(c) + inicio, 0.0f);
                const std::int64_t fimRampa = std::min(inicio + rampa / 2, seguinte.audio.amostras);
                if (fimRampa > inicio) {
                    const auto r = linspace(0.0, 1.0, fimRampa - inicio, true);
                    for (std::int32_t c = 0; c < seguinte.audio.canais; ++c) {
                        for (std::int64_t i = inicio; i < fimRampa; ++i) {
                            seguinte.audio.canal(c)[i] *= static_cast<float>(r[static_cast<std::size_t>(i - inicio)]);
                        }
                    }
                }
                seguinte.inicioSom = std::max(seguinte.inicioSom, seguinte.posicao + inicio);
                seguinte.fimSom = std::max(seguinte.fimSom, seguinte.inicioSom);
            } else {
                const std::int64_t limite = std::clamp<std::int64_t>(seguinte.inicioSom - anterior.posicao, 0, anterior.audio.amostras);
                const std::int64_t inicioSom = std::clamp<std::int64_t>(anterior.inicioSom - anterior.posicao, 0, limite);
                const std::int64_t cortePausa = pausas_.pausaAntes(anterior.audio, limite, std::max(limite - janela, inicioSom));
                const std::int64_t corte = cortePausa < 0 ? limite : std::clamp<std::int64_t>(cortePausa, inicioSom, limite);
                const std::int64_t ini = std::max<std::int64_t>({corte - rampa, inicioSom, 0});
                if (corte > ini) {
                    const auto r = linspace(1.0, 0.0, corte - ini, true);
                    for (std::int32_t c = 0; c < anterior.audio.canais; ++c) {
                        for (std::int64_t i = ini; i < corte; ++i) anterior.audio.canal(c)[i] *= static_cast<float>(r[static_cast<std::size_t>(i - ini)]);
                    }
                }
                for (std::int32_t c = 0; c < anterior.audio.canais; ++c) {
                    std::fill(anterior.audio.canal(c) + corte, anterior.audio.canal(c) + anterior.audio.amostras, 0.0f);
                }
                anterior.fimSom = anterior.posicao + corte;
            }
        }
    }
    return trechos;
}

Audio Renderizador::picotar(const Audio &trecho, std::int64_t alvo, int divisoes) const {
    const std::int64_t tamanho = alvo / divisoes;
    // primeiro ataque audível do compasso, para o stutter não picotar silêncio
    const std::int64_t hop = std::max<std::int64_t>(1, inteiro(0.01 * SR_MIX));
    std::int64_t inicioFatia = 0;
    const std::int64_t nBlocos = trecho.amostras / hop;
    if (nBlocos > 0) {
        const auto rms = envelopeDaVoz(trecho, hop);
        float pico = 0.0f;
        for (float r : rms) pico = std::max(pico, r);
        if (!(pico < 1e-4f)) {
            const std::int64_t limiteBloco = std::max<std::int64_t>(1, divisaoPiso(trecho.amostras - tamanho, hop) + 1);
            const float corte = static_cast<float>(0.3 * static_cast<double>(pico));
            for (std::int64_t b = 0; b < std::min(limiteBloco, nBlocos); ++b) {
                if (rms[static_cast<std::size_t>(b)] >= corte) {
                    inicioFatia = b * hop;
                    break;
                }
            }
        }
    }
    Audio fatia(trecho.canais, tamanho, trecho.taxa);
    for (std::int32_t c = 0; c < trecho.canais; ++c) {
        for (std::int64_t i = 0; i < tamanho && inicioFatia + i < trecho.amostras; ++i) fatia.canal(c)[i] = trecho.canal(c)[inicioFatia + i];
    }
    aplicarFades(fatia, inteiro(0.0015 * SR_MIX));
    Audio saida = estereoZerado(alvo + CROSSFADE);
    for (int i = 0; i < divisoes; ++i) {
        const auto posicao = static_cast<std::int64_t>(std::nearbyint(static_cast<double>(i) * static_cast<double>(alvo) / divisoes));
        const std::int64_t n = std::min(tamanho, saida.amostras - posicao);
        for (std::int32_t c = 0; c < saida.canais; ++c) {
            for (std::int64_t k = 0; k < n; ++k) saida.canal(c)[posicao + k] += fatia.canal(c)[k];
        }
    }
    return saida;
}

std::vector<TrechoDeVocal> Renderizador::trechosDeVocal(const SecaoDoPlano &secao, int inicio) {
    if (secao.vocal == ModoVocal::nenhum) return {};
    const Secao *fonte = analise_.secao(secao.fonte);
    const int transpor = plano_.transporSemitons;
    const std::int64_t a0 = grade_.amostra(inicio);
    std::vector<TrechoDeVocal> trechos;

    if (secao.vocal == ModoVocal::stutter) {
        for (int k = 0; k < secao.compassos; ++k) {
            const std::int64_t a = grade_.amostra(inicio + k);
            const std::int64_t alvo = grade_.amostra(inicio + k + 1) - a;
            const int origem = fonte->compassoInicio + k % std::min(2, fonte->compassos);
            const int faltam = secao.compassos - k;
            const int divisoes = faltam == 1 ? 16 : (faltam == 2 ? 8 : 4);
            Audio picotado = picotar(compassoEsticado(TipoDeStem::vocal, origem, alvo, transpor), alvo, divisoes);
            trechos.push_back(TrechoDeVocal{a, std::move(picotado), a, a + alvo, true});
        }
        return trechos;
    }

    const std::int64_t compasso = grade_.amostra(inicio + 1) - a0;
    if (secao.vocal == ModoVocal::loop) {
        const int n = std::min(secao.loopCompassos, fonte->compassos);
        std::vector<int> origens;
        for (int k = 0; k < n; ++k) origens.push_back(fonte->compassoInicio + k);
        const Audio unidadeBruta = compassosPorOrigem(origens, inicio, transpor, TipoDeStem::vocal);
        const CorteDeVocal corte = pausas_.aparar(unidadeBruta, 0, unidadeBruta.amostras - CROSSFADE, 0, 0, compasso);
        const Audio unidade = recortar(unidadeBruta, corte);
        for (int k = 0; k < secao.compassos; k += n) {
            const std::int64_t posicao = grade_.amostra(inicio + k);
            trechos.push_back(TrechoDeVocal{posicao, unidade, posicao + corte.cabeca, posicao + corte.cauda, false});
        }
        return trechos;
    }

    // normal: divide por ciclo da fonte para que repetições internas também cortem em pausas da voz
    int deslocamento = 0;
    while (deslocamento < secao.compassos) {
        const int nBloco = std::min(fonte->compassos, secao.compassos - deslocamento);
        const int primeiro = fonte->compassoInicio;
        const int ultimo = fonte->compassoInicio + nBloco - 1;
        std::vector<int> origens = {primeiro - 1};
        for (int o = primeiro; o <= ultimo; ++o) origens.push_back(o);
        origens.push_back(ultimo + 1);
        const int iniBloco = inicio + deslocamento;
        const Audio buffer = compassosPorOrigem(origens, iniBloco - 1, transpor, TipoDeStem::vocal);
        const std::int64_t inicioBuffer = grade_.amostra(iniBloco - 1);
        const std::int64_t comeco = grade_.amostra(iniBloco) - inicioBuffer;
        const std::int64_t fim = grade_.amostra(iniBloco + nBloco) - inicioBuffer;
        const CorteDeVocal corte = pausas_.aparar(buffer, comeco, fim, compasso / 4, compasso, compasso);
        trechos.push_back(TrechoDeVocal{inicioBuffer, recortar(buffer, corte), inicioBuffer + corte.cabeca, inicioBuffer + corte.cauda, false});
        deslocamento += nBloco;
    }
    return trechos;
}

// ---------- orquestração (Algoritmo 3) ----------

ResultadoDoRender Renderizador::executar() {
    try {
        verificarCancelamento();
        const std::string estilo(nome(plano_.kit));
        if (std::ranges::any_of(entrada_.samples, [](const Audio *s) { return s != nullptr; })) {
            const Audio *amostras[4] = {entrada_.samples[0], entrada_.samples[1], entrada_.samples[2], entrada_.samples[3]};
            kit_ = sintese::kit_com_samples(estilo, amostras, SR_MIX);
        } else {
            kit_ = sintese::kit_sintetizado(estilo, SR_MIX);
        }
        silabas_.tonalidade = tom_;

        const std::int64_t fimMusical = grade_.amostra(plano_.totalCompassos());
        const std::int64_t n = fimMusical + CAUDA;
        std::size_t nCamadas = 0;
        for (const auto &s : plano_.secoes) nCamadas += s.sintes.size();
        // as flags do grave (tarefas 34.1 e 34.4) e os 4 buses vivos a mais com elas: as cópias da bateria, do baixo e do 808 e a música com
        // as flags. Fora do funk, a pegada não satura, e a F-GRAVE-SAT-MULTIBANDA não muda nada.
        const bool duck = opcoes_.flags.ligada(flags::F_GRAVE_DUCK);
        const bool saturacao = plano_.kit == Kit::funk && opcoes_.flags.ligada(flags::F_GRAVE_SAT_MULTIBANDA);
        // F-BAIXO-ROBUSTO (tarefa 36.11): o baixo e o 808 com as notas corrigidas são uma segunda programação, que segue o caminho do grave com
        // as flags: os ganhos dos outros buses saem do baixo sem a flag, e o baixo com a flag vai à saída e ao master (2 buses vivos a mais)
        const bool baixoRobusto = opcoes_.flags.ligada(flags::F_BAIXO_ROBUSTO) && opcoes_.notasDoBaixoComFlags.has_value();
        // F-TOM-CONFIANCA (tarefa 36.13): a escala dos graus muda o baixo (pelo mesmo caminho da F-BAIXO-ROBUSTO), os sintes e os chops, que são
        // programados duas vezes: sem a flag para os ganhos e a música dos ganhos, com a flag para a saída e o master
        const bool tomConfianca = opcoes_.flags.ligada(flags::F_TOM_CONFIANCA) && opcoes_.escalaComFlags.has_value();
        // F-AFINACAO-REFERENCIA (tarefa 36.15): a síntese do baixo, dos sintes e dos chops sobe com a afinação de referência, pela mesma segunda
        // programação das flags harmônicas
        const bool afinacao = opcoes_.flags.ligada(flags::F_AFINACAO_REFERENCIA) && opcoes_.desvioDaAfinacao.has_value();
        // F-HARMONIA-VITERBI (tarefa 47.4): os acordes de meio compasso mudam os sintes com `seguir_original` e as lacunas do baixo, pela mesma
        // segunda programação; os chops seguem a escala, sem acorde, e não mudam
        const bool viterbi = opcoes_.flags.ligada(flags::F_HARMONIA_VITERBI) && opcoes_.acordesDeMeioCompasso.has_value();
        const bool notasComFlags = baixoRobusto || tomConfianca || afinacao || viterbi;
        const bool sintesComFlags = tomConfianca || afinacao || viterbi;
        if (baixoRobusto) {
            analiseDoBaixoComFlags_ = analise_;
            analiseDoBaixoComFlags_->notasBaixo = *opcoes_.notasDoBaixoComFlags;
        }
        const bool graveComFlags = duck || saturacao || notasComFlags;
        // F-VOZ-POR-SECAO (tarefa 34.8): a voz e as camadas novas mudam, e os ganhos delas e dos efeitos saem da música sem a flag; a música que
        // vai ao master é outra, e o envelope da presença e o filtro dela são 2 buses a mais
        const bool vozPorSecao = opcoes_.flags.ligada(flags::F_VOZ_POR_SECAO);
        // F-FX-SEM-SUB (tarefa 34.10): os chops e os sintes sem o sub do molhado são uma cópia a mais, e o filtro outra
        const bool fxSemSub = opcoes_.flags.ligada(flags::F_FX_SEM_SUB);
        // F-BREQUE-COM-CAUDA (tarefa 34.12): o breque cala a música dos ganhos e a que vai ao master, e a cauda entra no fx
        const bool brequeComCauda = opcoes_.flags.ligada(flags::F_BREQUE_COM_CAUDA);
        // F-SWING-VOCAL (tarefa 36.7): a voz ganha o mesmo atraso das semicolcheias ímpares da grade; só o bus vocal muda
        const bool swingVocal = opcoes_.flags.ligada(flags::F_SWING_VOCAL);
        const bool vozMicroQuant = opcoes_.flags.ligada(flags::F_VOZ_MICRO_QUANT);
        // F-CHOPS-LIMITE (tarefa 36.5): os chops com a transposição limitada são uma segunda programação do bus; os chops entram na música que
        // dá os ganhos do fx e da voz, então a versão sem a flag fica para esses ganhos e a com a flag vai à saída e ao master
        const bool chopsLimite = opcoes_.flags.ligada(flags::F_CHOPS_LIMITE);
        const bool chopsPitchNeural = opcoes_.flags.ligada(flags::F_CHOPS_PITCH_NEURAL) && opcoes_.f0VocalNeural.has_value();
        if (chopsPitchNeural) {
            silabasComFlags_.emplace(*entrada_.stems.vocal.audio, SR_MIX, analise_, &*opcoes_.f0VocalNeural);
            silabasComFlags_->tonalidade = tom_;
        }
        const bool chopsComFlagsAtivos = chopsLimite || tomConfianca || afinacao || chopsPitchNeural;  // a segunda programação dos chops (teto, escala, afinação ou pitch neural)
        // F-ESTICAR-OPCOES (tarefa 36.3) e F-ESTICAR-CONTINUO (tarefa 36.1): uma segunda passada do esticamento (no motor R2, ou contínua por
        // região) para a voz, a bateria e a harmonia; a passada sem a flag dá os ganhos dos buses que a flag não declara, e esta vai à saída e
        // ao master
        const bool esticarOpcoes = opcoes_.flags.ligada(flags::F_ESTICAR_OPCOES);
        const bool esticarContinuo = opcoes_.flags.ligada(flags::F_ESTICAR_CONTINUO);
        const bool esticarFlag = esticarOpcoes || esticarContinuo;
        std::vector<std::optional<flags::BrequeDoRender>> breques;
        if (brequeComCauda) breques = flags::brequesDoRender(plano_, opcoes_.breque);
        // F-SAT-NEURAL (tarefa 47.9): o modelo satura a bateria e o baixo que vão à saída e ao master (a música dos ganhos fica sem a flag), e o
        // mix antes do master; no funk, no lugar da pegada multibanda da F-GRAVE-SAT-MULTIBANDA em cada bus que ele satura
        const auto &satNeural = opcoes_.saturacaoNeural;
        const bool satBateria = satNeural && satNeural->plano.bateria;
        const bool satBaixo = satNeural && satNeural->plano.baixo;
        const bool satGrave = satBateria || satBaixo;
        const bool bateriaPecasAtivo = opcoes_.flags.ligada(flags::F_BATERIA_PECAS) &&
                                       std::ranges::any_of(opcoes_.bateriaPecas, [](const auto &p) { return p.has_value(); });
        // F-COMP-ESTUDIO e F-REVERB-ESTUDIO: compressor multi-circuito (bateria funk, chops, vocal, master) e reverb FDN de 8 caminhos
        // (vocal, chops, sintes, breque); a música sem as flags segue intacta para preservar os ganhos dos buses não declarados (Prop. 28)
        const bool compEstudio = opcoes_.flags.ligada(flags::F_COMP_ESTUDIO);
        const bool reverbEstudio = opcoes_.flags.ligada(flags::F_REVERB_ESTUDIO);
        const flags::ReverbDoPlano reverbEstudioPadrao;
        const flags::ReverbDoPlano *cfgReverb = reverbEstudio
            ? (opcoes_.reverbEstudio ? &*opcoes_.reverbEstudio : &reverbEstudioPadrao)
            : nullptr;
        const bool bateriaCompFunk = plano_.kit == Kit::funk && compEstudio;
        const bool chopsSegundaPassada = chopsComFlagsAtivos || compEstudio || reverbEstudio;
        const bool sintesSegundaPassada = sintesComFlags || reverbEstudio;
        std::vector<std::array<bool, 4>> mapaPecas;
        if (bateriaPecasAtivo) {
            mapaPecas.resize(plano_.secoes.size());
            for (std::size_t i = 0; i < plano_.secoes.size() && i < opcoes_.bateriaPecas.size(); ++i) {
                if (opcoes_.bateriaPecas[i]) mapaPecas[i] = opcoes_.bateriaPecas[i]->pecas;
            }
        }
        const bool outraMusica = graveComFlags || vozPorSecao || fxSemSub || chopsSegundaPassada || esticarFlag ||
                                 sintesSegundaPassada || satGrave || bateriaPecasAtivo || bateriaCompFunk;
        // tarefa 48.1: os sub-buses espaciais só existem quando algum é pedido; são 10 buses vivos a mais (os 2 aéreos acompanhados, a cauda
        // da voz, as 6 cópias de instrumento e o seco)
        const bool espacial = std::ranges::any_of(SUB_BUSES_ESPACIAIS, [&](std::string_view nome) {
            return std::ranges::find(opcoes_.buses, nome) != opcoes_.buses.end();
        });
        conferirMemoria(n, nCamadas + (graveComFlags ? 4 : 0) + (bateriaCompFunk && !graveComFlags ? 1 : 0) +
                               (vozPorSecao ? 2 : 0) + (fxSemSub ? 2 : 0) + (chopsSegundaPassada ? 1 : 0) +
                               (esticarFlag ? 4 : 0) + (notasComFlags ? 2 : 0) + (sintesComFlags ? nCamadas : 0) +
                               (reverbEstudio && !sintesComFlags ? 1 : 0) + (satGrave ? 1 : 0) +
                               (bateriaPecasAtivo && !esticarFlag ? 1 : 0) + (espacial ? 10 : 0));

        etapa_ = "esticar os compassos";
        ContextoDeEsticamento ctxEsticamento;
        ctxEsticamento.cancelamento = contexto_.cancelamento;
        ctxEsticamento.progresso = contexto_.progresso;
        ctxEsticamento.pool = contexto_.pool;
        ctxEsticamento.progressoFaixa = 0.4;
        esticados_ = prepararEsticamentos(chavesNecessarias(plano_, analise_, grade_, entrada_.stems, bateriaPecasAtivo ? &mapaPecas : nullptr),
                                          analise_, entrada_.stems, *cache_, ctxEsticamento, SR_MIX);

        etapa_ = "reservar os buses do render";
        Audio vocal = estereoZerado(n), bateria = estereoZerado(n), bateriaOriginal = estereoZerado(n), baixo = estereoZerado(n),
              baixo808 = estereoZerado(n), harmonia = estereoZerado(n), chops = estereoZerado(n), fx = estereoZerado(n);
        // F-CHOPS-LIMITE (36.5) e F-TOM-CONFIANCA (36.13): os chops com a transposição limitada ou com a escala da flag, a versão que vai à saída
        // e ao master
        Audio chopsComFlags;
        if (chopsComFlagsAtivos) chopsComFlags = estereoZerado(n);
        std::vector<std::pair<Instrumento, Audio>> camadasComFlags;  // F-TOM-CONFIANCA (36.13): os sintes com a escala da flag
        Audio baixoNotasComFlags, baixo808NotasComFlags;  // F-BAIXO-ROBUSTO (36.11): o baixo e o 808 com as notas corrigidas
        if (notasComFlags) {
            baixoNotasComFlags = estereoZerado(n);
            baixo808NotasComFlags = estereoZerado(n);
        }
        std::vector<std::pair<Instrumento, Audio>> camadas;  // ordem de inserção
        // tarefa 48.1: os aéreos acompanhados. A bateria original que vai à saída é a da segunda passada quando o esticamento com a flag ou as
        // peças montam outra; senão, a desta passada.
        const bool bateriaOriginalDaSegundaPassada = esticarFlag || bateriaPecasAtivo;
        Audio aereosProgramados, aereosOriginais;
        if (espacial) {
            aereosProgramados = estereoZerado(n);
            aereosOriginais = estereoZerado(n);
            aereosProgramados_ = &aereosProgramados;
            if (!bateriaOriginalDaSegundaPassada) aereosOriginais_ = &aereosOriginais;
        }
        std::vector<std::int64_t> kicks;
        std::vector<std::vector<std::int64_t>> kicksPorSecao;  // os mesmos kicks, por seção, para a F-GRAVE-DUCK (tarefa 34.1)
        std::vector<TrechoDeVocal> trechosVocal;

        // ABI 9 (F-SONS-DO-CATALOGO): prepara os loops da tabela só quando a flag está ligada e há itens.
        // Sem a flag (e com num_loops == 0), nada extra roda e os bits ficam idênticos (Requisito 14.12).
        const bool sonsDoCatalogoAtivo = opcoes_.flags.ligada(flags::F_SONS_DO_CATALOGO);
        std::unordered_map<std::string, Audio> loopsProntos;
        std::unordered_map<std::string, const LoopDoCatalogo *> tabelaLoops;
        if (sonsDoCatalogoAtivo && !entrada_.loops.empty()) {
            const std::int64_t amostrasPorCompasso = grade_.amostra(1) - grade_.amostra(0);
            for (const auto &loop : entrada_.loops) {
                if (!loop.audio || loop.audio->amostras <= 0 || loop.compassos <= 0 || loop.ganho <= 0.0) continue;
                tabelaLoops.emplace(loop.id, &loop);
                const std::int64_t alvo = static_cast<std::int64_t>(loop.compassos) * amostrasPorCompasso;
                if (alvo <= 0) continue;
                const double fator = static_cast<double>(loop.audio->amostras) / static_cast<double>(alvo);
                if (!std::isfinite(fator) || fator < 0.4 || fator > 2.5) continue;
                const TipoDeStem tipoStretch = (loop.papel == flags::PapelDoLoop::percussao || loop.papel == flags::PapelDoLoop::bateria)
                                                   ? TipoDeStem::bateria
                                                   : TipoDeStem::harmonia;
                Audio esticado = timeStretch(*loop.audio, SR_MIX, fator, loop.semitons, opcoesTimeStretchPorStem(tipoStretch));
                Audio ajustado = estereoZerado(alvo);
                const std::int64_t copiar = std::min(esticado.amostras, alvo);
                for (int32_t c = 0; c < 2; ++c) {
                    const int32_t srcC = std::min(c, esticado.canais - 1);
                    if (copiar > 0) std::copy_n(esticado.canal(srcC), static_cast<std::size_t>(copiar), ajustado.canal(c));
                }
                loopsProntos.emplace(loop.id, std::move(ajustado));
            }
        }
        // Cache de loops filtrados por (id, papel efetivo) para que cada papel aplique o próprio HPF (Requisito 14.6).
        std::map<std::pair<std::string, int>, Audio> loopsFiltrados;
        const auto obterLoopFiltrado = [&](const std::string &id, flags::PapelDoLoop papel) -> const Audio * {
            const auto chave = std::make_pair(id, static_cast<int>(papel));
            if (auto it = loopsFiltrados.find(chave); it != loopsFiltrados.end()) return &it->second;
            auto itBase = loopsProntos.find(id);
            if (itBase == loopsProntos.end()) return nullptr;
            const double corteHPFHz = [&]() {
                switch (papel) {
                case flags::PapelDoLoop::percussao: return 220.0;
                case flags::PapelDoLoop::bateria: return 30.0;
                case flags::PapelDoLoop::baixo: return 30.0;
                case flags::PapelDoLoop::harmonico: return 200.0;
                case flags::PapelDoLoop::textura: return 180.0;
                }
                return 200.0;
            }();
            Audio filtrado = filtroPassaAltaDeQuartaOrdem(itBase->second, corteHPFHz, SR_MIX);
            auto [inserido, ok] = loopsFiltrados.emplace(chave, std::move(filtrado));
            return &inserido->second;
        };
        // Soma um loop repetido a cada `compassosDoLoop` dentro da seção, com fade de 5 ms só no início do primeiro bloco
        // e no corte do fim da seção (Requisitos 14.4, 14.7 e 14.8).
        const auto colocarLoopNaSecao = [&](const Audio &loopPronto, int compassosDoLoop, int inicioCompasso, int compassosDaSecao,
                                            Audio &destino, double ganhoTotal, Audio *espelho) {
            const int passo = std::max(1, compassosDoLoop);
            const std::int64_t inicioSecao = grade_.amostra(inicioCompasso);
            const std::int64_t fimDaSecao = grade_.amostra(inicioCompasso + compassosDaSecao);
            const std::int64_t duracaoSecao = fimDaSecao - inicioSecao;
            if (duracaoSecao <= 0 || loopPronto.amostras <= 0) return;
            const std::int64_t fade = std::min<std::int64_t>(static_cast<std::int64_t>(std::llround(0.005 * SR_MIX)), duracaoSecao / 2);
            const float ganhoF = static_cast<float>(ganhoTotal);
            for (int k = 0; k < compassosDaSecao; k += passo) {
                const std::int64_t pos = grade_.amostra(inicioCompasso + k);
                const std::int64_t limite = std::min<std::int64_t>(loopPronto.amostras, fimDaSecao - pos);
                if (limite <= 0) break;
                const std::int64_t maxOut = std::min<std::int64_t>(limite, destino.amostras - pos);
                for (int32_t c = 0; c < destino.canais; ++c) {
                    const int32_t srcC = std::min(c, loopPronto.canais - 1);
                    const float *src = loopPronto.canal(srcC);
                    float *dst = destino.canal(c) + pos;
                    float *esp = (espelho && c < espelho->canais) ? (espelho->canal(c) + pos) : nullptr;
                    for (std::int64_t i = 0; i < maxOut; ++i) {
                        const std::int64_t relSecao = (pos + i) - inicioSecao;
                        float env = 1.0f;
                        if (fade > 1) {
                            if (relSecao < fade) {
                                env = std::min(env, static_cast<float>(relSecao) / static_cast<float>(fade - 1));
                            }
                            const std::int64_t ateFim = (duracaoSecao - 1) - relSecao;
                            if (ateFim < fade) {
                                env = std::min(env, static_cast<float>(ateFim) / static_cast<float>(fade - 1));
                            }
                        }
                        const float amostra = src[i] * ganhoF * env;
                        dst[i] += amostra;
                        if (esp) esp[i] += amostra;
                    }
                }
            }
        };

        etapa_ = "programar as seções";
        int inicio = 0;
        int indiceDaSecao = 0;
        for (const auto &secao : plano_.secoes) {
            verificarCancelamento();
            resultado_.marcos.push_back(Marco{secao.nome, static_cast<double>(grade_.amostra(inicio)) / SR_MIX, secao.compassos,
                                              secao.fonte.empty() ? "-" : secao.fonte, std::string(nome(secao.vocal))});
            for (auto &t : trechosDeVocal(secao, inicio)) {
                t.secao = indiceDaSecao;
                trechosVocal.push_back(std::move(t));
            }
            if (secao.bateriaOriginal) colocarBateriaOriginal(secao, inicio, bateriaOriginal);
            if (secao.harmoniaOriginal) colocarHarmonia(secao, inicio, harmonia);
            kicksPorSecao.push_back(programarBateria(secao, inicio, bateria, indiceDaSecao));
            kicks.insert(kicks.end(), kicksPorSecao.back().begin(), kicksPorSecao.back().end());
            if (sonsDoCatalogoAtivo && static_cast<std::size_t>(indiceDaSecao) < opcoes_.loopsDoPlano.size()) {
                for (const auto &item : opcoes_.loopsDoPlano[static_cast<std::size_t>(indiceDaSecao)].itens) {
                    auto itTab = tabelaLoops.find(item.id);
                    if (itTab == tabelaLoops.end()) continue;
                    const LoopDoCatalogo &info = *itTab->second;
                    const flags::PapelDoLoop papel = item.papel.value_or(info.papel);
                    const Audio *audioLoop = obterLoopFiltrado(item.id, papel);
                    if (!audioLoop) continue;
                    const double ganhoTotal = info.ganho * item.volume;
                    switch (papel) {
                    case flags::PapelDoLoop::percussao:
                    case flags::PapelDoLoop::bateria:
                        colocarLoopNaSecao(*audioLoop, info.compassos, inicio, secao.compassos, bateria, ganhoTotal, aereosProgramados_);
                        break;
                    case flags::PapelDoLoop::baixo:
                        colocarLoopNaSecao(*audioLoop, info.compassos, inicio, secao.compassos, baixo, ganhoTotal, nullptr);
                        if (notasComFlags) {
                            colocarLoopNaSecao(*audioLoop, info.compassos, inicio, secao.compassos, baixoNotasComFlags, ganhoTotal, nullptr);
                        }
                        break;
                    case flags::PapelDoLoop::harmonico:
                    case flags::PapelDoLoop::textura: {
                        auto it = std::ranges::find_if(camadas, [&](const auto &par) { return par.first == Instrumento::pad; });
                        if (it == camadas.end()) it = camadas.emplace(camadas.end(), Instrumento::pad, estereoZerado(n));
                        colocarLoopNaSecao(*audioLoop, info.compassos, inicio, secao.compassos, it->second, ganhoTotal, nullptr);
                        if (sintesComFlags) {
                            auto comFlags = std::ranges::find_if(camadasComFlags, [&](const auto &par) { return par.first == Instrumento::pad; });
                            if (comFlags == camadasComFlags.end()) {
                                comFlags = camadasComFlags.emplace(camadasComFlags.end(), Instrumento::pad, estereoZerado(n));
                            }
                            colocarLoopNaSecao(*audioLoop, info.compassos, inicio, secao.compassos, comFlags->second, ganhoTotal, nullptr);
                        }
                        break;
                    }
                    }
                }
            }
            if (secao.chops) {
                programarChops(secao, inicio, chops);
                if (chopsComFlagsAtivos) {
                    programarChops(secao, inicio, chopsComFlags, chopsLimite ? calibraveis::CHOPS_LIMITE_SEMITONS : 12.0, chopsLimite,
                                   tomConfianca || afinacao || chopsPitchNeural);
                }
            }
            for (const auto &camada : secao.sintes) {
                auto it = std::ranges::find_if(camadas, [&](const auto &par) { return par.first == camada.instrumento; });
                if (it == camadas.end()) it = camadas.emplace(camadas.end(), camada.instrumento, estereoZerado(n));
                programarSinte(camada, secao, inicio, it->second, false, indiceDaSecao);
                if (sintesComFlags) {
                    auto comFlags = std::ranges::find_if(camadasComFlags, [&](const auto &par) { return par.first == camada.instrumento; });
                    if (comFlags == camadasComFlags.end()) comFlags = camadasComFlags.emplace(camadasComFlags.end(), camada.instrumento, estereoZerado(n));
                    programarSinte(camada, secao, inicio, comFlags->second, true, indiceDaSecao);
                }
            }
            // paleta 2 (F-PALETA-2, tarefa 46.8b): o gate rítmico corta a harmonia e os sintes da seção antes do tratamento (o eco e o reverb dos
            // sintes ficam por cima do corte)
            if (std::ranges::find(secao.fx, Efeito::gateRitmico) != secao.fx.end()) {
                flags::gateRitmico(harmonia, grade_, inicio, secao.compassos, SR_MIX);
                for (auto &par : camadas) flags::gateRitmico(par.second, grade_, inicio, secao.compassos, SR_MIX);
                for (auto &par : camadasComFlags) flags::gateRitmico(par.second, grade_, inicio, secao.compassos, SR_MIX);
            }
            programarBaixo(secao, inicio, secao.baixo.timbre == TimbreDoBaixo::b808 ? baixo808 : baixo, plano_.kit == Kit::funk, false,
                           indiceDaSecao);
            if (notasComFlags) {
                programarBaixo(secao, inicio, secao.baixo.timbre == TimbreDoBaixo::b808 ? baixo808NotasComFlags : baixoNotasComFlags,
                               plano_.kit == Kit::funk, true, indiceDaSecao);
            }
            inicio += secao.compassos;
            ++indiceDaSecao;
            informar(0.4 + 0.3 * inicio / plano_.totalCompassos(), "Renderizando " + secao.nome);
        }
        aereosProgramados_ = nullptr;
        aereosOriginais_ = nullptr;

        etapa_ = "mixar";
        const std::int64_t compasso = grade_.amostra(1) - grade_.amostra(0);

        // F-ESTICAR-OPCOES (tarefa 36.3) e F-ESTICAR-CONTINUO (tarefa 36.1): a segunda passada do esticamento, nos buses da voz, da bateria
        // original e da harmonia. Opções: o mapa do R2 (esticadosComFlags_). Contínuo: a passada por região (esticarContinuo_). Em ambos, os
        // cortes da voz não entram no resultado_ (passagem com a flag), e os chops seguem no R3 do compasso a compasso.
        Audio vocalComFlags, bateriaOriginalComFlags, harmoniaComFlags;
        // os começos dos trechos da voz desta passada, para os ganhos por seção (F-VOZ-POR-SECAO) dela: saem do áudio esticado (as pausas), então
        // podem não ser os da primeira passada; guardam-se só eles, não os trechos
        std::vector<flags::InicioDeTrecho> iniciosComFlags;
        if (esticarFlag) {
            etapa_ = "esticar os compassos (com a flag)";
            if (esticarOpcoes) {
                ContextoDeEsticamento ctxWf;
                ctxWf.cancelamento = contexto_.cancelamento;
                ctxWf.pool = contexto_.pool;
                CacheDeCompassos cacheWf;
                esticadosComFlags_ =
                    prepararEsticamentos(chavesNecessarias(plano_, analise_, grade_, entrada_.stems, bateriaPecasAtivo ? &mapaPecas : nullptr),
                                         analise_, entrada_.stems, cacheWf, ctxWf, SR_MIX, true);
                esticarComFlags_ = true;
            }
            esticarContinuo_ = esticarContinuo;
            registrarCortes_ = false;
            if (espacial) aereosOriginais_ = &aereosOriginais;  // tarefa 48.1: esta é a bateria original que vai à saída
            vocalComFlags = estereoZerado(n);
            bateriaOriginalComFlags = estereoZerado(n);
            harmoniaComFlags = estereoZerado(n);
            std::vector<TrechoDeVocal> trechosComFlags;
            int inicioWf = 0;
            int secaoWf = 0;
            for (const auto &secao : plano_.secoes) {
                verificarCancelamento();
                for (auto &t : trechosDeVocal(secao, inicioWf)) {
                    t.secao = secaoWf;
                    trechosComFlags.push_back(std::move(t));
                }
                if (bateriaPecasAtivo && static_cast<std::size_t>(secaoWf) < opcoes_.bateriaPecas.size() &&
                    opcoes_.bateriaPecas[static_cast<std::size_t>(secaoWf)]) {
                    colocarBateriaPecas(secao, *opcoes_.bateriaPecas[static_cast<std::size_t>(secaoWf)], inicioWf, bateriaOriginalComFlags);
                } else if (secao.bateriaOriginal) {
                    colocarBateriaOriginal(secao, inicioWf, bateriaOriginalComFlags);
                }
                if (secao.harmoniaOriginal) colocarHarmonia(secao, inicioWf, harmoniaComFlags);
                if (std::ranges::find(secao.fx, Efeito::gateRitmico) != secao.fx.end()) {
                    flags::gateRitmico(harmoniaComFlags, grade_, inicioWf, secao.compassos, SR_MIX);  // paleta 2, como na primeira passada
                }
                inicioWf += secao.compassos;
                ++secaoWf;
            }
            for (const auto &t : resolverSobreposicoes(std::move(trechosComFlags), compasso)) {
                somar(vocalComFlags, t.posicao, t.audio);
                iniciosComFlags.push_back({t.inicioSom, t.secao});
            }
            esticarComFlags_ = false;
            esticarContinuo_ = false;
            registrarCortes_ = true;
            aereosOriginais_ = nullptr;
        } else if (bateriaPecasAtivo) {
            bateriaOriginalComFlags = estereoZerado(n);
            if (espacial) aereosOriginais_ = &aereosOriginais;  // tarefa 48.1: esta é a bateria original que vai à saída
            int inicioPecas = 0;
            for (std::size_t sIdx = 0; sIdx < plano_.secoes.size(); ++sIdx) {
                verificarCancelamento();
                const auto &secao = plano_.secoes[sIdx];
                if (sIdx < opcoes_.bateriaPecas.size() && opcoes_.bateriaPecas[sIdx]) {
                    colocarBateriaPecas(secao, *opcoes_.bateriaPecas[sIdx], inicioPecas, bateriaOriginalComFlags);
                } else if (secao.bateriaOriginal) {
                    colocarBateriaOriginal(secao, inicioPecas, bateriaOriginalComFlags);
                }
                inicioPecas += secao.compassos;
            }
            aereosOriginais_ = nullptr;
        }

        resultado_.sobreposicoes.push_back(resolverSobreposicoes(std::move(trechosVocal), compasso));
        for (const auto &t : resultado_.sobreposicoes.back()) somar(vocal, t.posicao, t.audio);
        // F-VOZ-POR-SECAO (34.8): onde a voz seca, antes do tratamento e do reverb, está ativa, a presença das camadas novas abaixa
        std::vector<float> ganhoDaPresenca;
        if (vozPorSecao) ganhoDaPresenca = flags::ganhoDaPresenca(vocal, SR_MIX);
        const bool funk = plano_.kit == Kit::funk;
        // F-GRAVE-DUCK (34.1) muda o baixo, e F-GRAVE-SAT-MULTIBANDA (34.4) muda a bateria e o baixo. O grave sem as flags sai como sempre e dá
        // os ganhos dos outros buses, para cada flag só mudar o que declara (Propriedade 28); o grave com as flags sai de cópias da bateria, do
        // baixo e do 808 feitas antes do bombeado e da pegada.
        // F-BAIXO-ROBUSTO (36.11): aqui o baixo e o 808 com as flags são os da segunda programação, com as notas corrigidas, e não cópias.
        Audio bateriaComFlags, baixoComFlags, baixo808ComFlags;
        if (graveComFlags) {
            baixoComFlags = notasComFlags ? std::move(baixoNotasComFlags) : baixo;
            if (notasComFlags) {
                baixo808ComFlags = std::move(baixo808NotasComFlags);
            } else if (!funk || saturacao) {
                baixo808ComFlags = baixo808;
            }
        }
        if (saturacao || bateriaCompFunk) bateriaComFlags = bateria;
        multiplicarPorEnvelope(baixo, sidechain(kicks, n, SR_MIX));
        if (funk) {
            auto par = pegadaDeFunk(bateria, baixo808, SR_MIX);
            bateria = std::move(par.first);
            baixo808 = std::move(par.second);
        } else if (temSom(baixo808) && !kicks.empty()) {
            // no house/big room/garage, o 808 dá espaço ao kick para não embolar o sub-grave
            multiplicarPorEnvelope(baixo808, sidechain(kicks, n, SR_MIX, SIDECHAIN_808_PROFUNDIDADE, SIDECHAIN_808_RECUPERACAO_S));
        }
        if (graveComFlags) {
            std::optional<flags::EnvelopesDoGrave> envelopes;
            if (duck) envelopes = flags::envelopesDoGrave(plano_, opcoes_.grave, kicksPorSecao, n, SR_MIX);
            if (envelopes) {
                multiplicarPorEnvelope(baixoComFlags, envelopes->baixo);
            } else {
                multiplicarPorEnvelope(baixoComFlags, sidechain(kicks, n, SR_MIX));
            }
            if (funk) {
                if (saturacao) {
                    // a pegada com a saturação só acima do crossover, cada bus com a energia da pegada sem a flag
                    auto par = flags::pegadaMultibanda(bateriaComFlags, baixo808ComFlags, bateria, baixo808, SR_MIX, compEstudio);
                    // F-SAT-NEURAL (47.9): no bus que o modelo satura, a pegada fica a de sempre, e a saturação a mais é só a do modelo
                    bateriaComFlags = satBateria ? (bateriaCompFunk ? pegadaDaBateriaDeFunk(bateriaComFlags, true) : bateria)
                                                 : std::move(par.first);
                    baixo808ComFlags = satBaixo ? baixo808 : std::move(par.second);
                } else {
                    if (bateriaCompFunk) bateriaComFlags = pegadaDaBateriaDeFunk(bateriaComFlags, true);
                    if (notasComFlags) {
                        baixo808ComFlags = pegadaDo808DeFunk(baixo808ComFlags, SR_MIX);  // a pegada de sempre, no 808 com as notas corrigidas
                    } else {
                        baixo808ComFlags = baixo808;  // sem a saturação da flag, a pegada do funk é a de sempre: o 808 abaixa depois dela
                    }
                }
                if (envelopes) multiplicarPorEnvelope(baixo808ComFlags, envelopes->b808);
            } else if (envelopes && temSom(baixo808ComFlags) && !kicks.empty()) {
                multiplicarPorEnvelope(baixo808ComFlags, envelopes->b808);
            } else if (!envelopes && notasComFlags && temSom(baixo808ComFlags) && !kicks.empty()) {
                // o bombeado de sempre do 808 fora do funk, no 808 com as notas corrigidas
                multiplicarPorEnvelope(baixo808ComFlags, sidechain(kicks, n, SR_MIX, SIDECHAIN_808_PROFUNDIDADE, SIDECHAIN_808_RECUPERACAO_S));
            }
        } else if (bateriaCompFunk) {
            bateriaComFlags = pegadaDaBateriaDeFunk(bateriaComFlags, true);
        }
        verificarCancelamento();

        // F-ESTICAR-OPCOES/CONTINUO e F-BATERIA-PECAS: a bateria programada (com a pegada) para montar a bateria com o original/peças com a flag
        const bool outraBateria = saturacao || bateriaCompFunk;
        const bool outraBateriaOriginal = esticarFlag || bateriaPecasAtivo;
        Audio bateriaParaFlags;
        if (outraBateriaOriginal && !outraBateria) bateriaParaFlags = bateria;

        Audio bateriaMix = somarABateriaOriginal(std::move(bateria), bateriaOriginal);
        Audio baixoMix = somarO808(std::move(baixo), baixo808);
        baixo808 = Audio();
        Audio base = bateriaMix;  // a base e a música sem as flags do grave: os ganhos dos outros buses saem delas
        somarBus(base, baixoMix);
        Audio musica = base;
        Audio musicaComFlags;  // com uma flag do grave, da voz, do esticamento ou das peças de bateria, a música que vai ao master
        Audio bateriaMixComFlags;
        Audio *bateriaQueSai = &bateriaMix;
        if (graveComFlags || outraBateria || outraBateriaOriginal) {
            if (outraBateria || outraBateriaOriginal) {
                bateriaMixComFlags = somarABateriaOriginal(outraBateria ? std::move(bateriaComFlags) : std::move(bateriaParaFlags),
                                                           outraBateriaOriginal ? bateriaOriginalComFlags : bateriaOriginal);
                bateriaQueSai = &bateriaMixComFlags;
            }
            bateriaOriginalComFlags = Audio();
            if (graveComFlags) {
                baixoMix = somarO808(std::move(baixoComFlags), baixo808ComFlags);
                baixo808ComFlags = Audio();
            }
        }
        // F-SAT-NEURAL (47.9): a bateria e o baixo que saem, com as outras flags, passam pelo modelo; os sem a flag já estão em `base`
        if (satBateria) flags::saturarBus(*bateriaQueSai, *satNeural);
        if (satBaixo) flags::saturarBus(baixoMix, *satNeural);
        if (graveComFlags || outraBateria || outraBateriaOriginal || satGrave) {
            musicaComFlags = *bateriaQueSai;
            somarBus(musicaComFlags, baixoMix);
        } else if (outraMusica) {
            musicaComFlags = base;
        }
        bateriaOriginal = Audio();

        std::vector<std::pair<std::string, Audio>> instrumentais;
        instrumentais.reserve(5);
        if (temSom(*bateriaQueSai)) instrumentais.emplace_back("bateria", std::move(*bateriaQueSai));
        if (temSom(baixoMix)) instrumentais.emplace_back("baixo", std::move(baixoMix));
        // a camada sem as flags entra na música que dá os ganhos; a que vai ao bus e ao master é a sem o sub do molhado (`semSub`, da
        // F-FX-SEM-SUB), quando há, e desmascarada (F-VOZ-POR-SECAO)
        const auto somarNasMusicas = [&](Audio &bus, Audio *semSub) {
            somarBus(musica, bus);
            if (semSub) bus = std::move(*semSub);
            if (vozPorSecao) flags::desmascarar(bus, ganhoDaPresenca, SR_MIX);
            if (outraMusica) somarBus(musicaComFlags, bus);
        };
        if (temSom(harmonia)) {
            // o grave fica com o baixo novo: passa-alta de 4ª ordem (o do pedalboard é de 1ª e deixa o baixo original vazar)
            const auto envHarmonia = sidechain(kicks, n, SR_MIX, 0.6, 0.12);  // abre espaço para o kick
            Audio tratada = filtroPassaAltaDeQuartaOrdem(harmonia, 180.0, SR_MIX);
            harmonia = Audio();
            multiplicarPorEnvelope(tratada, envHarmonia);
            const auto ganhoHarmonia = static_cast<float>(ganhoRelativo(tratada, base, funk ? -9.0 : -6.0));
            multiplicarPorEscalar(tratada, ganhoHarmonia);
            // F-ESTICAR-OPCOES/CONTINUO: a harmonia esticada com a flag, com a mesma cadeia e o mesmo ganho da versão sem a flag
            Audio harmoniaWf;
            if (esticarFlag) {
                harmoniaWf = filtroPassaAltaDeQuartaOrdem(harmoniaComFlags, 180.0, SR_MIX);
                harmoniaComFlags = Audio();
                multiplicarPorEnvelope(harmoniaWf, envHarmonia);
                multiplicarPorEscalar(harmoniaWf, ganhoHarmonia);
            }
            somarNasMusicas(tratada, esticarFlag ? &harmoniaWf : nullptr);
            instrumentais.emplace_back("harmonia", std::move(tratada));
        }
        // F-FX-SEM-SUB (tarefa 34.10): os chops e os sintes sem o sub do eco e do reverb, com o ganho da versão sem a flag.
        // F-CHOPS-LIMITE (tarefa 36.5): a versão com a flag sai dos chops com a transposição limitada; o ganho e a música dos ganhos vêm da
        // versão sem a flag, e o fx-sem-sub, quando junto, tira o sub da versão com a flag.
        // F-TOM-CONFIANCA (tarefa 36.13): os chops e os sintes com a escala da flag, do mesmo jeito, com o ganho da versão sem a flag.
        Audio semSub;
        if (temSom(chops)) {
            const bool subDoNf = fxSemSub && !chopsSegundaPassada;  // sem uma segunda passada, o sub sai da própria versão sem a flag
            Audio tratados = tratarChops(chops, grade_, SR_MIX, subDoNf ? &semSub : nullptr);
            if (!chopsSegundaPassada) chops = Audio();
            const auto ganho = static_cast<float>(ganhoRelativo(tratados, base, CHOPS_RELATIVO_LUFS));
            multiplicarPorEscalar(tratados, ganho);
            if (subDoNf) multiplicarPorEscalar(semSub, ganho);
            Audio comFlags;
            if (chopsSegundaPassada) {
                const Audio &fonteChops = chopsComFlagsAtivos ? chopsComFlags : chops;
                comFlags = tratarChops(fonteChops, grade_, SR_MIX, fxSemSub ? &semSub : nullptr, compEstudio, cfgReverb);
                chops = Audio();
                chopsComFlags = Audio();
                multiplicarPorEscalar(comFlags, ganho);
                if (fxSemSub) multiplicarPorEscalar(semSub, ganho);
            }
            Audio *reposicao = chopsSegundaPassada ? (fxSemSub ? &semSub : &comFlags) : (fxSemSub ? &semSub : nullptr);
            somarNasMusicas(tratados, reposicao);
            instrumentais.emplace_back("chops", std::move(tratados));
        }
        if (!camadas.empty()) {
            const bool subDoNf = fxSemSub && !sintesSegundaPassada;
            Audio sintes = tratarSintes(camadas, kicks, subDoNf ? &semSub : nullptr);
            if (!sintesSegundaPassada) camadas.clear();
            const auto ganho = static_cast<float>(ganhoRelativo(sintes, base, SINTES_RELATIVO_LUFS));
            multiplicarPorEscalar(sintes, ganho);
            if (subDoNf) multiplicarPorEscalar(semSub, ganho);
            Audio comFlags;
            if (sintesSegundaPassada) {
                const auto &fonteCamadas = sintesComFlags ? camadasComFlags : camadas;
                comFlags = tratarSintes(fonteCamadas, kicks, fxSemSub ? &semSub : nullptr, cfgReverb);
                camadas.clear();
                camadasComFlags.clear();
                multiplicarPorEscalar(comFlags, ganho);
                if (fxSemSub) multiplicarPorEscalar(semSub, ganho);
            }
            Audio *reposicao = sintesSegundaPassada ? (fxSemSub ? &semSub : &comFlags) : (fxSemSub ? &semSub : nullptr);
            somarNasMusicas(sintes, reposicao);
            instrumentais.emplace_back("sintes", std::move(sintes));
        }
        semSub = Audio();
        verificarCancelamento();

        // tarefa 48.1: os sub-buses espaciais de instrumento, cópias dos buses que saem antes dos efeitos de seção. Os aéreos são o hat e o perc
        // programados (com a pegada do funk) e a parte de cima da bateria original, sem nada abaixo de 120 Hz; o chão é a bateria menos eles.
        std::vector<std::pair<std::string, Audio>> espaciais;
        if (espacial) {
            etapa_ = "montar os sub-buses espaciais";
            for (const auto &par : instrumentais) {
                if (par.first == "bateria") {
                    Audio aereos = funk ? pegadaDaBateriaDeFunk(aereosProgramados, compEstudio) : std::move(aereosProgramados);
                    aereos = somarABateriaOriginal(std::move(aereos), aereosOriginais);
                    aereos = filtroPassaAltaDeQuartaOrdem(aereos, CORTE_FINAL_DOS_AEREOS_HZ, SR_MIX);
                    Audio chao = par.second;
                    subtrairBus(chao, aereos);
                    espaciais.emplace_back("bateria_chao", std::move(chao));
                    espaciais.emplace_back("bateria_aereos", std::move(aereos));
                } else {
                    espaciais.emplace_back(par.first + "_espacial", par.second);
                }
            }
            verificarCancelamento();
        }
        aereosProgramados = Audio();
        aereosOriginais = Audio();
        std::vector<Audio *> copiasEspaciais;
        for (auto &par : espaciais) copiasEspaciais.push_back(&par.second);

        etapa_ = "aplicar os efeitos";
        std::vector<Audio *> busesPausa;
        for (auto &par : instrumentais) busesPausa.push_back(&par.second);
        std::vector<Audio *> outrasMusicas;
        if (outraMusica) outrasMusicas.push_back(&musicaComFlags);
        aplicarEfeitosDeSecao(plano_, grade_, musica, fx, busesPausa, SR_MIX, outrasMusicas,
                              fxSemSub ? calibraveis::FX_SEM_SUB_CROSSOVER_HZ : 0.0, brequeComCauda ? &breques : nullptr, copiasEspaciais,
                              cfgReverb);
        if (temSom(fx) && temSom(musica)) {
            multiplicarPorEscalar(fx, static_cast<float>(std::clamp(ganhoRelativo(fx, musica, -6.0), 0.35, 2.0)));
        }
        if (vozPorSecao && temSom(fx)) flags::desmascarar(fx, ganhoDaPresenca, SR_MIX);
        ganhoDaPresenca = std::vector<float>();
        if (vozMicroQuant) {
            flags::microQuantizarVoz(vocal, plano_, grade_, calibraveis::VOZ_QUANT_MAX_MS, calibraveis::VOZ_QUANT_CAPTURA_MS,
                                     calibraveis::VOZ_QUANT_FORCA);
        }
        // tarefa 48.1: a cauda molhada da voz, acompanhada com os mesmos valores já calculados para a voz (o ganho, os ganhos por seção, o
        // swing e a cadeia de estúdio ligada); o seco é o resíduo, no fim.
        // F-ESTICAR-OPCOES/CONTINUO: a voz desta passada só dá os ganhos (o único e os por seção, contra a música sem a flag); a que vai à
        // saída, e a cauda dela, são as da segunda passada, com a mesma cadeia de tratamento, os mesmos ganhos e o mesmo swing
        Audio caudaVocal;
        vocal = tratarVocal(vocal, plano_, grade_, SR_MIX, espacial && !esticarFlag ? &caudaVocal : nullptr, compEstudio, cfgReverb);
        const double ganhoDaVoz = ganhoRelativo(vocal, musica, funk ? 0.0 : 1.0);
        // F-VOZ-POR-SECAO (34.8): um ganho por seção, contra a música sem a flag, que vale do começo de cada trecho de voz até o seguinte
        std::vector<double> ganhosDaVoz;
        std::vector<flags::InicioDeTrecho> inicios;
        if (vozPorSecao) {
            const double alvo = funk ? calibraveis::VOZ_POR_SECAO_ALVO_FUNK_LU : calibraveis::VOZ_POR_SECAO_ALVO_HOUSE_LU;
            for (const auto &t : resultado_.sobreposicoes.back()) inicios.push_back({t.inicioSom, t.secao});
            ganhosDaVoz = flags::ganhosPorSecao(plano_, grade_, vocal, musica, alvo, ganhoDaVoz);
        }
        if (esticarFlag) {
            if (vozMicroQuant) {
                flags::microQuantizarVoz(vocalComFlags, plano_, grade_, calibraveis::VOZ_QUANT_MAX_MS, calibraveis::VOZ_QUANT_CAPTURA_MS,
                                         calibraveis::VOZ_QUANT_FORCA);
            }
            vocal = tratarVocal(vocalComFlags, plano_, grade_, SR_MIX, espacial ? &caudaVocal : nullptr, compEstudio, cfgReverb);
            vocalComFlags = Audio();
            if (vozPorSecao) inicios = std::move(iniciosComFlags);  // os trechos da voz que sai
        }
        if (vozPorSecao) {
            if (espacial) flags::aplicarGanhosPorTrecho(caudaVocal, inicios, ganhosDaVoz, SR_MIX);
            flags::aplicarGanhosPorTrecho(vocal, std::move(inicios), ganhosDaVoz, SR_MIX);
        } else {
            multiplicarPorEscalar(vocal, static_cast<float>(ganhoDaVoz));
            if (espacial) multiplicarPorEscalar(caudaVocal, static_cast<float>(ganhoDaVoz));
        }
        // F-SWING-VOCAL (tarefa 36.7): o atraso das semicolcheias da voz vem depois do ganho, só no bus vocal (que soma no master)
        if (swingVocal) {
            flags::aplicarSwingNaVoz(vocal, grade_, plano_.totalCompassos(), calibraveis::SWING_VOCAL_FRACAO);
            if (espacial) flags::aplicarSwingNaVoz(caudaVocal, grade_, plano_.totalCompassos(), calibraveis::SWING_VOCAL_FRACAO);
        }
        // F-VOZ-ESTUDIO: cadeia vocal de estúdio (HPF 95 Hz, EQ dinâmico de lama, de-esser split-band e presença/ar) só no bus vocal
        if (opcoes_.flags.ligada(flags::F_VOZ_ESTUDIO)) {
            vocal = flags::processarVozEstudio(vocal, SR_MIX, nullptr, espacial ? &caudaVocal : nullptr);
        }
        Audio mix = vocal;  // vocal_mix + musica + fx, nessa ordem
        somarBus(mix, outraMusica ? musicaComFlags : musica);
        somarBus(mix, fx);
        musica = Audio();
        musicaComFlags = Audio();
        base = Audio();
        verificarCancelamento();

        // F-SAT-NEURAL (47.9): o mix inteiro pelo modelo antes do master, com o RMS de antes
        if (satNeural && satNeural->plano.master) {
            etapa_ = "saturar o master";
            flags::saturarBus(mix, *satNeural);
            verificarCancelamento();
        }

        etapa_ = "masterizar";
        informar(0.8, "Masterizando");
        resultado_.fimMusical = fimMusical;
        // F-MASTER-DINAMICO (tarefa 34.6): o alvo do funk sai de L-MASTER-DINAMICO-LUFS-FUNK, e o limiter tira no máximo L-MASTER-DINAMICO-REDUCAO-MAX-DB
        const bool masterDinamico = opcoes_.flags.ligada(flags::F_MASTER_DINAMICO);
        const bool masterEstudio = opcoes_.flags.ligada(flags::F_MASTER_ESTUDIO);
        resultado_.lufsAlvo = funk ? (masterDinamico ? calibraveis::MASTER_DINAMICO_LUFS_FUNK : -8.0) : -10.0;
        CapturaDoMaster captura;  // só com as métricas v2; a saída do master não muda
        if (masterEstudio) {
            flags::RelatorioMasterEstudio relMaster;
            resultado_.audio = masterizar(std::move(mix), fimMusical, resultado_.lufsAlvo, funk, SR_MIX, opcoes_.metricasV2 ? &captura : nullptr,
                                          masterDinamico, true, opcoes_.masterEstudio ? &*opcoes_.masterEstudio : nullptr, &relMaster, compEstudio);
            resultado_.masterEstudio = std::move(relMaster);
        } else {
            resultado_.audio = masterizar(std::move(mix), fimMusical, resultado_.lufsAlvo, funk, SR_MIX, opcoes_.metricasV2 ? &captura : nullptr,
                                          masterDinamico, false, nullptr, nullptr, compEstudio);
        }

        etapa_ = "medir o render";
        std::vector<std::pair<std::string, Audio>> todos = std::move(instrumentais);
        const bool temVocal = temSom(vocal);
        if (temVocal) todos.emplace_back("vocal", std::move(vocal));
        if (temSom(fx)) todos.emplace_back("fx", std::move(fx));
        if (opcoes_.metricas) {
            Audio somaBase = estereoZerado(resultado_.audio.amostras);
            const Audio *vocalBus = nullptr;
            for (const auto &par : todos) {
                if (par.first == "vocal") {
                    vocalBus = &par.second;
                } else {
                    somarBus(somaBase, par.second);
                }
            }
            resultado_.metricas = medirRender(resultado_.audio, fimMusical, plano_, plano_.bpm, plano_.swing, vocalBus, somaBase, SR_MIX);
        }
        if (opcoes_.metricasV2) {
            etapa_ = "medir as métricas v2";
            informar(0.9, "Medindo as métricas v2");
            v2::EntradaDasMetricasDoRender entradaV2;
            entradaV2.master = &resultado_.audio;
            entradaV2.preLimiter = &captura.preLimiter;
            entradaV2.compensacaoDb = captura.compensacaoDb;
            entradaV2.fimMusical = fimMusical;
            entradaV2.plano = &plano_;
            entradaV2.sr = SR_MIX;
            for (const auto &par : todos) entradaV2.buses.emplace_back(par.first, &par.second);
            resultado_.metricasV2 = v2::medirRender(entradaV2, contexto_.cancelamento).dump();
            captura = CapturaDoMaster();
        }
        // tarefa 48.1: o seco é a voz que sai menos a cauda acompanhada; os sub-buses espaciais só vão ao resultado se pedidos, fora das
        // métricas e de `nomesDosBuses`
        if (espacial) {
            const auto voz = std::ranges::find_if(todos, [](const auto &par) { return par.first == "vocal"; });
            if (voz != todos.end() && caudaVocal.amostras == voz->second.amostras && caudaVocal.canais == voz->second.canais) {
                Audio seco = voz->second;
                subtrairBus(seco, caudaVocal);
                espaciais.emplace_back("vocal_seco", std::move(seco));
                espaciais.emplace_back("vocal_ambiencia", std::move(caudaVocal));
            }
            for (auto &par : espaciais) {
                if (std::ranges::find(opcoes_.buses, par.first) != opcoes_.buses.end()) resultado_.buses.emplace(par.first, std::move(par.second));
            }
            espaciais.clear();
        }
        for (auto &par : todos) {
            resultado_.nomesDosBuses.push_back(par.first);
            if (std::ranges::find(opcoes_.buses, par.first) != opcoes_.buses.end()) resultado_.buses.emplace(par.first, std::move(par.second));
        }
        std::ranges::sort(resultado_.nomesDosBuses);
        informar(1.0, "Render concluído");
        return std::move(resultado_);
    } catch (const std::bad_alloc &) {
        throw ErroDeMemoria("Memória insuficiente para " + etapa_ + ".");
    }
}

ResultadoDoRender renderizar(const Plano &plano, const EntradaDoRender &entrada, const OpcoesDoRender &opcoes,
                             const ContextoDoRender &contexto) {
    if (!entrada.analise || !entrada.stems.vocal.audio) throw ErroDeEntrada("render: falta a análise ou o stem do vocal.");
    if (plano.secoes.empty()) throw ErroDeEntrada("render: o plano não tem seções.");
    Renderizador renderizador(plano, entrada, opcoes, contexto);
    return renderizador.executar();
}

}  // namespace remix
