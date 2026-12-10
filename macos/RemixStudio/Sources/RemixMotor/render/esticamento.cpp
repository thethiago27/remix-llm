#include "render/esticamento.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <limits>
#include <ranges>

#include "comum/erros.hpp"
#include "comum/numerico.hpp"
#include "render/programacao.hpp"

namespace remix {
namespace {

bool eSilencio(const Audio &audio) noexcept {
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        const float *p = audio.canal(c);
        for (std::int64_t i = 0; i < audio.amostras; ++i) {
            if (p[i] != 0.0f) return false;
        }
    }
    return true;
}


}  // namespace

IdDoAudio proximoIdDoAudio() noexcept {
    static std::atomic<IdDoAudio> contador{1};
    return contador.fetch_add(1, std::memory_order_relaxed);
}

const Audio *StemsParaEsticar::buscar(IdDoAudio id) const noexcept {
    if (vocal.audio && vocal.id == id) return vocal.audio;
    if (bateria.audio && bateria.id == id) return bateria.audio;
    if (harmonia.audio && harmonia.id == id) return harmonia.audio;
    for (const auto &peca : bateriaPecas) {
        if (peca.audio && peca.id == id) return peca.audio;
    }
    return nullptr;
}

const Audio *StemsParaEsticar::porTipo(TipoDeStem tipo) const noexcept {
    switch (tipo) {
        case TipoDeStem::vocal:    return vocal.audio;
        case TipoDeStem::bateria:  return bateria.audio;
        case TipoDeStem::harmonia: return harmonia.audio;
    }
    return nullptr;
}

Audio fatiarComoNumPy(const Audio &audio, std::int64_t inicio, std::int64_t fim) {
    if (audio.canais <= 0 || audio.amostras < 0 ||
        static_cast<std::size_t>(audio.canais) != audio.dados.size()) {
        throw ErroDeEntrada("fatiarComoNumPy: áudio inválido.");
    }
    const std::int64_t n = audio.amostras;
    if (inicio < 0) inicio += n;
    if (fim < 0) fim += n;
    inicio = std::clamp<std::int64_t>(inicio, 0, n);
    fim = std::clamp<std::int64_t>(fim, 0, n);
    const std::int64_t tamanho = fim > inicio ? (fim - inicio) : 0;
    Audio fatia(audio.canais, tamanho, audio.taxa);
    if (tamanho > 0) {
        for (std::int32_t c = 0; c < audio.canais; ++c) {
            std::memcpy(fatia.canal(c), audio.canal(c) + inicio,
                        static_cast<std::size_t>(tamanho) * sizeof(float));
        }
    }
    return fatia;
}

Audio ajustarTamanho(Audio audio, std::int64_t n) {
    if (n < 0) throw ErroDeEntrada("ajustarTamanho: tamanho negativo.");
    if (audio.canais <= 0 || audio.amostras < 0 ||
        static_cast<std::size_t>(audio.canais) != audio.dados.size()) {
        throw ErroDeEntrada("ajustarTamanho: áudio inválido.");
    }
    if (audio.amostras == n) return audio;
    Audio saida(audio.canais, n, audio.taxa);  // zerado
    const std::int64_t copiar = std::min(audio.amostras, n);
    if (copiar > 0) {
        for (std::int32_t c = 0; c < audio.canais; ++c) {
            std::memcpy(saida.canal(c), audio.canal(c),
                        static_cast<std::size_t>(copiar) * sizeof(float));
        }
    }
    return saida;
}

void aplicarFades(Audio &audio, std::int64_t n) {
    const std::int64_t limite = std::min(n, audio.amostras / 2);
    if (limite <= 0) return;
    const auto rampa64 = linspace(0.0, 1.0, limite, true);
    std::vector<float> rampa(static_cast<std::size_t>(limite));
    for (std::int64_t i = 0; i < limite; ++i) {
        rampa[static_cast<std::size_t>(i)] = static_cast<float>(rampa64[static_cast<std::size_t>(i)]);
    }
    const std::int64_t total = audio.amostras;
    for (std::int32_t c = 0; c < audio.canais; ++c) {
        float *p = audio.canal(c);
        for (std::int64_t i = 0; i < limite; ++i) {
            p[i] *= rampa[static_cast<std::size_t>(i)];
        }
        for (std::int64_t i = 0; i < limite; ++i) {
            p[total - limite + i] *= rampa[static_cast<std::size_t>(limite - 1 - i)];
        }
    }
}

std::size_t bytesDoAudio(const Audio &audio) noexcept {
    std::size_t total = 0;
    for (const auto &ch : audio.dados) total += ch.size() * sizeof(float);
    return total;
}

