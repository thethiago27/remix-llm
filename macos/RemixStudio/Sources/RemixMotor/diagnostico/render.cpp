// Primitivas de diagnóstico do módulo render/ (time_stretch, afinar_formantes, esticar_compasso).
#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <vector>

#include "comum/erros.hpp"
#include "diagnostico/registro.hpp"
#include "ponte/dominio.hpp"
#include "render/esticamento.hpp"
#include "render/time_stretch.hpp"

namespace remix::diagnostico {
namespace {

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

OpcoesTimeStretch lerOpcoesTimeStretch(const json &p) {
    OpcoesTimeStretch opcoes;
    if (p.contains("stem") && p.at("stem").is_string()) {
        opcoes = opcoesTimeStretchPorStem(lerTipoDeStem(p.at("stem").get<std::string>()));
    }
    if (p.contains("high_quality")) opcoes.altaQualidade = p.at("high_quality").get<bool>();
    if (p.contains("alta_qualidade")) opcoes.altaQualidade = p.at("alta_qualidade").get<bool>();
    if (p.contains("transient_mode")) opcoes.transientes = lerTransientes(p.at("transient_mode").get<std::string>());
    if (p.contains("transientes")) opcoes.transientes = lerTransientes(p.at("transientes").get<std::string>());
    if (p.contains("transient_detector")) opcoes.detector = lerDetector(p.at("transient_detector").get<std::string>());
    if (p.contains("detector")) opcoes.detector = lerDetector(p.at("detector").get<std::string>());
    if (p.contains("retain_phase_continuity")) opcoes.continuidadeDeFase = p.at("retain_phase_continuity").get<bool>();
    if (p.contains("continuidade_de_fase")) opcoes.continuidadeDeFase = p.at("continuidade_de_fase").get<bool>();
    if (p.contains("use_long_fft_window")) {
        if (p.at("use_long_fft_window").is_null()) opcoes.janelaLonga = std::nullopt;
        else opcoes.janelaLonga = p.at("use_long_fft_window").get<bool>();
    }
    if (p.contains("janela_longa")) {
        if (p.at("janela_longa").is_null()) opcoes.janelaLonga = std::nullopt;
        else opcoes.janelaLonga = p.at("janela_longa").get<bool>();
    }
    if (p.contains("use_time_domain_smoothing")) opcoes.suavizacaoNoTempo = p.at("use_time_domain_smoothing").get<bool>();
    if (p.contains("suavizacao_no_tempo")) opcoes.suavizacaoNoTempo = p.at("suavizacao_no_tempo").get<bool>();
    if (p.contains("preserve_formants")) opcoes.preservarFormantes = p.at("preserve_formants").get<bool>();
    if (p.contains("preservar_formantes")) opcoes.preservarFormantes = p.at("preservar_formantes").get<bool>();
    return opcoes;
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
    // {"taxa"?, "fator": 1.0, "semitons": 0.0, "stem"?, ...opções do pedalboard...} + entrada RMAudio -> audio_saida
    r["time_stretch"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("time_stretch: áudio de entrada ausente.");
        const double taxa = c.parametros.value("taxa", c.entrada->taxa > 0.0 ? c.entrada->taxa : 44100.0);
        const double fator = c.parametros.value("fator", c.parametros.value("stretch_factor", 1.0));
        const double semitons = c.parametros.value("semitons", c.parametros.value("pitch_shift_in_semitones", 0.0));
        const OpcoesTimeStretch opcoes = lerOpcoesTimeStretch(c.parametros);
        auto saida = timeStretch(*c.entrada, taxa, fator, semitons, opcoes);
        c.saida = {{"canais", saida.canais}, {"amostras", saida.amostras}, {"taxa", saida.taxa}};
        c.audio_saida = std::make_unique<Audio>(std::move(saida));
    };

    // {"taxa"?, "semitons": 0.0} + entrada RMAudio -> audio_saida
    r["afinar_formantes"] = [](Contexto &c) {
        if (!c.entrada) throw ErroDeEntrada("afinar_formantes: áudio de entrada ausente.");
        const double taxa = c.parametros.value("taxa", c.entrada->taxa > 0.0 ? c.entrada->taxa : 44100.0);
        const double semitons = c.parametros.at("semitons").get<double>();
        auto saida = afinarComFormantes(*c.entrada, taxa, semitons);
        c.saida = {{"canais", saida.canais}, {"amostras", saida.amostras}, {"taxa", saida.taxa}};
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
}

}  // namespace remix::diagnostico
