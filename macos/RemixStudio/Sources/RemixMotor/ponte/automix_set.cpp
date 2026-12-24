// ABI 11: timeline e render do set (a orquestração fica em automix/timeline e automix/set_render).
#include <cmath>
#include <vector>

#include "automix/set_audit.hpp"
#include "automix/set_render.hpp"
#include "automix/timeline.hpp"
#include "comum/erros.hpp"
#include "ponte/protecao.hpp"
#include "ponte/tipos.hpp"
#include "terceiros/nlohmann/json.hpp"

using json = nlohmann::json;

namespace {

json parse_json(const char *texto, const char *nome) {
    if (!texto || !*texto) throw remix::ErroDeEntrada(std::string(nome) + " é obrigatório.");
    try {
        return json::parse(texto);
    } catch (const std::exception &e) {
        throw remix::ErroDeEntrada(std::string(nome) + " inválido: " + e.what());
    }
}

const remix::Audio &audio_selado(const RMAudio *audio, const char *nome) {
    if (!audio || !audio->selado) throw remix::ErroDeEntrada(std::string(nome) + " precisa ser um RMAudio selado.");
    if (audio->audio.canais < 1 || audio->audio.amostras < 0 || !std::isfinite(audio->audio.taxa) || audio->audio.taxa < 100.0) {
        throw remix::ErroDeEntrada(std::string(nome) + " contém formato de áudio inválido.");
    }
    return audio->audio;
}

remix::automix::DeckStems stems_do_deck(const RMStemsDoDeck *stems) {
    remix::automix::DeckStems out;
    if (stems && stems->vocal && stems->instrumental) {
        out.vocals = &audio_selado(stems->vocal, "stems.vocal");
        out.instrumental = &audio_selado(stems->instrumental, "stems.instrumental");
    }
    return out;
}

bool alta_qualidade(const char *opcoes_json) {
    if (!opcoes_json || !*opcoes_json) return true;
    return parse_json(opcoes_json, "opcoes_json").value("high_quality", true);
}

std::vector<remix::automix::LoopSource> loops_da_tabela(const RMLoopDoCatalogo *loops, int32_t num_loops) {
    if (num_loops < 0 || (num_loops > 0 && !loops)) throw remix::ErroDeEntrada("tabela de loops inválida.");
    std::vector<remix::automix::LoopSource> out;
    for (int32_t i = 0; i < num_loops; ++i) {
        if (!loops[i].id_utf8) throw remix::ErroDeEntrada("loops[].id_utf8 é obrigatório.");
        out.push_back({loops[i].id_utf8, &audio_selado(loops[i].audio, "loops[].audio"), loops[i].compassos});
    }
    return out;
}

RMAudio *selar_novo(remix::Audio &&audio) {
    auto *res = new RMAudio(std::move(audio));
    res->selado = true;
    return res;
}

}  // namespace

extern "C" RMStatus rm_automix_compilar_timeline(const char *plano_json, const char *grades_json, int32_t taxa,
                                                 RMTexto **timeline_json, RMTexto **erro) noexcept {
    if (timeline_json) *timeline_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!timeline_json) throw remix::ErroDeEntrada("ponteiro timeline_json nulo.");
        const auto plano = remix::automix::parse_mix_plan(parse_json(plano_json, "plano_json"));
        const auto grades = remix::automix::parse_grids(parse_json(grades_json, "grades_json"));
        *timeline_json = new RMTexto(remix::automix::timeline_to_json(remix::automix::compile_timeline(plano, grades, taxa)).dump());
    });
}

