// rm_renderizar e o acesso ao resultado (tarefa 15.5): lê a análise, o plano e as opções, confere as invariantes mínimas e chama o
// Renderizador (Algoritmo 3). O render.json segue o Modelo 4 do design, com `null` onde não há valor, mais as flags efetivas e
// os avisos delas (Modelo 7, tarefa 33.1).
#include <algorithm>
#include <cmath>
#include <memory>
#include <optional>
#include <string>

#include "comum/erros.hpp"
#include "ponte/dominio.hpp"
#include "ponte/protecao.hpp"
#include "render/flags/harmonia_viterbi.hpp"
#include "render/flags/flags.hpp"
#include "render/flags/afinacao_referencia.hpp"
#include "render/flags/baixo_robusto.hpp"
#include "render/flags/bateria_pecas.hpp"
#include "render/flags/breque_com_cauda.hpp"
#include "render/flags/chops_pitch_neural.hpp"
#include "render/flags/grade_local.hpp"
#include "render/flags/grade_neural.hpp"
#include "render/flags/grave_duck.hpp"
#include "render/flags/groove_simbolico.hpp"
#include "render/flags/master_estudio.hpp"
#include "render/flags/reverb_estudio.hpp"
#include "render/flags/sat_neural.hpp"
#include "render/flags/sons_do_catalogo.hpp"
#include "render/flags/paleta_2.hpp"
#include "render/flags/smart_tempo.hpp"
#include "render/flags/tom_confianca.hpp"
#include "render/renderizador.hpp"
#include <unordered_map>
#include <unordered_set>