std::size_t CacheDeCompassos::bytesDeMB(std::size_t mb) noexcept {
    constexpr std::size_t limite = std::numeric_limits<std::size_t>::max() / kBytesPorMB;
    return mb >= limite ? std::numeric_limits<std::size_t>::max() : mb * kBytesPorMB;
}

CacheDeCompassos::CacheDeCompassos(std::size_t orcamentoBytes) : orcamentoBytes_(orcamentoBytes) {}

CacheDeCompassos CacheDeCompassos::comOrcamentoMB(std::size_t mb) {
    return CacheDeCompassos(bytesDeMB(mb));
}

void CacheDeCompassos::despejarAte(std::size_t limiteBytes) {
    while (!lru_.empty() && bytesUsados_ > limiteBytes) {
        const auto &maisAntiga = lru_.back();
        bytesUsados_ -= maisAntiga.bytes;
        indice_.erase(maisAntiga.chave);
        lru_.pop_back();
        ++despejos_;
    }
}

std::shared_ptr<const Audio> CacheDeCompassos::obter(const ChaveDeCompasso &chave) {
    std::lock_guard<std::mutex> trava(mutex_);
    const auto it = indice_.find(chave);
    if (it == indice_.end()) {
        ++faltas_;
        return nullptr;
    }
    lru_.splice(lru_.begin(), lru_, it->second);
    ++acertos_;
    return it->second->audio;
}

std::vector<ChaveDeCompasso> CacheDeCompassos::ausentes(const std::vector<ChaveDeCompasso> &chaves) {
    std::lock_guard<std::mutex> trava(mutex_);
    std::vector<ChaveDeCompasso> resultado;
    resultado.reserve(chaves.size());
    for (const auto &k : chaves) {
        const auto it = indice_.find(k);
        if (it == indice_.end()) {
            resultado.push_back(k);
        } else {
            lru_.splice(lru_.begin(), lru_, it->second);
        }
    }
    return resultado;
}

std::shared_ptr<const Audio> CacheDeCompassos::inserir(const ChaveDeCompasso &chave, Audio audio) {
    auto ptr = std::make_shared<const Audio>(std::move(audio));
    const std::size_t bytes = bytesDoAudio(*ptr);

    std::lock_guard<std::mutex> trava(mutex_);
    if (const auto existente = indice_.find(chave); existente != indice_.end()) {
        bytesUsados_ -= existente->second->bytes;
        lru_.erase(existente->second);
        indice_.erase(existente);
    }

    if (orcamentoBytes_ == 0 || bytes > orcamentoBytes_) {
        return ptr;
    }

    despejarAte(orcamentoBytes_ - bytes);
    lru_.push_front(Entrada{chave, ptr, bytes});
    indice_.emplace(chave, lru_.begin());
    bytesUsados_ += bytes;
    return ptr;
}

void CacheDeCompassos::limpar() {
    std::lock_guard<std::mutex> trava(mutex_);
    indice_.clear();
    lru_.clear();
    bytesUsados_ = 0;
}

void CacheDeCompassos::definirOrcamentoBytes(std::size_t bytes) {
    std::lock_guard<std::mutex> trava(mutex_);
    orcamentoBytes_ = bytes;
    despejarAte(orcamentoBytes_);
}

bool CacheDeCompassos::contem(const ChaveDeCompasso &chave) const {
    std::lock_guard<std::mutex> trava(mutex_);
    return indice_.find(chave) != indice_.end();
}

std::size_t CacheDeCompassos::orcamentoBytes() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return orcamentoBytes_;
}

std::size_t CacheDeCompassos::bytesUsados() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return bytesUsados_;
}

std::size_t CacheDeCompassos::quantidade() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return lru_.size();
}

std::size_t CacheDeCompassos::despejos() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return despejos_;
}

std::size_t CacheDeCompassos::acertos() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return acertos_;
}

std::size_t CacheDeCompassos::faltas() const {
    std::lock_guard<std::mutex> trava(mutex_);
    return faltas_;
}

