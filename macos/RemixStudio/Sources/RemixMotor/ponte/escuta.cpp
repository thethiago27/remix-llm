// ABI 16: a escuta ao vivo do editor de remix (escuta/escuta) e o preparo dos sons que ela toca.
#include <cmath>
#include <memory>
#include <string>

#include "comum/erros.hpp"
#include "escuta/escuta.hpp"
#include "ponte/protecao.hpp"
#include "ponte/tipos.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/loops_do_catalogo.hpp"
#include "terceiros/nlohmann/json.hpp"

using json = nlohmann::json;
using remix::ErroDeEntrada;

struct RMEscuta {
    remix::escuta::Escuta escuta;
};

namespace {

std::unique_ptr<remix::escuta::Partitura> lerPartitura(const RMPartitura *p) {
    if (!p || p->num_trechos < 0 || (p->num_trechos > 0 && !p->trechos)) throw ErroDeEntrada("escuta: partitura ausente.");
    if (!std::isfinite(p->escala) || p->escala <= 0.0 || p->fim < 0 || p->ciclo_inicio < 0) throw ErroDeEntrada("escuta: partitura inválida.");
    auto lida = std::make_unique<remix::escuta::Partitura>();
    lida->serie = p->serie;
    lida->fim = p->fim;
    lida->cicloInicio = p->ciclo_inicio;
    lida->cicloFim = p->ciclo_fim;
    lida->escala = p->escala;
    lida->deslocamento = p->deslocamento;
    lida->trechos.reserve(static_cast<std::size_t>(p->num_trechos));
    for (int32_t i = 0; i < p->num_trechos; ++i) {
        const auto &t = p->trechos[i];
        if (!t.audio || !t.audio->selado || t.audio->audio.canais < 1) throw ErroDeEntrada("escuta: trecho sem áudio selado.");
        // a thread de áudio não confere nada: um trecho fora do áudio para aqui
        if (t.inicio_na_fonte < 0 || t.duracao < 0 || t.inicio_na_fonte > t.audio->audio.amostras - t.duracao || !std::isfinite(t.ganho) ||
            t.fade_entrada < 0 || t.fade_saida < 0) {
            throw ErroDeEntrada("escuta: o trecho " + std::to_string(i) + " passa do áudio dele.");
        }
        if (t.duracao == 0 || t.ganho == 0.0f) continue;
        lida->trechos.push_back({&t.audio->audio, t.inicio_na_fonte, t.posicao, t.duracao, t.ganho, t.fade_entrada, t.fade_saida});
    }
    return lida;
}

}  // namespace

extern "C" RMStatus rm_escuta_preparar_som(const RMLoopDoCatalogo *som, const char *opcoes_json, RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&] {
        if (!som || !saida || !som->audio || !som->audio->selado || som->audio->audio.amostras <= 0 || !som->id_utf8 || !som->papel_utf8) {
            throw ErroDeEntrada("rm_escuta_preparar_som: argumento ausente.");
        }
        const auto papel = remix::flags::parsearPapelDoLoop(som->papel_utf8);
        if (!papel) throw ErroDeEntrada("rm_escuta_preparar_som: papel desconhecido.");
        if (som->compassos < 0 || som->compassos > 8 || !std::isfinite(som->semitons) || !std::isfinite(som->ganho) || som->ganho < 0.0) {
            throw ErroDeEntrada("rm_escuta_preparar_som: som inválido.");
        }
        remix::PreparoDaEscuta preparo;
        try {
            const json j = json::parse(opcoes_json ? opcoes_json : "{}");
            preparo.bpm = j.at("bpm").get<double>();
            preparo.semDeriva = j.value("na_grade", false);
            preparo.funk = j.value("funk", false);
            preparo.compEstudio = j.value("comp_estudio", false);
            preparo.fxSemSub = j.value("fx_sem_sub", false);
            preparo.parte = j.value("parte", false);
            if (j.value("reverb_estudio", false)) preparo.reverbEstudio = remix::flags::lerReverb(j);
        } catch (const json::exception &e) {
            throw ErroDeEntrada(std::string("rm_escuta_preparar_som: opcoes_json inválido: ") + e.what());
        }
        if (!std::isfinite(preparo.bpm) || preparo.bpm < 20.0 || preparo.bpm > 400.0) throw ErroDeEntrada("rm_escuta_preparar_som: BPM inválido.");
        remix::Audio pronto = remix::prepararSomDaEscuta(
            remix::LoopDoCatalogo{som->id_utf8, &som->audio->audio, som->compassos, som->semitons, som->ganho, *papel}, preparo);
        if (pronto.amostras <= 0) return;
        auto audio = std::make_unique<RMAudio>(std::move(pronto));
        audio->selado = true;
        *saida = audio.release();
    });
}

extern "C" RMEscuta *rm_escuta_criar(RMTexto **erro) noexcept {
    RMEscuta *nova = nullptr;
    remix::proteger(erro, [&] { nova = new RMEscuta(); });
    return nova;
}

extern "C" void rm_escuta_destruir(RMEscuta *escuta) noexcept { delete escuta; }

extern "C" RMStatus rm_escuta_publicar(RMEscuta *escuta, const RMPartitura *partitura, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (!escuta) throw ErroDeEntrada("RMEscuta nulo.");
        escuta->escuta.publicar(lerPartitura(partitura));
    });
}

extern "C" void rm_escuta_recolher(RMEscuta *escuta) noexcept { if (escuta) escuta->escuta.recolher(); }
extern "C" int32_t rm_escuta_em_uso(const RMEscuta *escuta, int64_t serie) noexcept { return escuta && escuta->escuta.emUso(serie) ? 1 : 0; }
extern "C" void rm_escuta_tocar(RMEscuta *escuta, int32_t tocando) noexcept { if (escuta) escuta->escuta.tocar(tocando != 0); }
extern "C" void rm_escuta_buscar(RMEscuta *escuta, int64_t posicao) noexcept { if (escuta) escuta->escuta.buscar(posicao); }
extern "C" int64_t rm_escuta_posicao(const RMEscuta *escuta) noexcept { return escuta ? escuta->escuta.posicao() : 0; }
extern "C" int32_t rm_escuta_tocando(const RMEscuta *escuta) noexcept { return escuta && escuta->escuta.tocando() ? 1 : 0; }

extern "C" void rm_escuta_renderizar(RMEscuta *escuta, float *esquerda, float *direita, int32_t quadros) noexcept {
    if (escuta && esquerda && direita && quadros > 0) escuta->escuta.renderizar(esquerda, direita, quadros);
}

extern "C" RMStatus rm_escuta_misturar(const RMPartitura *partitura, int64_t posicao, int64_t quadros, RMAudio **saida, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    return remix::proteger(erro, [&] {
        if (!saida || quadros <= 0) throw ErroDeEntrada("rm_escuta_misturar: argumento ausente.");
        const auto lida = lerPartitura(partitura);
        auto audio = std::make_unique<RMAudio>(2, quadros, 44100.0);
        constexpr std::int64_t BLOCO = 1 << 20;
        for (std::int64_t i = 0; i < quadros; i += BLOCO) {
            remix::escuta::somarTrechos(lida->trechos, posicao + i, audio->audio.canal(0) + i, audio->audio.canal(1) + i,
                                        static_cast<std::int32_t>(std::min(BLOCO, quadros - i)), 1.0f, 1.0f);
        }
        audio->selado = true;
        *saida = audio.release();
    });
}