namespace {

using nlohmann::json;
using remix::ErroDeEntrada;

constexpr int TAXA_DO_RENDER = 44100;

struct OpcoesLidas {
    remix::OpcoesDoRender render;
    json pedido;  // o opcoes_render.json inteiro: "flags" só se resolve com o plano e os stems (flags::resolver)
};

OpcoesLidas lerOpcoes(const char *texto) {
    OpcoesLidas lidas;
    json j = json::object();
    if (texto && *texto) {
        try {
            j = json::parse(texto);
        } catch (const json::exception &e) {
            throw ErroDeEntrada(std::string("opcoes_render.json inválido: ") + e.what());
        }
    }
    if (!j.is_object()) throw ErroDeEntrada("opcoes_render.json precisa ser um objeto.");
    lidas.pedido = j;
    try {
        if (j.contains("taxa") && j.at("taxa").get<int>() != TAXA_DO_RENDER) {
            throw ErroDeEntrada("O render só aceita a taxa de 44.100 Hz.");
        }
        if (j.contains("buses")) {
            for (const auto &b : j.at("buses")) lidas.render.buses.push_back(b.get<std::string>());
        }
        if (j.contains("metricas")) {
            // true e false como sempre; "v2" acrescenta o metricas-v2.json sem mudar o render.json; qualquer outro valor é erro (tarefa 30.3)
            const auto &m = j.at("metricas");
            if (m.is_boolean()) {
                lidas.render.metricas = m.get<bool>();
            } else if (m.is_string() && m.get<std::string>() == "v2") {
                lidas.render.metricas = true;
                lidas.render.metricasV2 = true;
            } else {
                throw ErroDeEntrada("opcoes_render.json: 'metricas' aceita true, false ou \"v2\", não " + m.dump() + ".");
            }
        }
        if (j.contains("limite_de_memoria_mb")) {
            lidas.render.limiteDeMemoriaBytes = j.at("limite_de_memoria_mb").get<std::uint64_t>() * 1024ULL * 1024ULL;
        }
    } catch (const json::exception &e) {
        throw ErroDeEntrada(std::string("opcoes_render.json inválido: ") + e.what());
    }
    return lidas;
}

void conferirStem(const RMAudio *stem, const char *nome) {
    if (!stem) throw ErroDeEntrada(std::string("render: falta o stem ") + nome + ".");
    if (!stem->selado) throw ErroDeEntrada(std::string("render: o stem ") + nome + " precisa estar selado.");
    if (stem->audio.canais != 2 || stem->audio.taxa != TAXA_DO_RENDER) {
        throw ErroDeEntrada(std::string("render: o stem ") + nome + " precisa ser estéreo a 44.100 Hz.");
    }
}

// Invariantes mínimas que o Swift já validou (validarPlano), reconferidas aqui para o motor nunca ler fora dos limites.
void conferirEntrada(const remix::Analise &analise, const remix::Plano &plano, const RMStemsDoRender &stems) {
    if (!std::isfinite(plano.bpm) || plano.bpm <= 0.0) throw ErroDeEntrada("render: o BPM do plano precisa ser positivo.");
    if (plano.secoes.empty()) throw ErroDeEntrada("render: o plano não tem seções.");
    if (analise.iniciosCompasso.size() < 2) throw ErroDeEntrada("render: a análise não tem compassos.");
    conferirStem(stems.vocal, "vocal");
    if (stems.bateria) conferirStem(stems.bateria, "bateria");
    if (stems.harmonia) conferirStem(stems.harmonia, "harmonia");
    constexpr std::array<const char *, 4> nomesPecas = {"bateria_pecas.kick", "bateria_pecas.snare", "bateria_pecas.toms", "bateria_pecas.cymbals"};
    for (int i = 0; i < 4; ++i) {
        if (stems.bateria_pecas[i]) conferirStem(stems.bateria_pecas[i], nomesPecas[static_cast<std::size_t>(i)]);
    }
    if (stems.num_loops < 0 || (stems.num_loops > 0 && !stems.loops)) {
        throw ErroDeEntrada("render: tabela loops inválida.");
    }
    std::unordered_set<std::string> idsDeLoops;
    for (int32_t i = 0; i < stems.num_loops; ++i) {
        const auto &loop = stems.loops[i];
        const std::string rotulo = "loops[" + std::to_string(i) + "]";
        if (!loop.id_utf8 || !*loop.id_utf8) {
            throw ErroDeEntrada("render: " + rotulo + ".id_utf8 ausente.");
        }
        const std::string id(loop.id_utf8);
        if (!idsDeLoops.insert(id).second) {
            throw ErroDeEntrada("render: " + rotulo + ".id_utf8 repetido ('" + id + "').");
        }
        conferirStem(loop.audio, (rotulo + " (" + id + ")").c_str());
        if (loop.compassos != 1 && loop.compassos != 2 && loop.compassos != 4 && loop.compassos != 8) {
            throw ErroDeEntrada("render: " + rotulo + " ('" + id + "') precisa de compassos em {1, 2, 4, 8}.");
        }
        if (!std::isfinite(loop.semitons) || loop.semitons < -12.0 || loop.semitons > 12.0) {
            throw ErroDeEntrada("render: " + rotulo + " ('" + id + "') tem transposição fora de -12..12.");
        }
        if (!std::isfinite(loop.ganho) || loop.ganho <= 0.0) {
            throw ErroDeEntrada("render: " + rotulo + " ('" + id + "') precisa de ganho positivo.");
        }
        if (!loop.papel_utf8 || !remix::flags::parsearPapelDoLoop(loop.papel_utf8)) {
            throw ErroDeEntrada("render: " + rotulo + " ('" + id + "') tem papel inválido.");
        }
    }
    for (const auto &secao : plano.secoes) {
        if (secao.compassos <= 0) throw ErroDeEntrada("render: a seção '" + secao.nome + "' precisa de compassos positivos.");
        const bool usaFonte = secao.vocal != remix::ModoVocal::nenhum || secao.bateriaOriginal || secao.harmoniaOriginal;
        if (usaFonte && !analise.secao(secao.fonte)) throw ErroDeEntrada("render: a fonte da seção '" + secao.nome + "' não existe na análise.");
        if (secao.bateriaOriginal && !stems.bateria) throw ErroDeEntrada("render: a seção '" + secao.nome + "' usa a bateria original sem o stem.");
        if (secao.harmoniaOriginal && !stems.harmonia) throw ErroDeEntrada("render: a seção '" + secao.nome + "' usa a harmonia original sem o stem.");
        if (secao.chops && !analise.secao(secao.chops->fonte.empty() ? secao.fonte : secao.chops->fonte)) {
            throw ErroDeEntrada("render: a fonte dos chops da seção '" + secao.nome + "' não existe na análise.");
        }
        if (secao.chops && secao.chops->graus.empty()) throw ErroDeEntrada("render: os chops da seção '" + secao.nome + "' não têm graus.");
        if (secao.baixo.graus.empty()) throw ErroDeEntrada("render: o baixo da seção '" + secao.nome + "' não tem graus.");
        for (const auto &s : secao.sintes) {
            if (s.papel == remix::Papel::melodia && s.graus.empty()) throw ErroDeEntrada("render: uma melodia da seção '" + secao.nome + "' não tem graus.");
        }
    }
}

json paraJSON(const remix::ResultadoDoRender &r, const OpcoesLidas &opcoes) {
    json marcos = json::array();
    for (const auto &m : r.marcos) {
        marcos.push_back({{"nome", m.nome}, {"inicio_s", m.inicioS}, {"compassos", m.compassos}, {"fonte", m.fonte}, {"vocal", m.vocal}});
    }
    json saida = {{"fim_musical", r.fimMusical}, {"lufs_alvo", r.lufsAlvo}, {"duracao_amostras", r.audio.amostras},
                  {"marcos", std::move(marcos)}, {"buses", r.nomesDosBuses}};
    if (opcoes.render.metricas) saida["metricas"] = remix::paraJSON(r.metricas);
    if (r.masterEstudio) saida["master_estudio"] = remix::flags::paraJSON(*r.masterEstudio);
    // Sempre presentes (Requisito 36.5); "perfil" saiu na R9, com o perfil v1
    saida["flags_efetivas"] = opcoes.render.flags.efetivas;
    saida["avisos"] = opcoes.render.flags.avisos;
    return saida;
}

}  // namespace