extern "C" RMStatus rm_automix_renderizar_set(RMJob *job, const char *plano_json, const char *grades_json,
                                              const RMAudio *const *audios, int32_t num_audios,
                                              const RMStemsDoDeck *stems, int32_t num_stems,
                                              const RMLoopDoCatalogo *loops, int32_t num_loops, const char *opcoes_json,
                                              RMAudio **saida, RMTexto **relatorio_json, RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    if (relatorio_json) *relatorio_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        const auto plano = remix::automix::parse_mix_plan(parse_json(plano_json, "plano_json"));
        const auto grades = remix::automix::parse_grids(parse_json(grades_json, "grades_json"));
        if (num_audios < 0 || (num_audios > 0 && !audios) || static_cast<std::size_t>(num_audios) != plano.tracks.size()) {
            throw remix::ErroDeEntrada("esperados " + std::to_string(plano.tracks.size()) + " áudios, recebidos " + std::to_string(num_audios) + ".");
        }
        std::vector<const remix::Audio *> fontes;
        for (int32_t i = 0; i < num_audios; ++i) fontes.push_back(&audio_selado(audios[i], "audios[]"));
        std::vector<remix::automix::DeckStems> decks;
        for (int32_t i = 0; stems && i < num_stems; ++i) decks.push_back(stems_do_deck(&stems[i]));

        auto progresso = [job](double fracao, const std::string &etapa) {
            if (job) job->progresso.informar(fracao, etapa);
        };
        auto res = remix::automix::render_set(plano, fontes, grades, decks, alta_qualidade(opcoes_json),
                                              job ? &job->cancelamento : nullptr, progresso, loops_da_tabela(loops, num_loops));
        const double duracao = res.audio.taxa > 0 ? static_cast<double>(res.audio.amostras) / res.audio.taxa : 0.0;
        if (relatorio_json) {
            *relatorio_json = new RMTexto(json{{"lufs", res.lufs},
                                               {"true_peak_db", res.true_peak_db},
                                               {"duration_s", duracao},
                                               {"timeline", remix::automix::timeline_to_json(res.timeline)},
                                               {"waveform", remix::automix::waveform_to_json(res.waveform)}}
                                              .dump());
        }
        *saida = selar_novo(std::move(res.audio));
    });
}

extern "C" RMStatus rm_automix_renderizar_transicao(RMJob *job, const char *plano_json, int32_t indice, const char *grades_json,
                                                    const RMAudio *audio_a, const RMAudio *audio_b,
                                                    const RMStemsDoDeck *stems_a, const RMStemsDoDeck *stems_b,
                                                    const RMLoopDoCatalogo *loops, int32_t num_loops,
                                                    const char *opcoes_json, RMAudio **saida, RMTexto **relatorio_json,
                                                    RMTexto **erro) noexcept {
    if (saida) *saida = nullptr;
    if (relatorio_json) *relatorio_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!saida) throw remix::ErroDeEntrada("ponteiro de saída nulo.");
        const auto plano = remix::automix::parse_mix_plan(parse_json(plano_json, "plano_json"));
        const auto grades = remix::automix::parse_grids(parse_json(grades_json, "grades_json"));
        if (grades.size() != 2) throw remix::ErroDeEntrada("grades_json precisa ter duas grades (A e B).");
        auto res = remix::automix::render_transition(plano, indice, audio_selado(audio_a, "audio_a"), audio_selado(audio_b, "audio_b"),
                                                     grades[0], grades[1], stems_do_deck(stems_a), stems_do_deck(stems_b),
                                                     alta_qualidade(opcoes_json), job ? &job->cancelamento : nullptr,
                                                     loops_da_tabela(loops, num_loops));
        const double duracao = res.audio.taxa > 0 ? static_cast<double>(res.audio.amostras) / res.audio.taxa : 0.0;
        if (relatorio_json) {
            *relatorio_json = new RMTexto(json{{"lufs", res.lufs},
                                               {"true_peak_db", res.true_peak_db},
                                               {"duration_s", duracao},
                                               {"kick_offset_ms", res.kick_offset_ms},
                                               {"kick_confidence", res.kick_confidence},
                                               {"waveform", remix::automix::waveform_to_json(res.waveform)}}
                                              .dump());
        }
        *saida = selar_novo(std::move(res.audio));
    });
}