Audio esticarCompasso(const Audio &stem, std::span<const double> iniciosCompasso,
                      const ChaveDeCompasso &k, double sr, bool r2) {
    if (stem.canais <= 0 || stem.amostras < 0 ||
        static_cast<std::size_t>(stem.canais) != stem.dados.size()) {
        throw ErroDeEntrada("esticarCompasso: stem de entrada inválido.");
    }
    if (!(sr > 0.0) || !std::isfinite(sr)) {
        throw ErroDeEntrada("esticarCompasso: taxa de amostragem inválida.");
    }
    if (k.alvo <= 0) {
        throw ErroDeEntrada("esticarCompasso: alvo deve ser positivo.");
    }
    if (k.indice < 0 || static_cast<std::size_t>(k.indice + 1) >= iniciosCompasso.size()) {
        throw ErroDeEntrada("esticarCompasso: índice de compasso fora da faixa.");
    }

    const std::int64_t s0 = static_cast<std::int64_t>(arredondar_par(iniciosCompasso[static_cast<std::size_t>(k.indice)] * sr));
    const std::int64_t s1 = static_cast<std::int64_t>(arredondar_par(iniciosCompasso[static_cast<std::size_t>(k.indice + 1)] * sr));
    const double fator = static_cast<double>(s1 - s0) / static_cast<double>(k.alvo);  // > 1 acelera
    const std::int64_t extra = static_cast<std::int64_t>(arredondar_par(static_cast<double>(CROSSFADE) * fator));
    const Audio trecho = fatiarComoNumPy(stem, s0, s1 + extra);
    if (trecho.amostras < MINIMO_AMOSTRAS_STRETCH || !(fator > 0.0) || !std::isfinite(fator)) {
        return Audio(stem.canais, k.alvo + CROSSFADE, sr);
    }
    if (eSilencio(trecho)) {
        return Audio(stem.canais, k.alvo + CROSSFADE, sr);
    }

    OpcoesTimeStretch opcoes = opcoesTimeStretchPorStem(k.tipo);
    if (r2) opcoes.altaQualidade = false;  // F-ESTICAR-OPCOES (tarefa 36.3): o motor R2, onde as opções por stem mudam a saída
    Audio esticado = timeStretch(trecho, sr, fator, static_cast<double>(k.transpor), opcoes);
    Audio resultado = ajustarTamanho(std::move(esticado), k.alvo + CROSSFADE);
    aplicarFades(resultado, CROSSFADE);
    return resultado;
}

Audio esticarCompasso(const Audio &stem, const Analise &analise, const ChaveDeCompasso &k, double sr, bool r2) {
    return esticarCompasso(stem, std::span<const double>(analise.iniciosCompasso), k, sr, r2);
}

std::vector<ChaveDeCompasso> normalizarChaves(std::vector<ChaveDeCompasso> chaves) {
    std::ranges::sort(chaves);
    const auto fim = std::ranges::unique(chaves);
    chaves.erase(fim.begin(), chaves.end());
    return chaves;
}

std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> prepararEsticamentos(
    std::vector<ChaveDeCompasso> chaves,
    const Analise &analise,
    const StemsParaEsticar &stems,
    CacheDeCompassos &cache,
    const ContextoDeEsticamento &ctx,
    double sr,
    bool r2) {
    if (ctx.cancelamento) ctx.cancelamento->verificar();

    const auto unicas = normalizarChaves(std::move(chaves));
    std::map<ChaveDeCompasso, std::shared_ptr<const Audio>> resultado;
    std::vector<ChaveDeCompasso> faltando;
    faltando.reserve(unicas.size());
    for (const auto &k : unicas) {
        if (auto existente = cache.obter(k)) {
            resultado.emplace(k, std::move(existente));
        } else {
            faltando.push_back(k);
        }
    }

    if (faltando.empty()) {
        if (ctx.progresso) {
            ctx.progresso->informar(ctx.progressoBase + ctx.progressoFaixa, "Esticando compassos");
        }
        return resultado;
    }

    std::vector<std::shared_ptr<const Audio>> calculados(faltando.size());
    std::atomic<std::size_t> concluidos{0};
    const auto totalFaltando = static_cast<double>(faltando.size());

    const auto tarefa = [&](std::size_t i) {
        if (ctx.cancelamento) ctx.cancelamento->verificar();
        const ChaveDeCompasso &k = faltando[i];
        const Audio *stem = stems.buscar(k.stem);
        if (!stem) {
            throw ErroDeEntrada("prepararEsticamentos: stem não encontrado para a chave solicitada.");
        }
        Audio esticado = esticarCompasso(*stem, analise, k, sr, r2);
        if (ctx.cancelamento) ctx.cancelamento->verificar();
        calculados[i] = cache.inserir(k, std::move(esticado));
        const std::size_t feitos = concluidos.fetch_add(1, std::memory_order_relaxed) + 1;
        if (ctx.progresso) {
            const double fracao = ctx.progressoBase + ctx.progressoFaixa * (static_cast<double>(feitos) / totalFaltando);
            ctx.progresso->informar(fracao, "Esticando compassos");
        }
    };

    if (ctx.pool) {
        ctx.pool->executar(faltando.size(), tarefa);
    } else {
        for (std::size_t i = 0; i < faltando.size(); ++i) {
            tarefa(i);
        }
    }

    for (std::size_t i = 0; i < faltando.size(); ++i) {
        resultado.emplace(faltando[i], std::move(calculados[i]));
    }
    return resultado;
}