extern "C" RMStatus rm_renderizar(RMMotor *motor, RMJob *job, const char *analise_json, const char *plano_json,
                                 const RMStemsDoRender *stems, const char *opcoes_json, RMRender **render, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (render) *render = nullptr;
        if (!motor || !render || !analise_json || !plano_json || !stems) throw ErroDeEntrada("rm_renderizar: argumento ausente.");
        const auto analise = remix::lerAnaliseJSON(analise_json);
        // o JSON do plano fica, além do Plano lido, para o aviso dos campos do formato 2 sem a flag (tarefa 33.5)
        json planoJSON;
        remix::Plano plano;
        try {
            planoJSON = json::parse(plano_json);
            plano = remix::lerPlano(planoJSON);
        } catch (const json::exception &e) {
            throw ErroDeEntrada(std::string("Plano: JSON inválido: ") + e.what());
        }
        auto opcoes = lerOpcoes(opcoes_json);
        conferirEntrada(analise, plano, *stems);

        remix::EntradaDoRender entrada;
        entrada.analise = &analise;
        entrada.stems.vocal = {stems->vocal->id, &stems->vocal->audio};
        if (stems->bateria) entrada.stems.bateria = {stems->bateria->id, &stems->bateria->audio};
        if (stems->harmonia) entrada.stems.harmonia = {stems->harmonia->id, &stems->harmonia->audio};
        for (int i = 0; i < 4; ++i) entrada.samples[static_cast<std::size_t>(i)] = stems->samples[i] ? &stems->samples[i]->audio : nullptr;
        for (int i = 0; i < 4; ++i) {
            if (stems->bateria_pecas[i]) {
                entrada.stems.bateriaPecas[static_cast<std::size_t>(i)] = {stems->bateria_pecas[i]->id, &stems->bateria_pecas[i]->audio};
            }
        }
        std::unordered_map<std::string, remix::flags::PapelDoLoop> tabelaPapeisLoops;
        entrada.loops.reserve(static_cast<std::size_t>(stems->num_loops));
        for (int32_t i = 0; i < stems->num_loops; ++i) {
            const auto &l = stems->loops[i];
            const auto papel = *remix::flags::parsearPapelDoLoop(l.papel_utf8);
            const std::string id(l.id_utf8);
            tabelaPapeisLoops.emplace(id, papel);
            entrada.loops.push_back(remix::LoopDoCatalogo{id, &l.audio->audio, l.compassos, l.semitons, l.ganho, papel});
        }
        // "detalhes" (ABI 6): o detalhes.json da análise, que só as flags que o leem usam (tarefas 36.9, 36.11 e 36.13); sem flag, nada muda
        const json *detalhes = remix::flags::detalhesDasOpcoes(opcoes.pedido, "opcoes_render.json");
        opcoes.render.flags = remix::flags::resolver(opcoes.pedido, remix::flags::catalogo(), {&plano, &entrada, detalhes, &analise});
        remix::flags::darPrecedenciaAGradeNeural(opcoes.render.flags);  // tarefa 47.8: com as duas grades efetivas, vale a neural
        // F-SAT-NEURAL (tarefa 47.9): o campo e o modelo do perfil, com a flag ligada; sem os pesos, ela sai com o aviso, antes dos avisos dos
        // campos, para o `saturacao` do plano ganhar o dele. Depois, no funk, a precedência sobre a F-GRAVE-SAT-MULTIBANDA
        opcoes.render.saturacaoNeural = remix::flags::prepararSaturacaoNeural(opcoes.render.flags, opcoes.pedido, planoJSON);
        if (opcoes.render.saturacaoNeural) {
            remix::flags::darPrecedenciaASaturacaoNeural(opcoes.render.flags, plano, opcoes.render.saturacaoNeural->plano);
        }
        remix::flags::conferirPaleta2(plano, opcoes.render.flags);  // F-PALETA-2 (tarefa 46.8): os valores novos só com a flag
        for (auto &aviso : remix::flags::avisosDosCamposDoFormato2(planoJSON, remix::flags::catalogo(), opcoes.render.flags)) {
            opcoes.render.flags.avisos.push_back(std::move(aviso));
        }
        // cada flag lê do JSON os campos do formato 2 dela, só quando está ligada (tarefa 34.1): sem a flag, o campo fica ignorado, com o aviso
        if (opcoes.render.flags.ligada(remix::flags::F_GRAVE_DUCK)) opcoes.render.grave = remix::flags::lerGrave(planoJSON);
        if (opcoes.render.flags.ligada(remix::flags::F_BREQUE_COM_CAUDA)) opcoes.render.breque = remix::flags::lerBreque(planoJSON);
        if (opcoes.render.flags.ligada(remix::flags::F_GROOVE_SIMBOLICO)) {  // tarefa 47.1
            opcoes.render.groove = remix::flags::lerGroove(planoJSON);
            for (const auto &breque : opcoes.render.breque) opcoes.render.groove->comBreque.push_back(breque.has_value());
        }
        if (opcoes.render.flags.ligada(remix::flags::F_MASTER_ESTUDIO)) {
            opcoes.render.masterEstudio = remix::flags::lerMaster(planoJSON, plano.kit == remix::Kit::funk);
        }
        if (opcoes.render.flags.ligada(remix::flags::F_REVERB_ESTUDIO)) {
            opcoes.render.reverbEstudio = remix::flags::lerReverb(planoJSON);
        }
        if (opcoes.render.flags.ligada(remix::flags::F_SONS_DO_CATALOGO)) {
            remix::flags::validarTimbresDoPlano(planoJSON);
            opcoes.render.loopsDoPlano = remix::flags::lerLoopsDoPlano(planoJSON, tabelaPapeisLoops);
        }
        // as flags harmônicas leem os detalhes só ligadas, com o tom em uso no render (o do plano, ou o da análise), como a exportação MIDI
        const remix::Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        if (opcoes.render.flags.ligada(remix::flags::F_BAIXO_ROBUSTO)) {
            opcoes.render.notasDoBaixoComFlags = remix::flags::notasDoBaixoRobustas(analise, tom, *detalhes);
        }
        if (opcoes.render.flags.ligada(remix::flags::F_TOM_CONFIANCA)) opcoes.render.escalaComFlags = remix::flags::escalaComConfianca(tom, *detalhes);
        if (opcoes.render.flags.ligada(remix::flags::F_AFINACAO_REFERENCIA)) {
            // abaixo do limiar, a flag vale e a síntese fica em A440: sem desvio, sem a segunda programação
            if (const double desvio = remix::flags::desvioDaAfinacao(*detalhes); desvio != 0.0) opcoes.render.desvioDaAfinacao = desvio;
        }
        if (opcoes.render.flags.ligada(remix::flags::F_HARMONIA_VITERBI)) {  // tarefa 47.4
            opcoes.render.acordesDeMeioCompasso = remix::flags::acordesDeMeioCompasso(analise, *detalhes);
        }
        if (opcoes.render.flags.ligada(remix::flags::F_CHOPS_PITCH_NEURAL)) {  // Frente 2
            opcoes.render.f0VocalNeural = remix::flags::lerF0VocalNeural(*detalhes);
        }
        if (opcoes.render.flags.ligada(remix::flags::F_BATERIA_PECAS)) {  // Frente 3
            opcoes.render.bateriaPecas = remix::flags::lerBateriaPecas(planoJSON);
            for (std::size_t i = 0; i < plano.secoes.size() && i < opcoes.render.bateriaPecas.size(); ++i) {
                if (!opcoes.render.bateriaPecas[i]) continue;
                const auto &secao = plano.secoes[i];
                if (!analise.secao(secao.fonte)) {
                    throw ErroDeEntrada("render: a fonte da seção '" + secao.nome + "' não existe na análise.");
                }
                for (std::size_t p = 0; p < 4; ++p) {
                    if (opcoes.render.bateriaPecas[i]->pecas[p] && !stems->bateria_pecas[p]) {
                        throw ErroDeEntrada("render: a seção '" + secao.nome + "' pede a peça '" +
                                            std::string(remix::flags::NOMES_PECAS_BATERIA[p]) + "' sem o sub-stem correspondente.");
                    }
                }
            }
        }
        // F-GRADE-LOCAL (tarefa 36.9) e F-SMART-TEMPO: a análise com a grade refinada entra no render no lugar da de sempre (alteraAnalise),
        // com um cache de compassos esticados só deste render, porque a chave do cache compartilhado não tem a grade.
        std::optional<remix::flags::GradeLocal> grade;
        std::optional<remix::Analise> analiseSmart;
        if (opcoes.render.flags.ligada(remix::flags::F_SMART_TEMPO)) {
            analiseSmart = remix::flags::aplicarSmartTempo(analise, *detalhes);
            entrada.analise = &*analiseSmart;
        }
        if (opcoes.render.flags.ligada(remix::flags::F_GRADE_LOCAL)) {
            grade = remix::flags::gradeLocal(*entrada.analise, *detalhes);
            entrada.analise = &grade->analise;
        }
        // F-GRADE-NEURAL (tarefa 47.8): os inícios do modelo de beat e downbeat, do mesmo jeito; a precedência já tirou a F-GRADE-LOCAL e a
        // F-SMART-TEMPO
        std::optional<remix::flags::GradeNeural> neural;
        if (opcoes.render.flags.ligada(remix::flags::F_GRADE_NEURAL)) {
            neural = remix::flags::gradeNeural(analise, *detalhes);
            entrada.analise = &neural->analise;
        }

        remix::ContextoDoRender contexto;
        contexto.cancelamento = job ? &job->cancelamento : nullptr;
        contexto.progresso = job ? &job->progresso : nullptr;
        contexto.pool = &motor->pool;
        contexto.cache = (grade || analiseSmart || neural) ? nullptr : &motor->cache_compassos;
        if (stems->sintetizar_nota) {
            const RMSintetizarNota cb = stems->sintetizar_nota;
            void *ctx = stems->contexto_sintetizador;
            contexto.sintetizarNota = [cb, ctx](std::string_view instrumento, const std::vector<double> &notas,
                                                std::int64_t duracao, double taxa, double desvio, bool acento,
                                                int canaisEsperados) -> std::optional<remix::Audio> {
                if (duracao <= 0 || notas.empty()) return std::nullopt;
                const std::string nomeInst(instrumento);
                RMAudio *bruto = nullptr;
                const bool ok = cb(ctx, nomeInst.c_str(), notas.data(), static_cast<int32_t>(notas.size()), duracao, taxa, desvio, acento, &bruto);
                std::unique_ptr<RMAudio, decltype(&rm_audio_destruir)> guarda(bruto, &rm_audio_destruir);
                if (!ok || !guarda || !guarda->selado) return std::nullopt;
                if (guarda->audio.taxa != taxa || guarda->audio.canais != canaisEsperados) return std::nullopt;
                if (guarda->audio.amostras == duracao) return std::move(guarda->audio);
                remix::Audio ajustado(canaisEsperados, duracao, taxa);
                const std::int64_t copiar = std::min(guarda->audio.amostras, duracao);
                for (int32_t c = 0; c < canaisEsperados; ++c) {
                    if (copiar > 0) std::copy_n(guarda->audio.canal(c), static_cast<std::size_t>(copiar), ajustado.canal(c));
                }
                return ajustado;
            };
        }

        auto resultado = remix::renderizar(plano, entrada, opcoes.render, contexto);
        if (job) job->cancelamento.verificar();

        auto pronto = std::make_unique<RMRender>();
        pronto->json = paraJSON(resultado, opcoes).dump();
        pronto->metricas_v2 = std::move(resultado.metricasV2);
        pronto->master = std::make_unique<RMAudio>(std::move(resultado.audio));
        pronto->master->selado = true;
        for (auto &[nome, bus] : resultado.buses) {
            auto audio = std::make_unique<RMAudio>(std::move(bus));
            audio->selado = true;
            pronto->buses.emplace(nome, std::move(audio));
        }
        *render = pronto.release();
    });
}

extern "C" const char *rm_render_json(const RMRender *render) noexcept { return render ? render->json.c_str() : ""; }
extern "C" const char *rm_render_metricas_v2(const RMRender *render) noexcept { return render ? render->metricas_v2.c_str() : ""; }
extern "C" const RMAudio *rm_render_master(const RMRender *render) noexcept { return render ? render->master.get() : nullptr; }
extern "C" const RMAudio *rm_render_bus(const RMRender *render, const char *nome) noexcept {
    if (!render || !nome) return nullptr;
    const auto it = render->buses.find(nome);
    return it == render->buses.end() ? nullptr : it->second.get();
}
extern "C" void rm_render_destruir(RMRender *render) noexcept { delete render; }

extern "C" RMStatus rm_catalogo_de_flags(RMTexto **catalogo_json, RMTexto **erro) noexcept {
    return remix::proteger(erro, [&] {
        if (!catalogo_json) throw ErroDeEntrada("rm_catalogo_de_flags: argumento ausente.");
        *catalogo_json = nullptr;  // se faltar memória no meio, a saída fica nula, como nas outras funções
        *catalogo_json = new RMTexto(remix::flags::paraJSON(remix::flags::catalogo()).dump());
    });
}
