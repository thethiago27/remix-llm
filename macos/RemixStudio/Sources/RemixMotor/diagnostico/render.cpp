// Primitivas de diagnóstico do módulo render/ (time_stretch, afinar_formantes, esticar_compasso, resolver_flags, grave_sat_multibanda, fx_sem_sub).
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstring>
#include <memory>
#include <optional>
#include <string>
#include <tuple>
#include <vector>

#include "comum/calibraveis.hpp"
#include "comum/erros.hpp"
#include "diagnostico/registro.hpp"
#include "efeitos/efeitos.hpp"
#include "ponte/dominio.hpp"
#include "render/esticamento.hpp"
#include "render/flags/flags.hpp"
#include "render/flags/fx_sem_sub.hpp"
#include "render/flags/grade_local.hpp"
#include "render/flags/grade_neural.hpp"
#include "render/flags/grave_sat.hpp"
#include "render/flags/groove_simbolico.hpp"
#include "render/flags/master_estudio.hpp"
#include "render/flags/sat_neural.hpp"
#include "render/flags/swing_vocal.hpp"
#include "render/flags/voz_estudio.hpp"
#include "render/flags/voz_micro_quant.hpp"
#include "render/grade.hpp"
#include "render/programacao.hpp"
#include "render/time_stretch.hpp"