std::vector<ChaveDeCompasso> chavesNecessarias(const Plano &plano, const Analise &analise,
                                               const Grade &grade, const StemsParaEsticar &stems,
                                               const std::vector<std::array<bool, 4>> *bateriaPecasPorSecao) {
    std::vector<ChaveDeCompasso> chaves;
    const int nCompassos = analise.nCompassos();
    const auto adicionar = [&](const StemIdentificado &stem, TipoDeStem tipo, int origem, int posicaoGrade, int transpor) {
        if (!stem.audio) return;
        if (origem < 0 || origem >= nCompassos) return;
        const std::int64_t a = grade.amostra(posicaoGrade);
        const std::int64_t alvo = grade.amostra(posicaoGrade + 1) - a;
        if (alvo <= 0) return;
        chaves.push_back(ChaveDeCompasso{stem.id, tipo, origem, alvo, transpor});
    };

    int inicio = 0;
    for (std::size_t sIdx = 0; sIdx < plano.secoes.size(); ++sIdx) {
        const auto &secao = plano.secoes[sIdx];
        const Secao *fonte = secao.fonte.empty() ? nullptr : analise.secao(secao.fonte);
        if (fonte && fonte->compassos > 0) {
            if (secao.vocal == ModoVocal::stutter) {
                const int ciclo = std::min(2, fonte->compassos);
                for (int k = 0; k < secao.compassos; ++k) {
                    adicionar(stems.vocal, TipoDeStem::vocal, fonte->compassoInicio + (k % ciclo),
                              inicio + k, plano.transporSemitons);
                }
            } else if (secao.vocal == ModoVocal::loop) {
                const int n = std::min(secao.loopCompassos, fonte->compassos);
                for (int k = 0; k < n; ++k) {
                    adicionar(stems.vocal, TipoDeStem::vocal, fonte->compassoInicio + k,
                              inicio + k, plano.transporSemitons);
                }
            } else if (secao.vocal == ModoVocal::normal) {
                int deslocamento = 0;
                while (deslocamento < secao.compassos) {
                    const int nBloco = std::min(fonte->compassos, secao.compassos - deslocamento);
                    const int primeiro = fonte->compassoInicio;
                    const int ultimo = fonte->compassoInicio + nBloco - 1;
                    const int iniBloco = inicio + deslocamento;
                    int pos = iniBloco - 1;
                    adicionar(stems.vocal, TipoDeStem::vocal, primeiro - 1, pos++, plano.transporSemitons);
                    for (int o = primeiro; o <= ultimo; ++o) {
                        adicionar(stems.vocal, TipoDeStem::vocal, o, pos++, plano.transporSemitons);
                    }
                    adicionar(stems.vocal, TipoDeStem::vocal, ultimo + 1, pos, plano.transporSemitons);
                    deslocamento += nBloco;
                }
            }

            if (secao.bateriaOriginal) {
                for (int k = 0; k < secao.compassos; ++k) {
                    adicionar(stems.bateria, TipoDeStem::bateria,
                              fonte->compassoInicio + (k % fonte->compassos), inicio + k, 0);
                }
            }
            if (bateriaPecasPorSecao && sIdx < bateriaPecasPorSecao->size()) {
                const auto &pecas = (*bateriaPecasPorSecao)[sIdx];
                for (std::size_t p = 0; p < 4; ++p) {
                    if (!pecas[p]) continue;
                    for (int k = 0; k < secao.compassos; ++k) {
                        adicionar(stems.bateriaPecas[p], TipoDeStem::bateria,
                                  fonte->compassoInicio + (k % fonte->compassos), inicio + k, 0);
                    }
                }
            }

            if (secao.harmoniaOriginal) {
                const int ciclo = cicloDaSecao(secao, fonte->compassos);
                for (int k = 0; k < secao.compassos; ++k) {
                    adicionar(stems.harmonia, TipoDeStem::harmonia,
                              fonte->compassoInicio + (k % ciclo), inicio + k, plano.transporSemitons);
                }
            }
        }
        inicio += secao.compassos;
    }

    return normalizarChaves(std::move(chaves));
}

}  // namespace remix