// ABI 13: a medição do set renderizado e da grade contra o áudio (automix/set_audit).
extern "C" RMStatus rm_automix_auditar_render(RMJob *job, const char *plano_json, const char *grades_json,
                                              const RMAudio *const *audios, int32_t num_audios, const RMAudio *render,
                                              RMTexto **relatorio_json, RMTexto **erro) noexcept {
    if (relatorio_json) *relatorio_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!relatorio_json) throw remix::ErroDeEntrada("ponteiro relatorio_json nulo.");
        const auto plano = remix::automix::parse_mix_plan(parse_json(plano_json, "plano_json"));
        const auto grades = remix::automix::parse_grids(parse_json(grades_json, "grades_json"));
        std::vector<const remix::Audio *> fontes;
        for (int32_t i = 0; audios && i < num_audios; ++i) fontes.push_back(&audio_selado(audios[i], "audios[]"));
        auto progresso = [job](double fracao, const std::string &etapa) {
            if (job) job->progresso.informar(fracao, etapa);
        };
        *relatorio_json = new RMTexto(remix::automix::audit_render(plano, fontes, grades, audio_selado(render, "render"),
                                                                   job ? &job->cancelamento : nullptr, progresso).dump());
    });
}

extern "C" RMStatus rm_automix_conferir_grade(const RMAudio *audio, const char *grade_json, RMTexto **resultado_json, RMTexto **erro) noexcept {
    if (resultado_json) *resultado_json = nullptr;
    return remix::proteger(erro, [&]() {
        if (!resultado_json) throw remix::ErroDeEntrada("ponteiro resultado_json nulo.");
        const auto grades = remix::automix::parse_grids(json::array({parse_json(grade_json, "grade_json")}));
        const auto g = remix::automix::check_grid(audio_selado(audio, "audio"), grades.at(0));
        *resultado_json = new RMTexto(json{{"bpm", g.bpm}, {"measured_bpm", g.measured_bpm}, {"fit", g.fit}}.dump());
    });
}

// ABI 11: console DJ em tempo real (automix/tempo_real).
#include "automix/tempo_real.hpp"

struct RMTempoReal {
    explicit RMTempoReal(double taxa) : mixer(taxa) {}
    remix::automix::TempoReal mixer;
};

extern "C" RMTempoReal *rm_tr_criar(double taxa_saida, RMTexto **erro) noexcept {
    RMTempoReal *res = nullptr;
    remix::proteger(erro, [&]() { res = new RMTempoReal(taxa_saida); });
    return res;
}

extern "C" void rm_tr_destruir(RMTempoReal *tr) noexcept { delete tr; }

extern "C" RMStatus rm_tr_carregar(RMTempoReal *tr, int32_t deck, const RMAudio *audio, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&]() {
        if (!tr) throw remix::ErroDeEntrada("RMTempoReal nulo.");
        tr->mixer.carregar(deck, audio_selado(audio, "audio"));
    });
}

extern "C" void rm_tr_definir(RMTempoReal *tr, int32_t deck, int32_t parametro, double valor) noexcept {
    if (tr && parametro >= 0 && parametro <= 6) tr->mixer.definir(deck, static_cast<remix::automix::ParametroDoDeck>(parametro), valor);
}

extern "C" void rm_tr_definir_mestre(RMTempoReal *tr, double crossfader, double volume) noexcept {
    if (tr) tr->mixer.definir_mestre(crossfader, volume);
}

extern "C" double rm_tr_posicao(const RMTempoReal *tr, int32_t deck) noexcept { return tr ? tr->mixer.posicao_s(deck) : 0.0; }
extern "C" float rm_tr_nivel(const RMTempoReal *tr, int32_t deck) noexcept { return tr ? tr->mixer.nivel(deck) : 0.0f; }

extern "C" void rm_tr_renderizar(RMTempoReal *tr, float *esquerda, float *direita, int32_t quadros) noexcept {
    if (tr && esquerda && direita && quadros > 0) tr->mixer.renderizar(esquerda, direita, quadros);
}
