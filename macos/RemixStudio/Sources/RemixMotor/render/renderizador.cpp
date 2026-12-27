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
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/chops_limite.hpp"
#include "render/flags/chops_pitch_neural.hpp"
#include "render/flags/comp_estudio.hpp"
#include "render/flags/esticar_continuo.hpp"
#include "render/flags/esticar_na_grade.hpp"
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
#include "render/loops_do_catalogo.hpp"
#include "render/renderizador_interno.hpp"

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
constexpr float GANHO_DA_BATERIA_ORIGINAL = 0.9f;

Audio somarABateriaOriginal(Audio bateria, const Audio &original) {
    for (std::int32_t c = 0; c < 2; ++c) {
        for (std::int64_t i = 0; i < bateria.amostras; ++i) bateria.canal(c)[i] = bateria.canal(c)[i] + original.canal(c)[i] * GANHO_DA_BATERIA_ORIGINAL;
    }
    return bateria;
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
        Pausa termina;
        const bool temTermino = primeiraPausa(quieto, f(fim), f(fim + depois), termina);
        // a voz que começou até `antes` (um tempo) antes do fim e segue mais que isso depois dele já é a frase seguinte, adiantada como a
        // anacruse do começo; a que para antes disso é a última palavra, que cai no tempo 1
        if ((!temTermino || termina.first > f(fim + antes)) && ultimaPausa(quieto, f(std::max(cabeca, fim - antes)), f(fim), pausa)) {
            cauda = a(pausa.second);
            rampaCauda = curta;
        } else if (temTermino) {
            cauda = a(termina.first) + inteiro(0.03 * sr_);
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
    OpcoesTimeStretch opcoes = opcoesTimeStretchPorStem(tipo);
    opcoes.semDeriva = opcoes_.flags.ligada(flags::F_ESTICAR_NA_GRADE);
    Audio esticado = timeStretch(trecho, SR_MIX, fator, static_cast<double>(transpor), opcoes);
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
    somar(bus, grade_.amostra(inicio), trecho);
    // tarefa 48.1: sem as peças, os aéreos da bateria original são a banda de cima, por um passa-alta de fase zero (o complemento, por
    // subtração, é o passa-baixa de fase zero correspondente)
    if (aereosOriginais_ && trecho.amostras >= 16) {
        somar(*aereosOriginais_, grade_.amostra(inicio), filtroPassaAltaDeQuartaOrdem(trecho, CORTE_DOS_AEREOS_ORIGINAIS_HZ, SR_MIX));
    }
}

void Renderizador::colocarBateriaPecas(const SecaoDoPlano &secao, const flags::BateriaPecasDaSecao &pecas, int inicio, Audio &bus,
                                       const std::array<double, 4> &volumes) {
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
        if (volumes[p] != 1.0) multiplicarPorEscalar(trecho, static_cast<float>(volumes[p]));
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
        silabas_.tonalidade = tom_;

        const std::int64_t fimMusical = grade_.amostra(plano_.totalCompassos());
        const std::int64_t n = fimMusical + CAUDA;
        // F-TOM-CONFIANCA (tarefa 36.13): a escala dos graus muda os chops, que são programados duas vezes: sem a flag para os ganhos e a música
        // dos ganhos, com a flag para a saída e o master
        const bool tomConfianca = opcoes_.flags.ligada(flags::F_TOM_CONFIANCA) && opcoes_.escalaComFlags.has_value();
        // F-AFINACAO-REFERENCIA (tarefa 36.15): os chops sobem com a afinação de referência, pela mesma segunda programação
        const bool afinacao = opcoes_.flags.ligada(flags::F_AFINACAO_REFERENCIA) && opcoes_.desvioDaAfinacao.has_value();
        // F-VOZ-POR-SECAO (tarefa 34.8): a voz e as camadas novas mudam, e os ganhos delas e dos efeitos saem da música sem a flag; a música que
        // vai ao master é outra, e o envelope da presença e o filtro dela são 2 buses a mais
        const bool vozPorSecao = opcoes_.flags.ligada(flags::F_VOZ_POR_SECAO);
        // Os volumes do plano (loops, batidas, chops e `volumes`): os níveis automáticos saem de uma música de referência com todos em 1, e a que
        // vai à saída e ao master leva os volumes. Sem isso, o nivelamento de um bus desfaria o volume pedido. Com todos em 1, nada muda.
        const auto &volumes = opcoes_.volumesDoPlano;
        const auto foraDeUm = [](const auto &item) { return item.volume != 1.0; };
        const bool instrumentos = opcoes_.flags.ligada(flags::F_INSTRUMENTOS);  // ABI 17: sem a flag ou sem partes, nada roda
        const bool temVolumes =
            std::ranges::any_of(plano_.secoes, [](const auto &s) { return s.chops && s.chops->volume != 1.0; }) ||
            std::ranges::any_of(opcoes_.loopsDoPlano, [&](const auto &s) { return std::ranges::any_of(s.itens, foraDeUm); }) ||
            std::ranges::any_of(opcoes_.batidasDoPlano, [&](const auto &s) { return std::ranges::any_of(s, foraDeUm); }) ||
            (instrumentos && std::ranges::any_of(entrada_.partes, foraDeUm)) ||
            std::ranges::any_of(volumes, [](const auto &v) { return v != flags::VolumesDaSecao{}; });
        const auto volumesDasPecas = [&](std::size_t s) { return s < volumes.size() ? volumes[s].pecas : flags::VolumesDaSecao{}.pecas; };
        // F-FX-SEM-SUB (tarefa 34.10): os chops e os loops harmônicos sem o sub do molhado são uma cópia a mais, e o filtro outra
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
        const bool chopsComFlagsAtivos = chopsLimite || tomConfianca || afinacao || chopsPitchNeural || temVolumes;  // a segunda programação dos chops (teto, escala, afinação, pitch neural ou volumes)
        // F-ESTICAR-CONTINUO (tarefa 36.1): uma segunda passada do esticamento, contínua por região, para a voz, a bateria e a harmonia; a
        // passada sem a flag dá os ganhos dos buses que a flag não declara, e esta vai à saída e ao master
        const bool esticarContinuo = opcoes_.flags.ligada(flags::F_ESTICAR_CONTINUO);
        const bool esticarFlag = esticarContinuo;
        std::vector<std::optional<flags::BrequeDoRender>> breques;
        if (brequeComCauda) breques = flags::brequesDoRender(plano_, opcoes_.breque);
        // F-SAT-NEURAL (tarefa 47.9): o modelo satura a bateria e o baixo que vão à saída e ao master (a música dos ganhos fica sem a flag), e o
        // mix antes do master; no funk, o padrão satura também o baixo, com o sub limpo (sat_neural.cpp)
        const auto &satNeural = opcoes_.saturacaoNeural;
        const bool satBateria = satNeural && satNeural->plano.bateria;
        const bool satBaixo = satNeural && satNeural->plano.baixo;
        const bool satGrave = satBateria || satBaixo;
        const bool bateriaPecasAtivo = opcoes_.flags.ligada(flags::F_BATERIA_PECAS) &&
                                       std::ranges::any_of(opcoes_.bateriaPecas, [](const auto &p) { return p.has_value(); });
        // F-COMP-ESTUDIO e F-REVERB-ESTUDIO: compressor multi-circuito (bateria funk, chops, vocal, master) e reverb FDN de 8 caminhos
        // (vocal, chops, loops harmônicos, breque); a música sem as flags segue intacta para preservar os ganhos dos buses não declarados (Prop. 28)
        const bool compEstudio = opcoes_.flags.ligada(flags::F_COMP_ESTUDIO);
        const bool reverbEstudio = opcoes_.flags.ligada(flags::F_REVERB_ESTUDIO);
        const flags::ReverbDoPlano reverbEstudioPadrao;
        const flags::ReverbDoPlano *cfgReverb = reverbEstudio
            ? (opcoes_.reverbEstudio ? &*opcoes_.reverbEstudio : &reverbEstudioPadrao)
            : nullptr;
        const bool bateriaCompFunk = plano_.kit == Kit::funk && compEstudio;
        const bool chopsSegundaPassada = chopsComFlagsAtivos || compEstudio || reverbEstudio;
        std::vector<std::array<bool, 4>> mapaPecas;
        if (bateriaPecasAtivo) {
            mapaPecas.resize(plano_.secoes.size());
            for (std::size_t i = 0; i < plano_.secoes.size() && i < opcoes_.bateriaPecas.size(); ++i) {
                if (opcoes_.bateriaPecas[i]) mapaPecas[i] = opcoes_.bateriaPecas[i]->pecas;
            }
        }
        const bool outraMusica = vozPorSecao || fxSemSub || chopsSegundaPassada || esticarFlag || reverbEstudio || satGrave || bateriaPecasAtivo ||
                                 bateriaCompFunk || temVolumes;
        // tarefa 48.1: os sub-buses espaciais só existem quando algum é pedido; são 10 buses vivos a mais (os 2 aéreos acompanhados, a cauda
        // da voz, as 6 cópias de instrumento e o seco)
        const bool espacial = std::ranges::any_of(SUB_BUSES_ESPACIAIS, [&](std::string_view nome) {
            return std::ranges::find(opcoes_.buses, nome) != opcoes_.buses.end();
        });
        // escuta ao vivo do editor (ABI 16): as cópias que ela pede, com os efeitos de seção
        const bool paraAEscuta = std::ranges::any_of(SUB_BUSES_DA_ESCUTA, [&](std::string_view nome) {
            return std::ranges::find(opcoes_.buses, nome) != opcoes_.buses.end();
        });
        conferirMemoria(n, static_cast<std::size_t>((bateriaCompFunk ? 1 : 0) + (paraAEscuta ? 3 : 0) + (vozPorSecao ? 2 : 0) + (fxSemSub ? 2 : 0) +
                                                    (chopsSegundaPassada ? 1 : 0) + (esticarFlag ? 4 : 0) + (reverbEstudio ? 1 : 0) + (satGrave ? 1 : 0) + (temVolumes ? 5 : 0) +
                                                    (bateriaPecasAtivo && !esticarFlag ? 1 : 0) + (espacial ? 10 : 0)));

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
              harmonia = estereoZerado(n), sintes = estereoZerado(n), chops = estereoZerado(n), fx = estereoZerado(n);
        // `sintes` leva os loops harmônicos e as texturas; o nome do bus é o de sempre, para os projetos salvos
        // F-CHOPS-LIMITE (36.5) e F-TOM-CONFIANCA (36.13): os chops com a transposição limitada ou com a escala da flag, a versão que vai à saída
        // e ao master
        Audio bateriaComVolumes, baixoComVolumes, sintesComVolumes;  // os loops e as batidas com os volumes do plano, a versão que vai à saída
        if (temVolumes) {
            bateriaComVolumes = estereoZerado(n);
            baixoComVolumes = estereoZerado(n);
            sintesComVolumes = estereoZerado(n);
        }
        Audio chopsComFlags;
        if (chopsComFlagsAtivos) chopsComFlags = estereoZerado(n);
        // tarefa 48.1: os aéreos acompanhados. A bateria original que vai à saída é a da segunda passada quando o esticamento com a flag ou as
        // peças montam outra; senão, a desta passada.
        const bool bateriaOriginalDaSegundaPassada = esticarFlag || bateriaPecasAtivo;
        Audio aereosDosLoops, aereosOriginais;
        if (espacial) {
            aereosDosLoops = estereoZerado(n);
            aereosOriginais = estereoZerado(n);
            if (!bateriaOriginalDaSegundaPassada) aereosOriginais_ = &aereosOriginais;
        }
        std::vector<TrechoDeVocal> trechosVocal;

        // ABI 9 (F-SONS-DO-CATALOGO): prepara os loops da tabela só quando a flag está ligada e há itens.
        // Sem a flag (e com num_loops == 0), nada extra roda e os bits ficam idênticos (Requisito 14.12).
        const bool sonsDoCatalogoAtivo = opcoes_.flags.ligada(flags::F_SONS_DO_CATALOGO);
        std::unordered_map<std::string, Audio> loopsProntos;
        std::unordered_map<std::string, const LoopDoCatalogo *> tabelaLoops;
        if (sonsDoCatalogoAtivo && !entrada_.loops.empty()) {
            for (const auto &loop : entrada_.loops) {
                if (!loop.audio || loop.audio->amostras <= 0 || loop.compassos <= 0 || loop.ganho <= 0.0) continue;
                tabelaLoops.emplace(loop.id, &loop);
                if (auto pronto = esticarLoopDoCatalogo(loop, grade_, opcoes_.flags.ligada(flags::F_ESTICAR_NA_GRADE))) {
                    loopsProntos.emplace(loop.id, std::move(*pronto));
                }
            }
        }
        // Cache de loops filtrados por (id, papel efetivo) para que cada papel aplique o próprio HPF (Requisito 14.6).
        std::map<std::pair<std::string, int>, Audio> loopsFiltrados;
        const auto obterLoopFiltrado = [&](const std::string &id, flags::PapelDoLoop papel) -> const Audio * {
            const auto chave = std::make_pair(id, static_cast<int>(papel));
            if (auto it = loopsFiltrados.find(chave); it != loopsFiltrados.end()) return &it->second;
            auto itBase = loopsProntos.find(id);
            if (itBase == loopsProntos.end()) return nullptr;
            Audio filtrado = filtroPassaAltaDeQuartaOrdem(itBase->second, corteDoLoopHz(papel), SR_MIX);
            auto [inserido, ok] = loopsFiltrados.emplace(chave, std::move(filtrado));
            return &inserido->second;
        };
        // Soma um loop repetido a cada `compassosDoLoop` dentro da seção (ou do intervalo `entra`–`sai` dela), com fade de 5 ms só no início do
        // primeiro bloco e no corte do fim (Requisitos 14.4, 14.7 e 14.8).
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

        // ABI 15: as batidas avulsas (compassos == 0), sem esticamento, já com o corte do grave do papel.
        std::unordered_map<std::string, std::pair<Audio, double>> batidasProntas;
        if (sonsDoCatalogoAtivo) {
            for (const auto &som : entrada_.loops) {
                if (som.compassos != 0 || !som.audio || som.audio->amostras <= 0) continue;
                batidasProntas.emplace(som.id, std::make_pair(filtroPassaAltaDeQuartaOrdem(*som.audio, corteDaBatidaHz(som.papel), SR_MIX), som.ganho));
            }
        }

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
            if (sonsDoCatalogoAtivo && static_cast<std::size_t>(indiceDaSecao) < opcoes_.loopsDoPlano.size()) {
                for (const auto &item : opcoes_.loopsDoPlano[static_cast<std::size_t>(indiceDaSecao)].itens) {
                    auto itTab = tabelaLoops.find(item.id);
                    if (itTab == tabelaLoops.end()) continue;
                    const LoopDoCatalogo &info = *itTab->second;
                    const flags::PapelDoLoop papel = item.papel.value_or(info.papel);
                    const Audio *audioLoop = obterLoopFiltrado(item.id, papel);
                    if (!audioLoop) continue;
                    // `entra` e `sai` recortam a seção; sem eles, o intervalo é a seção inteira
                    const int inicioDoLoop = inicio + item.entra - 1;
                    const int compassosDoLoop = item.sai - item.entra + 1;
                    const auto colocar = [&](Audio &referencia, Audio &comVolumes, Audio *espelho) {
                        if (temVolumes) colocarLoopNaSecao(*audioLoop, info.compassos, inicioDoLoop, compassosDoLoop, referencia, info.ganho, nullptr);
                        colocarLoopNaSecao(*audioLoop, info.compassos, inicioDoLoop, compassosDoLoop, temVolumes ? comVolumes : referencia,
                                           info.ganho * item.volume, espelho);
                    };
                    switch (papel) {
                    case flags::PapelDoLoop::percussao:
                    case flags::PapelDoLoop::bateria:
                        colocar(bateria, bateriaComVolumes, espacial ? &aereosDosLoops : nullptr);
                        break;
                    case flags::PapelDoLoop::baixo:
                        colocar(baixo, baixoComVolumes, nullptr);
                        break;
                    case flags::PapelDoLoop::harmonico:
                    case flags::PapelDoLoop::textura:
                        colocar(sintes, sintesComVolumes, nullptr);
                        break;
                    }
                }
            }
            // a batida soa inteira no bus da bateria, mesmo que a cauda passe do fim da seção
            if (sonsDoCatalogoAtivo && static_cast<std::size_t>(indiceDaSecao) < opcoes_.batidasDoPlano.size()) {
                for (const auto &item : opcoes_.batidasDoPlano[static_cast<std::size_t>(indiceDaSecao)]) {
                    const auto it = batidasProntas.find(item.id);
                    if (it == batidasProntas.end()) continue;
                    const auto &[som, ganho] = it->second;
                    const std::int64_t base = grade_.amostra(inicio + item.compasso - 1);
                    const std::int64_t doCompasso = grade_.amostra(inicio + item.compasso) - base;
                    const std::int64_t pos = base + std::llround((item.tempo - 1.0) / 4.0 * static_cast<double>(doCompasso));
                    const std::int64_t total = std::min(som.amostras, bateria.amostras - pos);
                    const float g = static_cast<float>(ganho * item.volume);
                    for (int32_t c = 0; c < bateria.canais; ++c) {
                        const float *src = som.canal(std::min(c, som.canais - 1));
                        float *dst = bateria.canal(c);
                        float *dstComVolumes = temVolumes ? bateriaComVolumes.canal(c) : nullptr;
                        float *aereo = espacial ? aereosDosLoops.canal(c) : nullptr;
                        for (std::int64_t i = 0; i < total; ++i) {
                            dst[pos + i] += src[i] * (temVolumes ? static_cast<float>(ganho) : g);
                            if (dstComVolumes) dstComVolumes[pos + i] += src[i] * g;
                            if (aereo) aereo[pos + i] += src[i] * g;
                        }
                    }
                }
            }
            // F-INSTRUMENTOS (ABI 17): o som de cada músico começa com a seção e soa inteiro, com a cauda
            if (instrumentos) {
                for (const auto &parte : entrada_.partes) {
                    if (parte.secao != indiceDaSecao) continue;
                    const bool daBateria = parte.bus == flags::BusDoInstrumento::bateria, doBaixo = parte.bus == flags::BusDoInstrumento::baixo;
                    Audio &referencia = daBateria ? bateria : doBaixo ? baixo : sintes;
                    Audio *comVolumes = !temVolumes ? nullptr : daBateria ? &bateriaComVolumes : doBaixo ? &baixoComVolumes : &sintesComVolumes;
                    const std::int64_t pos = grade_.amostra(inicio), total = std::min(parte.audio->amostras, referencia.amostras - pos);
                    const float g = static_cast<float>(parte.volume);
                    for (int32_t c = 0; c < referencia.canais; ++c) {
                        const float *src = parte.audio->canal(std::min(c, parte.audio->canais - 1));
                        float *dst = referencia.canal(c);
                        float *dstComVolumes = comVolumes ? comVolumes->canal(c) : nullptr;
                        float *aereo = espacial && daBateria ? aereosDosLoops.canal(c) : nullptr;
                        for (std::int64_t i = 0; i < total; ++i) {
                            dst[pos + i] += src[i];
                            if (dstComVolumes) dstComVolumes[pos + i] += src[i] * g;
                            if (aereo) aereo[pos + i] += src[i] * g;
                        }
                    }
                }
            }
            if (secao.chops) {
                programarChops(secao, inicio, chops, 12.0, false, false, temVolumes);
                if (chopsComFlagsAtivos) {
                    programarChops(secao, inicio, chopsComFlags, chopsLimite ? calibraveis::CHOPS_LIMITE_SEMITONS : 12.0, chopsLimite,
                                   tomConfianca || afinacao || chopsPitchNeural);
                }
            }
            // paleta 2 (F-PALETA-2, tarefa 46.8b): o gate rítmico corta a harmonia e os loops harmônicos da seção antes do tratamento (o reverb
            // dos loops fica por cima do corte)
            if (std::ranges::find(secao.fx, Efeito::gateRitmico) != secao.fx.end()) {
                flags::gateRitmico(harmonia, grade_, inicio, secao.compassos, SR_MIX);
                flags::gateRitmico(sintes, grade_, inicio, secao.compassos, SR_MIX);
                if (temVolumes) flags::gateRitmico(sintesComVolumes, grade_, inicio, secao.compassos, SR_MIX);
            }
            inicio += secao.compassos;
            ++indiceDaSecao;
            informar(0.4 + 0.3 * inicio / plano_.totalCompassos(), "Renderizando " + secao.nome);
        }
        aereosOriginais_ = nullptr;

        etapa_ = "mixar";
        const std::int64_t compasso = grade_.amostra(1) - grade_.amostra(0);

        // F-ESTICAR-CONTINUO (tarefa 36.1): a segunda passada do esticamento, nos buses da voz, da bateria original e da harmonia, por região
        // (esticarContinuo_). Os cortes da voz não entram no resultado_ (passagem com a flag), e os chops seguem no compasso a compasso.
        Audio vocalComFlags, bateriaOriginalComFlags, harmoniaComFlags;
        // os começos dos trechos da voz desta passada, para os ganhos por seção (F-VOZ-POR-SECAO) dela: saem do áudio esticado (as pausas), então
        // podem não ser os da primeira passada; guardam-se só eles, não os trechos
        std::vector<flags::InicioDeTrecho> iniciosComFlags;
        if (esticarFlag) {
            etapa_ = "esticar os compassos (com a flag)";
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
                    colocarBateriaPecas(secao, *opcoes_.bateriaPecas[static_cast<std::size_t>(secaoWf)], inicioWf, bateriaOriginalComFlags,
                                        volumesDasPecas(static_cast<std::size_t>(secaoWf)));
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
                    colocarBateriaPecas(secao, *opcoes_.bateriaPecas[sIdx], inicioPecas, bateriaOriginalComFlags, volumesDasPecas(sIdx));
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
        // no funk, a pegada da bateria (compressão e saturação) vale para os loops de bateria e de percussão
        Audio bateriaComFlags;
        if (bateriaCompFunk) bateriaComFlags = pegadaDaBateriaDeFunk(temVolumes ? bateriaComVolumes : bateria, true);
        if (funk) bateria = pegadaDaBateriaDeFunk(bateria);
        verificarCancelamento();

        // F-ESTICAR-CONTINUO e F-BATERIA-PECAS: os loops de bateria (com a pegada) para montar a bateria com o original/peças com a flag
        const bool outraBateria = bateriaCompFunk;
        const bool outraBateriaOriginal = esticarFlag || bateriaPecasAtivo || temVolumes;
        if (temVolumes) {
            if (!bateriaOriginalDaSegundaPassada) bateriaOriginalComFlags = bateriaOriginal;
            flags::aplicarVolumesPorSecao(bateriaOriginalComFlags, plano_, grade_, volumes, &flags::VolumesDaSecao::bateria, SR_MIX);
            if (espacial) flags::aplicarVolumesPorSecao(aereosOriginais, plano_, grade_, volumes, &flags::VolumesDaSecao::bateria, SR_MIX);
        }
        Audio bateriaParaFlags;
        if (outraBateriaOriginal && !outraBateria) {
            bateriaParaFlags = !temVolumes ? bateria : funk ? pegadaDaBateriaDeFunk(bateriaComVolumes) : std::move(bateriaComVolumes);
        }
        bateriaComVolumes = Audio();

        std::vector<std::pair<std::string, Audio>> daEscuta;
        if (paraAEscuta) {
            Audio copia = outraBateriaOriginal ? bateriaOriginalComFlags : bateriaOriginal;
            multiplicarPorEscalar(copia, GANHO_DA_BATERIA_ORIGINAL);
            daEscuta.emplace_back("escuta_bateria", std::move(copia));
        }
        Audio bateriaMix = somarABateriaOriginal(std::move(bateria), bateriaOriginal);
        Audio baixoMix = std::move(baixo);
        Audio base = bateriaMix;  // a base e a música sem as flags: os ganhos dos outros buses saem delas
        somarBus(base, baixoMix);
        if (temVolumes) baixoMix = std::move(baixoComVolumes);
        Audio musica = base;
        Audio musicaComFlags;  // com uma flag da voz, do esticamento ou das peças de bateria, a música que vai ao master
        Audio bateriaMixComFlags;
        Audio *bateriaQueSai = &bateriaMix;
        if (outraBateria || outraBateriaOriginal) {
            bateriaMixComFlags = somarABateriaOriginal(outraBateria ? std::move(bateriaComFlags) : std::move(bateriaParaFlags),
                                                       outraBateriaOriginal ? bateriaOriginalComFlags : bateriaOriginal);
            bateriaQueSai = &bateriaMixComFlags;
            bateriaOriginalComFlags = Audio();
        }
        // F-SAT-NEURAL (47.9): a bateria e o baixo que saem, com as outras flags, passam pelo modelo; os sem a flag já estão em `base`
        if (satBateria) flags::saturarBus(*bateriaQueSai, *satNeural);
        if (satBaixo) flags::saturarBus(baixoMix, *satNeural);
        if (outraBateria || outraBateriaOriginal || satGrave) {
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
            // o grave fica com o loop de baixo: passa-alta de 4ª ordem (o do pedalboard é de 1ª e deixa o baixo original vazar)
            Audio tratada = filtroPassaAltaDeQuartaOrdem(harmonia, 180.0, SR_MIX);
            harmonia = Audio();
            const auto ganhoHarmonia = static_cast<float>(ganhoRelativo(tratada, base, funk ? -9.0 : -6.0));
            multiplicarPorEscalar(tratada, ganhoHarmonia);
            // F-ESTICAR-CONTINUO: a harmonia esticada com a flag, com a mesma cadeia e o mesmo ganho da versão sem a flag
            Audio harmoniaWf;
            if (esticarFlag) {
                harmoniaWf = filtroPassaAltaDeQuartaOrdem(harmoniaComFlags, 180.0, SR_MIX);
                harmoniaComFlags = Audio();
                multiplicarPorEscalar(harmoniaWf, ganhoHarmonia);
            }
            if (temVolumes) {
                if (!esticarFlag) harmoniaWf = tratada;
                flags::aplicarVolumesPorSecao(harmoniaWf, plano_, grade_, volumes, &flags::VolumesDaSecao::harmonia, SR_MIX);
            }
            somarNasMusicas(tratada, esticarFlag || temVolumes ? &harmoniaWf : nullptr);
            instrumentais.emplace_back("harmonia", std::move(tratada));
        }
        // F-FX-SEM-SUB (tarefa 34.10): os chops e os loops harmônicos sem o sub do eco e do reverb, com o ganho da versão sem a flag.
        // F-CHOPS-LIMITE (tarefa 36.5): a versão com a flag sai dos chops com a transposição limitada; o ganho e a música dos ganhos vêm da
        // versão sem a flag, e o fx-sem-sub, quando junto, tira o sub da versão com a flag.
        // F-TOM-CONFIANCA (tarefa 36.13): os chops com a escala da flag, do mesmo jeito, com o ganho da versão sem a flag.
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
        if (temSom(sintes)) {
            const bool outraVersao = reverbEstudio || temVolumes;
            const bool subDoNf = fxSemSub && !outraVersao;
            Audio tratados = tratarLoopsHarmonicos(sintes, subDoNf ? &semSub : nullptr);
            const auto ganho = static_cast<float>(ganhoRelativo(tratados, base, SINTES_RELATIVO_LUFS));
            multiplicarPorEscalar(tratados, ganho);
            Audio comFlags;
            if (outraVersao) {
                comFlags = tratarLoopsHarmonicos(temVolumes ? sintesComVolumes : sintes, fxSemSub ? &semSub : nullptr, cfgReverb);
                multiplicarPorEscalar(comFlags, ganho);
            }
            if (fxSemSub) multiplicarPorEscalar(semSub, ganho);
            sintes = Audio();
            sintesComVolumes = Audio();
            somarNasMusicas(tratados, fxSemSub ? &semSub : (outraVersao ? &comFlags : nullptr));
            instrumentais.emplace_back("sintes", std::move(tratados));
        }
        semSub = Audio();
        verificarCancelamento();

        // tarefa 48.1: os sub-buses espaciais de instrumento, cópias dos buses que saem antes dos efeitos de seção. Os aéreos são os loops de
        // bateria e de percussão (com a pegada do funk) e a parte de cima da bateria original, sem nada abaixo de 120 Hz; o chão é a bateria menos eles.
        std::vector<std::pair<std::string, Audio>> espaciais;
        if (espacial) {
            etapa_ = "montar os sub-buses espaciais";
            for (const auto &par : instrumentais) {
                if (par.first == "bateria") {
                    Audio aereos = funk ? pegadaDaBateriaDeFunk(aereosDosLoops, compEstudio) : std::move(aereosDosLoops);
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
        aereosDosLoops = Audio();
        aereosOriginais = Audio();
        std::vector<Audio *> copiasEspaciais;
        for (auto &par : espaciais) copiasEspaciais.push_back(&par.second);
        if (paraAEscuta) {
            for (const auto &par : instrumentais) {
                if (par.first == "harmonia" || par.first == "chops") daEscuta.emplace_back("escuta_" + par.first, par.second);
            }
            for (auto &par : daEscuta) copiasEspaciais.push_back(&par.second);
        }

        etapa_ = "aplicar os efeitos";
        std::vector<Audio *> busesPausa;
        for (auto &par : instrumentais) busesPausa.push_back(&par.second);
        std::vector<Audio *> outrasMusicas;
        if (outraMusica) outrasMusicas.push_back(&musicaComFlags);
        aplicarEfeitosDeSecao(plano_, grade_, musica, fx, busesPausa, SR_MIX, outrasMusicas, brequeComCauda ? &breques : nullptr, copiasEspaciais,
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
        // F-ESTICAR-CONTINUO: a voz desta passada só dá os ganhos (o único e os por seção, contra a música sem a flag); a que vai à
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
            for (std::size_t s = 0; s < ganhosDaVoz.size() && s < volumes.size(); ++s) ganhosDaVoz[s] *= volumes[s].voz;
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
        for (auto &par : daEscuta) {  // fora das métricas e de `nomesDosBuses`, como os espaciais
            if (temSom(par.second) && std::ranges::find(opcoes_.buses, par.first) != opcoes_.buses.end()) {
                resultado_.buses.emplace(par.first, std::move(par.second));
            }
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