namespace remix::diagnostico {
namespace {

// "meio_compasso" dos parâmetros (F-HARMONIA-VITERBI, tarefa 47.4): [[tônica, "maior" | "menor" | ""]]; ausente, nenhum
std::optional<std::vector<Acorde>> acordesDoParametro(const nlohmann::json &p) {
    if (!p.contains("meio_compasso")) return std::nullopt;
    std::vector<Acorde> acordes;
    for (const auto &par : p.at("meio_compasso")) {
        const auto q = par.at(1).get<std::string>();
        acordes.push_back({par.at(0).get<int>(), q == "maior" ? QualidadeDoAcorde::maior : (q == "menor" ? QualidadeDoAcorde::menor : QualidadeDoAcorde::indefinida)});
    }
    return acordes;
}

using nlohmann::json;

Transientes lerTransientes(const std::string &s) {
    if (s == "crisp") return Transientes::crisp;
    if (s == "mixed") return Transientes::mixed;
    if (s == "smooth") return Transientes::smooth;
    throw ErroDeEntrada("time_stretch: transient_mode inválido: " + s);
}

Detector lerDetector(const std::string &s) {
    if (s == "compound") return Detector::compound;
    if (s == "percussive") return Detector::percussive;
    if (s == "soft") return Detector::soft;
    throw ErroDeEntrada("time_stretch: transient_detector inválido: " + s);
}

TipoDeStem lerTipoDeStem(const std::string &s) {
    if (s == "vocal") return TipoDeStem::vocal;
    if (s == "bateria") return TipoDeStem::bateria;
    if (s == "harmonia" || s == "outros") return TipoDeStem::harmonia;
    throw ErroDeEntrada("tipo de stem inválido: " + s);
}

// Uma opção do time_stretch pelo nome do argumento do pedalboard ou pelo campo de OpcoesTimeStretch (nulo se nenhum veio).
const json *opcao(const json &p, const char *nomeNoPedalboard, const char *nomeNoMotor) {
    if (p.contains(nomeNoPedalboard)) return &p.at(nomeNoPedalboard);
    if (p.contains(nomeNoMotor)) return &p.at(nomeNoMotor);
    return nullptr;
}

// "stem" parte das opções de _opcoes_time_stretch; as opções explícitas valem por cima. Sem nenhuma, os padrões do pedalboard.
OpcoesTimeStretch lerOpcoesTimeStretch(const json &p) {
    OpcoesTimeStretch opcoes;
    if (p.contains("stem")) opcoes = opcoesTimeStretchPorStem(lerTipoDeStem(p.at("stem").get<std::string>()));
    if (const json *v = opcao(p, "high_quality", "alta_qualidade")) opcoes.altaQualidade = v->get<bool>();
    if (const json *v = opcao(p, "transient_mode", "transientes")) opcoes.transientes = lerTransientes(v->get<std::string>());
    if (const json *v = opcao(p, "transient_detector", "detector")) opcoes.detector = lerDetector(v->get<std::string>());
    if (const json *v = opcao(p, "retain_phase_continuity", "continuidade_de_fase")) opcoes.continuidadeDeFase = v->get<bool>();
    if (const json *v = opcao(p, "use_long_fft_window", "janela_longa")) {
        opcoes.janelaLonga = v->is_null() ? std::nullopt : std::optional<bool>(v->get<bool>());
    }
    if (const json *v = opcao(p, "use_time_domain_smoothing", "suavizacao_no_tempo")) opcoes.suavizacaoNoTempo = v->get<bool>();
    if (const json *v = opcao(p, "preserve_formants", "preservar_formantes")) opcoes.preservarFormantes = v->get<bool>();
    return opcoes;
}

json descreverAudio(const Audio &audio) {
    return {{"canais", audio.canais}, {"amostras", audio.amostras}, {"taxa", audio.taxa}};
}

json estatisticasCache(const CacheDeCompassos &cache) {
    return {
        {"orcamento_bytes", cache.orcamentoBytes()},
        {"bytes_usados", cache.bytesUsados()},
        {"quantidade", cache.quantidade()},
        {"despejos", cache.despejos()},
        {"acertos", cache.acertos()},
        {"faltas", cache.faltas()},
    };
}

}  // namespace

void registrar_render(Registro &r) {
    // pedalboard.time_stretch. {"taxa"? (a da entrada), "fator"|"stretch_factor"? (1), "semitons"|"pitch_shift_in_semitones"? (0),
    // "stem"?, opções com os nomes do pedalboard ou de OpcoesTimeStretch} + entrada RMAudio
    // -> {"canais", "amostras", "taxa", "opcoes_rubberband": flags de RubberBandStretcher::Options} + audio_saida
    r["time_stretch"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("time_stretch: áudio de entrada ausente.");
        const auto &p = c.parametros;
        const double taxa = p.value("taxa", c.entrada->taxa);
        const double fator = p.contains("fator") ? p.at("fator").get<double>() : p.value("stretch_factor", 1.0);
        const double semitons = p.contains("semitons") ? p.at("semitons").get<double>() : p.value("pitch_shift_in_semitones", 0.0);
        const OpcoesTimeStretch opcoes = lerOpcoesTimeStretch(p);
        auto saida = timeStretch(*c.entrada, taxa, fator, semitons, opcoes);
        c.saida = descreverAudio(saida);
        c.saida["opcoes_rubberband"] = opcoesDoRubberBand(opcoes);
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // Afinação com formantes dos chops. {"taxa"? (a da entrada), "semitons"} + entrada RMAudio -> {"canais", "amostras", "taxa"} + audio_saida
    r["afinar_formantes"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("afinar_formantes: áudio de entrada ausente.");
        const double taxa = c.parametros.value("taxa", c.entrada->taxa);
        auto saida = afinarComFormantes(*c.entrada, taxa, c.parametros.at("semitons").get<double>());
        c.saida = descreverAudio(saida);
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // Modos de "esticar_compasso":
    // 1. Padrão (compasso único): {"stem", "inicios_compasso"|"analise", "indice", "alvo", "transpor"?, "taxa"?, "usar_cache"?, "stem_id"?}
    // 2. Lote paralelo com cache ("chaves" presente): {"inicios_compasso"|"analise", "chaves": [...], "taxa"?, "job"?, "orcamento_bytes"?, "limpar_cache"?}
    // 3. Operações auxiliares ("operacao": "fatiar" | "ajustar_tamanho" | "aplicar_fades" | "cache_estado" | "cache_limpar")
    r["esticar_compasso"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const std::string operacao = p.value("operacao", std::string());

        if (operacao == "cache_estado") {
            if (!c.motor) throw ErroDeEntrada("esticar_compasso: motor ausente para cache_estado.");
            c.saida = estatisticasCache(c.motor->cache_compassos);
            c.saida["threads"] = c.motor->pool.threads();
            c.saida["cache_compassos_mb"] = c.motor->cache_compassos_mb;
            return;
        }
        if (operacao == "cache_limpar") {
            if (!c.motor) throw ErroDeEntrada("esticar_compasso: motor ausente para cache_limpar.");
            c.motor->cache_compassos.limpar();
            c.saida = estatisticasCache(c.motor->cache_compassos);
            return;
        }
        if (operacao == "fatiar") {
            if (!c.entrada) throw ErroDeEntrada("esticar_compasso(fatiar): áudio de entrada ausente.");
            auto fatia = fatiarComoNumPy(*c.entrada, p.at("inicio").get<std::int64_t>(), p.at("fim").get<std::int64_t>());
            c.saida = {{"canais", fatia.canais}, {"amostras", fatia.amostras}, {"taxa", fatia.taxa}};
            c.audio_saida = std::make_unique<Audio>(std::move(fatia));
            return;
        }
        if (operacao == "ajustar_tamanho") {
            if (!c.entrada) throw ErroDeEntrada("esticar_compasso(ajustar_tamanho): áudio de entrada ausente.");
            auto saida = ajustarTamanho(*c.entrada, p.at("n").get<std::int64_t>());
            c.saida = {{"canais", saida.canais}, {"amostras", saida.amostras}, {"taxa", saida.taxa}};
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }
        if (operacao == "aplicar_fades") {
            if (!c.entrada) throw ErroDeEntrada("esticar_compasso(aplicar_fades): áudio de entrada ausente.");
            Audio saida = *c.entrada;
            aplicarFades(saida, p.at("n").get<std::int64_t>());
            c.saida = {{"canais", saida.canais}, {"amostras", saida.amostras}, {"taxa", saida.taxa}};
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }

        if (!c.entrada) throw ErroDeEntrada("esticar_compasso: áudio de entrada ausente.");
        const double taxa = p.value("taxa", c.entrada->taxa > 0.0 ? c.entrada->taxa : static_cast<double>(SR_RENDER));

        Analise analise;
        if (p.contains("analise")) {
            analise = lerAnalise(p.at("analise"));
        } else {
            analise.iniciosCompasso = p.at("inicios_compasso").get<std::vector<double>>();
        }

        // Modo lote paralelo com cache (Algoritmo 2)
        if (p.contains("chaves")) {
            if (!c.motor) throw ErroDeEntrada("esticar_compasso(lote): motor ausente.");
            if (p.value("limpar_cache", false)) c.motor->cache_compassos.limpar();
            if (p.contains("orcamento_bytes")) {
                c.motor->cache_compassos.definirOrcamentoBytes(p.at("orcamento_bytes").get<std::size_t>());
            }

            const IdDoAudio stemIdPadrao = p.value("stem_id", static_cast<IdDoAudio>(1));
            std::vector<ChaveDeCompasso> chaves;
            for (const auto &item : p.at("chaves")) {
                ChaveDeCompasso k;
                k.stem = item.value("stem_id", stemIdPadrao);
                k.tipo = lerTipoDeStem(item.value("stem", std::string("vocal")));
                k.indice = item.at("indice").get<int>();
                k.alvo = item.at("alvo").get<std::int64_t>();
                k.transpor = item.value("transpor", 0);
                chaves.push_back(k);
            }

            StemsParaEsticar stems;
            // Associa a entrada aos três papéis pelo mesmo ID (e se houver stems por ponteiro, usa-os)
            stems.vocal = {stemIdPadrao, c.entrada};
            stems.bateria = {p.value("stem_id_bateria", stemIdPadrao), c.entrada};
            stems.harmonia = {p.value("stem_id_harmonia", stemIdPadrao), c.entrada};

            ContextoDeEsticamento ctx;
            ctx.pool = &c.motor->pool;
            RMJob *job = nullptr;
            if (p.contains("job") && !p.at("job").is_null()) {
                job = reinterpret_cast<RMJob *>(static_cast<std::uintptr_t>(p.at("job").get<std::uint64_t>()));
                if (job) {
                    ctx.cancelamento = &job->cancelamento;
                    ctx.progresso = &job->progresso;
                }
            }

            const auto unicas = normalizarChaves(chaves);
            const auto ausentesAntes = c.motor->cache_compassos.ausentes(unicas).size();
            const auto mapa = prepararEsticamentos(chaves, analise, stems, c.motor->cache_compassos, ctx, taxa);

            std::int64_t totalAmostras = 0;
            json amostrasPorChave = json::array();
            for (const auto &k : chaves) {
                const auto &a = *mapa.at(k);
                totalAmostras += a.amostras;
                amostrasPorChave.push_back(a.amostras);
            }

            if (p.value("retornar_concatenado", true)) {
                Audio concat(c.entrada->canais, totalAmostras, taxa);
                std::int64_t cursor = 0;
                for (const auto &k : chaves) {
                    const auto &a = *mapa.at(k);
                    for (std::int32_t ch = 0; ch < concat.canais; ++ch) {
                        if (a.amostras > 0) {
                            std::memcpy(concat.canal(ch) + cursor, a.canal(ch),
                                        static_cast<std::size_t>(a.amostras) * sizeof(float));
                        }
                    }
                    cursor += a.amostras;
                }
                c.audio_saida = std::make_unique<Audio>(std::move(concat));
            }

            json presentes = json::array();
            for (const auto &k : chaves) {
                presentes.push_back(c.motor->cache_compassos.contem(k));
            }

            c.saida = estatisticasCache(c.motor->cache_compassos);
            c.saida["threads"] = c.motor->pool.threads();
            c.saida["total_pedidos"] = chaves.size();
            c.saida["unicos"] = unicas.size();
            c.saida["ausentes_antes"] = ausentesAntes;
            c.saida["amostras_por_chave"] = amostrasPorChave;
            c.saida["presentes_no_cache"] = presentes;
            c.saida["crossfade"] = CROSSFADE;
            return;
        }

        // Modo compasso único
        ChaveDeCompasso k;
        k.stem = p.value("stem_id", static_cast<IdDoAudio>(1));
        k.tipo = lerTipoDeStem(p.value("stem", std::string("vocal")));
        k.indice = p.at("indice").get<int>();
        k.alvo = p.at("alvo").get<std::int64_t>();
        k.transpor = p.value("transpor", 0);

        const bool usarCache = p.value("usar_cache", false);
        if (usarCache && c.motor) {
            if (p.contains("orcamento_bytes")) {
                c.motor->cache_compassos.definirOrcamentoBytes(p.at("orcamento_bytes").get<std::size_t>());
            }
            bool hit = false;
            std::shared_ptr<const Audio> ptr = c.motor->cache_compassos.obter(k);
            if (ptr) {
                hit = true;
            } else {
                ptr = c.motor->cache_compassos.inserir(k, esticarCompasso(*c.entrada, analise, k, taxa));
            }
            c.saida = estatisticasCache(c.motor->cache_compassos);
            c.saida["cache_hit"] = hit;
            c.saida["canais"] = ptr->canais;
            c.saida["amostras"] = ptr->amostras;
            c.saida["taxa"] = ptr->taxa;
            c.saida["crossfade"] = CROSSFADE;
            c.audio_saida = std::make_unique<Audio>(*ptr);
            return;
        }

        auto saida = esticarCompasso(*c.entrada, analise, k, taxa);
        c.saida = {
            {"canais", saida.canais},
            {"amostras", saida.amostras},
            {"taxa", saida.taxa},
            {"crossfade", CROSSFADE},
        };
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };
    // render.resolver_nota_baixo. {"analise", "plano", "secao" (índice), "compasso", "meio_compasso"? ([[tônica, qualidade]], tarefa 47.4)}
    // -> {"midi"}; a transposição vem do plano
    r["resolver_nota_baixo"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto analise = lerAnalise(p.at("analise"));
        const auto plano = lerPlano(p.at("plano"));
        const auto &secao = plano.secoes.at(p.at("secao").get<std::size_t>());
        const Secao *fonte = secao.fonte.empty() ? nullptr : analise.secao(secao.fonte);
        const Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        const auto meio = acordesDoParametro(p);
        c.saida = {{"midi", resolverNotaBaixo(analise, tom, secao, fonte, p.at("compasso").get<int>(), plano.transporSemitons, nullptr,
                                              meio ? &*meio : nullptr)}};
    };

    // render.resolver_notas_camada. {"analise", "plano", "secao", "camada" (índice), "compasso", "batida", "anterior"?, "piso"? (tarefa 47.2),
    // "meio_compasso"? e "passo"? (tarefa 47.4)} -> {"notas"}
    r["resolver_notas_camada"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto analise = lerAnalise(p.at("analise"));
        const auto plano = lerPlano(p.at("plano"));
        const auto &secao = plano.secoes.at(p.at("secao").get<std::size_t>());
        const Secao *fonte = secao.fonte.empty() ? nullptr : analise.secao(secao.fonte);
        const Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        const std::vector<double> anterior = p.value("anterior", std::vector<double>{});
        const auto meio = acordesDoParametro(p);
        c.saida = {{"notas", resolverNotasCamada(analise, tom, secao.sintes.at(p.at("camada").get<std::size_t>()), secao, fonte,
                                                 p.at("compasso").get<int>(), p.at("batida").get<int>(), plano.transporSemitons, anterior, nullptr,
                                                 p.value("piso", 0), meio ? &*meio : nullptr, p.value("passo", 0))}};
    };

    // F-GROOVE-SIMBOLICO (tarefa 47.2): um toque de sinte com o groove do campo da seção (ou o padrão), como o render e o MIDI o tocam.
    // {"analise", "plano", "secao", "camada", "compasso", "batida", "passo", "anterior"?} ->
    // {"notas" (com a dobra), "conduzidas" (sem a dobra: o "anterior" do toque seguinte), "piso", "atraso_s"}
    r["groove_sinte"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto analise = lerAnalise(p.at("analise"));
        const auto plano = lerPlano(p.at("plano"));
        const auto indice = p.at("secao").get<std::size_t>();
        const auto &secao = plano.secoes.at(indice);
        const auto groove = flags::lerGroove(p.at("plano")).daSecao(indice);
        const auto indiceDaCamada = p.at("camada").get<std::size_t>();
        const auto &camada = secao.sintes.at(indiceDaCamada);
        const Secao *fonte = secao.fonte.empty() ? nullptr : analise.secao(secao.fonte);
        const Tonalidade tom = plano.tom.value_or(analise.tonalidade);
        const int k = p.at("compasso").get<int>();
        const int piso = flags::pisoDaConducao(secao);
        const auto conduzidas = resolverNotasCamada(analise, tom, camada, secao, fonte, k, p.at("batida").get<int>(), plano.transporSemitons,
                                                    p.value("anterior", std::vector<double>{}), nullptr, piso);
        auto notas = conduzidas;
        if (flags::comDobra(secao, camada, k, groove)) flags::dobrarNaOitava(notas);
        c.saida = {{"notas", notas}, {"conduzidas", conduzidas}, {"piso", piso},
                   {"atraso_s", flags::atrasoDoSinte(secao, indiceDaCamada, k, p.at("passo").get<int>(), groove)}};
    };

    // F-GROOVE-SIMBOLICO (tarefa 47.1): a bateria de um compasso com o groove do campo da seção (ou o padrão), a mesma do render e do MIDI.
    // {"plano", "secao" (índice), "compasso", "breque"? (a seção tem breque honrado)} ->
    // {"golpes": [{"peca" (0 kick, 1 clap, 2 hat, 3 perc, 4 caixa), "passo", "simbolo", "ganho", "atraso_s"}]}
    r["groove_bateria"] = [](Contexto &c) {
        const auto &p = c.parametros;
        const auto plano = lerPlano(p.at("plano"));
        const auto groove = flags::lerGroove(p.at("plano"));
        const auto indice = p.at("secao").get<std::size_t>();
        const auto &secao = plano.secoes.at(indice);
        const int k = p.at("compasso").get<int>();
        std::array<std::string, 4> padroes = {std::string(padraoDoCompasso(secao.kick, k)), std::string(padraoDoCompasso(secao.clap, k)),
                                               std::string(padraoDoCompasso(secao.hat, k)), std::string(padraoDoCompasso(secao.perc, k))};
        if (std::ranges::find(secao.fx, Efeito::virada) != secao.fx.end() && k == secao.compassos - 1) {
            padroes[1] = std::string(PASSOS_POR_COMPASSO, 'x');
        }
        const bool ocupado = flags::ultimoCompassoOcupado(secao, k, p.value("breque", false));
        nlohmann::json golpes = nlohmann::json::array();
        for (const auto &g : flags::bateriaComGroove(padroes, secao, plano.kit, k, groove.daSecao(indice), ocupado)) {
            golpes.push_back({{"peca", static_cast<int>(g.peca)}, {"passo", g.passo}, {"simbolo", std::string(1, g.simbolo)}, {"ganho", g.ganho},
                              {"atraso_s", g.atrasoS}});
        }
        c.saida = {{"golpes", std::move(golpes)}};
    };

    // F-GROOVE-SIMBOLICO (tarefa 47.1): as batidas do baixo com as aproximações, as mesmas do render e do MIDI.
    // {"batidas": [[compasso, passo, "x"]], "midis", "groove"?, "tonica", "modo"} -> {"batidas": [[compasso, passo, "x", midi]]}
    r["groove_baixo"] = [](Contexto &c) {
        const auto &p = c.parametros;
        std::vector<std::tuple<int, int, char>> batidas;
        for (const auto &b : p.at("batidas")) batidas.emplace_back(b.at(0).get<int>(), b.at(1).get<int>(), b.at(2).get<std::string>().at(0));
        const auto midis = p.at("midis").get<std::vector<int>>();
        const nlohmann::json planoDoCampo = {{"secoes", nlohmann::json::array({{{"groove", p.value("groove", nlohmann::json())}}})}};
        const Tonalidade tom{p.at("tonica").get<int>(), p.at("modo").get<std::string>() == "menor" ? Modo::menor : Modo::maior};
        nlohmann::json saida = nlohmann::json::array();
        for (const auto &b : flags::baixoComGroove(batidas, midis, flags::lerGroove(planoDoCampo).daSecao(0), tom, nullptr)) {
            saida.push_back({b.compasso, b.passo, std::string(1, b.simbolo), b.midi});
        }
        c.saida = {{"batidas", std::move(saida)}};
    };

    // F-GRAVE-SAT-MULTIBANDA (tarefa 34.4): a saturação da flag, a mesma da pegada do render com a flag.
    // {"drive_db", "crossover_hz"? (L-GRAVE-SAT-CROSSOVER-HZ)} + entrada RMAudio -> {"canais", "amostras", "taxa"} + audio_saida
    r["grave_sat_multibanda"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("grave_sat_multibanda: áudio de entrada ausente.");
        const auto drive = c.parametros.at("drive_db").get<float>();
        const double crossover = c.parametros.value("crossover_hz", calibraveis::GRAVE_SAT_CROSSOVER_HZ);
        auto saida = flags::saturarSoAcimaDoCrossover(*c.entrada, drive, crossover, static_cast<int>(c.entrada->taxa));
        c.saida = descreverAudio(saida);
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // F-FX-SEM-SUB (tarefa 34.10): o passa-alta da flag, o mesmo da sirene, do riser e do molhado dos chops e dos sintes no render.
    // {"crossover_hz"? (L-FX-SEM-SUB-CROSSOVER-HZ)} + entrada RMAudio -> {"canais", "amostras", "taxa"} + audio_saida
    r["fx_sem_sub"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("fx_sem_sub: áudio de entrada ausente.");
        const double crossover = c.parametros.value("crossover_hz", calibraveis::FX_SEM_SUB_CROSSOVER_HZ);
        Audio saida = *c.entrada;
        flags::tirarOSub(saida, crossover, static_cast<int>(c.entrada->taxa));
        c.saida = descreverAudio(saida);
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // F-SWING-VOCAL (tarefa 36.7): o atraso das semicolcheias da voz, o mesmo que o render aplica ao bus vocal.
    // {"bpm", "swing", "compassos", "fracao"? (L-SWING-VOCAL-FRACAO), "sr"? (a da entrada)} + entrada RMAudio -> {"canais", "amostras", "taxa"} + audio_saida
    r["swing_vocal"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("swing_vocal: áudio de entrada ausente.");
        Grade grade;
        grade.bpm = c.parametros.at("bpm").get<double>();
        grade.swing = c.parametros.at("swing").get<double>();
        grade.sr = static_cast<int>(c.parametros.value("sr", c.entrada->taxa));
        const double fracao = c.parametros.value("fracao", calibraveis::SWING_VOCAL_FRACAO);
        Audio saida = *c.entrada;
        flags::aplicarSwingNaVoz(saida, grade, c.parametros.at("compassos").get<int>(), fracao);
        c.saida = descreverAudio(saida);
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // F-GRADE-LOCAL (tarefa 36.9): a grade da análise por bloco, a mesma que o render usa com a flag.
    // {"analise": análise JSON, "detalhes": detalhes.json} -> {"inicios_compasso": [...], "fases": [{"compassos", "contraste", "atraso_ms", "origem"}]}
    r["grade_local"] = [](Contexto &c) {
        const auto refinada = flags::gradeLocal(lerAnalise(c.parametros.at("analise")), c.parametros.at("detalhes"));
        json fases = json::array();
        for (const auto &f : refinada.fases) {
            fases.push_back({{"compassos", {f.primeiro, f.ultimo}}, {"contraste", f.contraste}, {"atraso_ms", f.atrasoMs}, {"origem", f.origem}});
        }
        c.saida = {{"inicios_compasso", refinada.analise.iniciosCompasso}, {"fases", std::move(fases)}};
    };

    // F-GRADE-NEURAL (tarefa 47.8): a análise com a grade neural dos detalhes, a mesma que o render usa com a flag.
    // {"analise": análise JSON, "detalhes": detalhes.json} -> {"inicios_compasso", "deslocamento_tempos", "confianca", "modelo"}
    r["grade_neural"] = [](Contexto &c) {
        const auto neural = flags::gradeNeural(lerAnalise(c.parametros.at("analise")), c.parametros.at("detalhes"));
        c.saida = {{"inicios_compasso", neural.analise.iniciosCompasso}, {"deslocamento_tempos", neural.deslocamentoTempos},
                   {"confianca", neural.confianca}, {"modelo", neural.modelo}};
    };

    // F-SAT-NEURAL (tarefa 47.9): o modelo de saturação pelo BNNS Graph. {"modelo": caminho do .mlmodelc, "drive", "bus"?: false} + entrada
    // RMAudio -> {"canais", "amostras", "taxa"} + audio_saida. Sem "bus", cada canal pelo modelo, em overlap-save, sem mudar o nível; com
    // "bus": true, a saturação do bus do render (a entrada no nível do modelo e a saída com o RMS de antes).
    r["saturacao_bnns"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("saturacao_bnns: áudio de entrada ausente.");
        std::string erro;
        std::shared_ptr<efeitos::SaturacaoBNNS> modelo = efeitos::SaturacaoBNNS::abrir(c.parametros.at("modelo").get<std::string>(), erro);
        if (!modelo) throw ErroDeEntrada("saturacao_bnns: " + erro + ".");
        const auto drive = c.parametros.at("drive").get<double>();
        Audio saida = *c.entrada;
        if (c.parametros.value("bus", false)) {
            flags::SaturacaoNeural saturacao{{}, modelo};
            saturacao.plano.drive = drive;
            saturacao.plano.bypassBelowHz = c.parametros.value("bypass_below_hz", 0.0);
            flags::saturarBus(saida, saturacao);
        } else {
            for (int32_t canal = 0; canal < saida.canais; ++canal) modelo->processar(saida.canal(canal), saida.amostras, static_cast<float>(drive));
        }
        c.saida = descreverAudio(saida);
        c.saida["versao"] = modelo->versao();
        c.saida["bloco"] = modelo->tamanhoDoBloco();
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // flags::resolver e os avisos dos campos do formato 2 com um catálogo sintético (tarefas 33.1 e 33.5), porque o do motor nasce vazio.
    // {"opcoes": {"flags"?}, "catalogo": [{"id", "ignorar"?: motivo do pré-requisito que falta, "campos"?: [campos do formato 2], "campos_raiz"?: [os da raiz]}],
    //  "plano"?: plano JSON} -> {"flags_efetivas", "avisos"}, na ordem do render: os das flags desligadas e depois os dos campos
    r["resolver_flags"] = [](Contexto &c) {
        flags::Catalogo catalogo;
        for (const auto &item : c.parametros.at("catalogo")) {
            flags::DefinicaoDeFlag definicao;
            definicao.id = item.at("id").get<std::string>();
            if (item.contains("ignorar")) {
                definicao.motivoParaIgnorar = [motivo = item.at("ignorar").get<std::string>()](const flags::ContextoDasFlags &) { return motivo; };
            }
            if (item.contains("campos")) definicao.camposDoPlano = item.at("campos").get<std::vector<std::string>>();
            if (item.contains("campos_raiz")) definicao.camposDaRaiz = item.at("campos_raiz").get<std::vector<std::string>>();
            catalogo.push_back(std::move(definicao));
        }
        auto resolvidas = flags::resolver(c.parametros.value("opcoes", json::object()), catalogo, {});
        if (c.parametros.contains("plano")) {
            for (auto &aviso : flags::avisosDosCamposDoFormato2(c.parametros.at("plano"), catalogo, resolvidas)) resolvidas.avisos.push_back(std::move(aviso));
        }
        c.saida = {{"flags_efetivas", resolvidas.efetivas}, {"avisos", resolvidas.avisos}};
    };

    // F-MASTER-ESTUDIO: cadeia completa de masterização de estúdio (ou estágio isolado) para testes unitários.
    // {"lufs_alvo"?, "agressivo"?, "perfil"?, "largura"?, "cola"?, "respeitar_reducao_maxima"?, "estagio"?: "completo" | "spread" | "match_eq" | "multibanda" | "carater"} + RMAudio
    r["master_estudio"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("master_estudio: áudio de entrada ausente.");
        const auto &p = c.parametros;
        const int sr = static_cast<int>(c.entrada->taxa);
        const std::int64_t fim = p.value("fim_musical", c.entrada->amostras);
        const bool agressivo = p.value("agressivo", false);
        flags::MasterDoPlano config = flags::padraoDeMaster(agressivo ? flags::PerfilDeMaster::funk : flags::PerfilDeMaster::house);
        if (p.contains("perfil") || p.contains("largura") || p.contains("cola")) {
            json masterObj = json::object();
            if (p.contains("perfil")) masterObj["perfil"] = p.at("perfil");
            if (p.contains("largura")) masterObj["largura"] = p.at("largura");
            if (p.contains("cola")) masterObj["cola"] = p.at("cola");
            config = flags::lerMaster(json{{"master", masterObj}}, agressivo);
        }
        const std::string estagio = p.value("estagio", std::string("completo"));
        if (estagio == "spread") {
            double fator = 1.0, corrAntes = 1.0, corrDepois = 1.0;
            Audio saida = flags::aplicarSpreadMidSideSeguro(*c.entrada, fim, config.largura, sr, &fator, &corrAntes, &corrDepois);
            c.saida = descreverAudio(saida);
            c.saida["fator_spread"] = fator;
            c.saida["correlacao_antes"] = corrAntes;
            c.saida["correlacao_depois"] = corrDepois;
            c.saida["correlacao_segura_depois"] = flags::correlacaoDeFaseSegura(saida, std::min(fim, saida.amostras), sr);
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }
        if (estagio == "match_eq") {
            std::array<double, 6> ganhos{};
            Audio saida = flags::aplicarMatchEqAdaptativo(*c.entrada, fim, config.perfil, sr, &ganhos);
            c.saida = descreverAudio(saida);
            c.saida["perfil"] = flags::nome(config.perfil);
            c.saida["ganhos_db"] = ganhos;
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }
        const bool compEstudio = p.value("comp_estudio", false);
        if (estagio == "multibanda") {
            Audio saida = flags::aplicarCompressorMultibanda(*c.entrada, config.cola, sr, compEstudio);
            c.saida = descreverAudio(saida);
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }
        if (estagio == "carater") {
            Audio saida = flags::aplicarCaraterAnalogoComCompensacao(
                *c.entrada, config.cola, config.perfil == flags::PerfilDeMaster::transparente, sr);
            c.saida = descreverAudio(saida);
            c.audio_saida = std::make_unique<Audio>(std::move(saida));
            return;
        }
        flags::RelatorioMasterEstudio rel;
        const double lufsAlvo = p.value("lufs_alvo", agressivo ? -8.0 : -10.0);
        const bool respeitarMax = p.value("respeitar_reducao_maxima", false);
        Audio saida = flags::masterizarEstudio(*c.entrada, fim, lufsAlvo, config, sr, nullptr, respeitarMax, &rel, compEstudio);
        c.saida = descreverAudio(saida);
        c.saida["perfil"] = rel.perfil;
        c.saida["largura"] = rel.largura;
        c.saida["cola"] = rel.cola;
        c.saida["lufs_entrada"] = rel.lufsEntrada;
        c.saida["lufs_saida"] = rel.lufsSaida;
        c.saida["correlacao_antes"] = rel.correlacaoAntes;
        c.saida["correlacao_depois"] = rel.correlacaoDepois;
        c.saida["fator_spread"] = rel.fatorSpread;
        c.saida["ganhos_match_eq_db"] = rel.ganhosMatchEqDb;
        c.saida["release_estagio2_ms"] = rel.releaseEstagio2Ms;
        c.saida["reducao_pico_db"] = rel.reducaoPicoDb;
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // F-VOZ-ESTUDIO: cadeia vocal de estúdio (HPF, EQ dinâmico de lama, de-esser split-band e presença/ar).
    r["voz_estudio"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("voz_estudio: áudio de entrada ausente.");
        flags::RelatorioVozEstudio rel;
        Audio saida = flags::processarVozEstudio(*c.entrada, static_cast<int>(c.entrada->taxa), &rel);
        c.saida = descreverAudio(saida);
        c.saida["reducao_media_deesser_db"] = rel.reducaoMediaDeEsserDb;
        c.saida["reducao_maxima_deesser_db"] = rel.reducaoMaximaDeEsserDb;
        c.saida["reducao_media_lama_db"] = rel.reducaoMediaLamaDb;
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // F-VOZ-MICRO-QUANT (Frente 2): micro-quantização de ataques vocais via WSOLA para testes unitários isolados.
    r["voz_micro_quant"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("voz_micro_quant: áudio de entrada ausente.");
        const auto &p = c.parametros;
        Plano plano;
        plano.bpm = p.at("bpm").get<double>();
        if (p.contains("secoes")) {
            for (const auto &item : p.at("secoes")) {
                SecaoDoPlano s;
                s.nome = item.value("nome", std::string("secao"));
                s.compassos = item.at("compassos").get<int>();
                const std::string vocal = item.value("vocal", std::string("normal"));
                if (vocal == "normal") s.vocal = ModoVocal::normal;
                else if (vocal == "loop") s.vocal = ModoVocal::loop;
                else if (vocal == "stutter") s.vocal = ModoVocal::stutter;
                else s.vocal = ModoVocal::nenhum;
                plano.secoes.push_back(std::move(s));
            }
        } else {
            SecaoDoPlano s;
            s.nome = "unico";
            s.compassos = p.at("compassos").get<int>();
            s.vocal = ModoVocal::normal;
            plano.secoes.push_back(std::move(s));
        }
        Grade grade{plano.bpm, static_cast<int>(c.entrada->taxa), 0.0};
        const double maxMs = p.value("max_ms", calibraveis::VOZ_QUANT_MAX_MS);
        const double capMs = p.value("captura_ms", calibraveis::VOZ_QUANT_CAPTURA_MS);
        const double forca = p.value("forca", calibraveis::VOZ_QUANT_FORCA);
        Audio saida = *c.entrada;
        flags::RelatorioVozMicroQuant rel;
        flags::microQuantizarVoz(saida, plano, grade, maxMs, capMs, forca, &rel);
        c.saida = descreverAudio(saida);
        c.saida["ataques_detectados"] = rel.ataquesDetectados;
        c.saida["ataques_ajustados"] = rel.ataquesAjustados;
        c.saida["deslocamento_medio_ms"] = rel.deslocamentoMedioMs;
        c.saida["deslocamento_maximo_ms"] = rel.deslocamentoMaximoMs;
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };
}

}  // namespace remix::diagnostico
