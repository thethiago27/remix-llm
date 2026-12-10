import Foundation
import Testing
@testable import RemixCore

// Tarefa 31.1: o painel Diagnóstico mostra as métricas v2 por seção e por compasso sobre a forma de onda. A conta é a do `DiagnosticoDoRender`.

@Suite("Painel Diagnóstico (tarefa 31.1)")
struct DiagnosticoTests {
    static let texto = """
    {"global": {"lufs_integrado": -8.9, "true_peak_dbtp": -0.8, "plr_db": 8.1, "lra_lu": null},
     "secoes": [
      {"nome": "build_1", "compassos": 2, "inicio_s": 0.0, "fim_s": 8.0, "lufs_integrado": -12.0, "lufs_short_term": {"p10": -13.0, "p50": -12.5, "max": -11.0},
       "limiter_reducao_db": {"p50": 0.1, "p95": 1.5, "max": 3.0}, "grave_parcela_do_pico": 0.3, "smr_presenca_db_por_compasso": [4.0, null],
       "choque_por_compasso": [0.1, null], "emendas_queda_db_mediana": -3.0, "voz_ataques_atraso_ms": {"p50": 3.0, "p90": 12.0}, "impacto": null},
      {"nome": "drop_1", "compassos": 3, "inicio_s": 8.0, "fim_s": 20.0, "lufs_integrado": -8.0, "lufs_short_term": null, "limiter_reducao_db": null,
       "grave_parcela_do_pico": null, "smr_presenca_db_por_compasso": [1.0, -2.0, 0.5], "choque_por_compasso": [0.0, 0.4, 0.2],
       "emendas_queda_db_mediana": null, "voz_ataques_atraso_ms": null, "impacto": {"delta_momentary_lu": 3.5, "delta_grave_db": 9.0, "delta_fluxo": 0.12}}
     ]}
    """

    @Test("uma linha por seção e um ponto por compasso, com null onde o Modelo 8 traz null, e os compassos caem dentro da seção")
    func secoesECompassos() throws {
        let d = DiagnosticoDoRender(metricas: try MetricasV2(texto: Self.texto))
        #expect(d.lufsIntegrado == -8.9 && d.truePeakDBTP == -0.8 && d.plrDB == 8.1 && d.lraLU == nil)
        #expect(d.secoes.map(\.nome) == ["build_1", "drop_1"])
        let build = d.secoes[0], drop = d.secoes[1]
        #expect(build.shortTermP50 == -12.5 && build.limiterReducaoP95Db == 1.5 && build.graveParcelaDoPico == 0.3)
        #expect(build.emendasQuedaDb == -3.0 && build.ataquesAtrasoP90Ms == 12.0 && build.impactoLU == nil)
        #expect(drop.shortTermP50 == nil && drop.limiterReducaoP95Db == nil && drop.emendasQuedaDb == nil)
        #expect(drop.impactoLU == 3.5 && drop.impactoGraveDB == 9.0 && drop.impactoFluxo == 0.12)
        #expect(d.masterEstudio == nil)
        #expect(d.compassos.count == 5)
        #expect(d.compassos.map(\.smrDb) == [4.0, nil, 1.0, -2.0, 0.5])
        #expect(d.compassos.map(\.choque) == [0.1, nil, 0.0, 0.4, 0.2])
        #expect(d.compassos[0].inicioS == 0 && d.compassos[1].fimS == 8.0 && d.compassos[2].inicioS == 8.0 && d.compassos[4].fimS == 20.0)
        #expect(d.compassos.allSatisfy { $0.fimS > $0.inicioS })
        #expect(d.compassos.map(\.indiceNaSecao) == [0, 1, 0, 1, 2] && d.compassos.map(\.secao) == ["build_1", "build_1", "drop_1", "drop_1", "drop_1"])
    }

    @Test("sem métricas por compasso a seção aparece na tabela e não tem ponto na forma de onda; seção sem nome ou sem tempo é ignorada")
    func secaoSemCompassos() throws {
        let texto = """
        {"global": {}, "secoes": [{"nome": "so_tabela", "compassos": 0, "inicio_s": 1.0, "fim_s": 2.0, "lufs_integrado": -10.0},
                                   {"compassos": 2, "inicio_s": 0.0, "fim_s": 1.0}, {"nome": "sem_tempo", "compassos": 1}]}
        """
        let d = DiagnosticoDoRender(metricas: try MetricasV2(texto: texto))
        #expect(d.secoes.map(\.nome) == ["so_tabela"] && d.secoes[0].lufsIntegrado == -10.0 && d.compassos.isEmpty)
        #expect(d.lufsIntegrado == nil)
    }

    @Test("RelatorioMasterEstudio lê master_estudio de render.json (nulo quando ausente) e propaga em DiagnosticoDoRender")
    func relatorioMasterEstudio() throws {
        let renderSem = try LeitorJSON.ler(#"{"fim_musical":100,"lufs_alvo":-10.0,"marcos":[],"buses":[],"flags_efetivas":[],"avisos":[]}"#)
        #expect(RelatorioMasterEstudio(renderJSON: renderSem) == nil)

        let renderCom = try LeitorJSON.ler("""
        {
          "fim_musical": 100, "lufs_alvo": -10.0, "marcos": [], "buses": [], "flags_efetivas": ["F-MASTER-ESTUDIO"], "avisos": [],
          "master_estudio": {
            "perfil": "brazilian_bass", "largura": 0.4, "cola": 0.65, "fator_spread": 1.12,
            "correlacao_antes": 0.88, "correlacao_depois": 0.84,
            "ganhos_match_eq_db": [1.5, 0.8, -0.4, -0.1, -0.3, -0.9],
            "release_estagio2_ms": 95.0, "reducao_pico_db": 1.8
          }
        }
        """)
        let rel = try #require(RelatorioMasterEstudio(renderJSON: renderCom))
        #expect(rel.perfil == "brazilian_bass" && rel.largura == 0.4 && rel.cola == 0.65 && rel.ganhosMatchEqDb.count == 6)
        let diag = DiagnosticoDoRender(metricas: try MetricasV2(texto: Self.texto), masterEstudio: rel)
        #expect(diag.masterEstudio == rel)
    }

    // Achado B4 da revisão do fecho da R5: o painel contra um arquivo real. É o `metricas-v2.json` do render v1 de Hot & Sexy
    // (`renders/153c38a01d5f458d/` do projeto 63B82031), copiado na R5b para `qualidade/linha-de-base-v1-2026-11-30/hot-sexy/` com o SHA-256 no
    // manifesto. A conferência campo a campo lê o mesmo arquivo pelo `JSONSerialization`, sem passar pelo `MetricasV2`.
    @Test("o metricas-v2.json real do render 153c38a0 de Hot & Sexy monta o painel campo a campo: 9 seções, 84 compassos e null onde o arquivo traz null",
          .enabled(if: Referencias.locaisDisponiveis))
    func metricasReais() throws {
        let pasta = Referencias.locais.appendingPathComponent("qualidade/linha-de-base-v1-2026-11-30", isDirectory: true)
        let manifesto = try JSONSerialization.jsonObject(with: Data(contentsOf: pasta.appendingPathComponent("manifesto.json"))) as? [String: Any]
        let entrada = try #require((manifesto?["arquivos"] as? [String: [String: Any]])?["hot-sexy/metricas-v2.json"])
        #expect(entrada["job"] as? String == "153c38a01d5f458d")
        let arquivo = pasta.appendingPathComponent("hot-sexy/metricas-v2.json")
        #expect(GerenciadorDePesos.sha256(de: arquivo) == entrada["sha256"] as? String, "a cópia mudou desde a R5b")
        let dados = try Data(contentsOf: arquivo)
        let d = DiagnosticoDoRender(metricas: try MetricasV2(texto: String(decoding: dados, as: UTF8.self)))

        let json = try #require(try JSONSerialization.jsonObject(with: dados) as? [String: Any])
        let global = try #require(json["global"] as? [String: Any]), secoes = try #require(json["secoes"] as? [[String: Any]])
        func numero(_ valor: Any?) -> Double? { (valor as? NSNumber)?.doubleValue }
        func campo(_ objeto: [String: Any], _ chave: String, _ dentro: String) -> Double? { numero((objeto[chave] as? [String: Any])?[dentro]) }
        func lista(_ objeto: [String: Any], _ chave: String) -> [Double?] { ((objeto[chave] as? [Any]) ?? []).map(numero) }
        // os dois leitores podem diferir no último bit do double; o painel mostra 1 casa
        func igual(_ a: Double?, _ b: Double?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case let (x?, y?): return abs(x - y) <= 1e-9 * max(1, abs(y))
            default: return false
            }
        }
        func iguais(_ a: [Double?], _ b: [Double?]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { igual($0, $1) } }

        #expect(igual(d.lufsIntegrado, numero(global["lufs_integrado"])) && d.lufsIntegrado != nil)
        #expect(igual(d.truePeakDBTP, numero(global["true_peak_dbtp"])) && d.truePeakDBTP != nil)
        #expect(igual(d.plrDB, numero(global["plr_db"])) && d.plrDB != nil)
        #expect(igual(d.lraLU, numero(global["lra_lu"])) && d.lraLU != nil, "a música tem mais de 1 minuto")
        #expect(d.secoes.map(\.nome) == secoes.map { $0["nome"] as? String ?? "" })
        #expect(d.secoes.map(\.nome) == ["intro", "build_1", "drop_1", "break", "breque_1", "drop_2", "breque_2", "drop_3", "outro"])
        for (s, o) in zip(d.secoes, secoes) {
            #expect(igual(s.inicioS, numero(o["inicio_s"])) && igual(s.fimS, numero(o["fim_s"])) && s.compassos == o["compassos"] as? Int, "\(s.nome)")
            #expect(igual(s.lufsIntegrado, numero(o["lufs_integrado"])) && s.lufsIntegrado != nil, "\(s.nome)")
            #expect(igual(s.shortTermP50, campo(o, "lufs_short_term", "p50")) && s.shortTermP50 != nil, "\(s.nome)")
            #expect(igual(s.limiterReducaoP95Db, campo(o, "limiter_reducao_db", "p95")) && s.limiterReducaoP95Db != nil, "\(s.nome)")
            #expect(igual(s.graveParcelaDoPico, numero(o["grave_parcela_do_pico"])) && s.graveParcelaDoPico != nil, "\(s.nome)")
            #expect(igual(s.emendasQuedaDb, numero(o["emendas_queda_db_mediana"])), "\(s.nome)")
            #expect(igual(s.ataquesAtrasoP90Ms, campo(o, "voz_ataques_atraso_ms", "p90")), "\(s.nome)")
            #expect(igual(s.impactoLU, campo(o, "impacto", "delta_momentary_lu")) && igual(s.impactoGraveDB, campo(o, "impacto", "delta_grave_db"))
                    && igual(s.impactoFluxo, campo(o, "impacto", "delta_fluxo")), "\(s.nome)")
            #expect(iguais(s.smrPorCompasso, lista(o, "smr_presenca_db_por_compasso")) && s.smrPorCompasso.count == s.compassos, "\(s.nome)")
            #expect(iguais(s.choquePorCompasso, lista(o, "choque_por_compasso")), "\(s.nome)")
        }
        // o que o arquivo real tem de nulo: sem voz na intro e no outro (emendas, ataques e choque), impacto só nos drops
        #expect(d.secoes.filter { $0.impactoLU != nil }.map(\.nome) == ["drop_1", "drop_2", "drop_3"])
        #expect(d.secoes.filter { $0.emendasQuedaDb == nil && $0.ataquesAtrasoP90Ms == nil && $0.choquePorCompasso.isEmpty }.map(\.nome) == ["intro", "outro"])

        // os compassos sobre a forma de onda: um por compasso de cada seção, em sequência, de 0 a 168 s
        #expect(d.compassos.count == secoes.reduce(0) { $0 + ($1["compassos"] as? Int ?? 0) } && d.compassos.count == 84)
        #expect(igual(d.compassos.first?.inicioS, 0) && igual(d.compassos.last?.fimS, 168))
        #expect(zip(d.compassos, d.compassos.dropFirst()).allSatisfy { abs($1.inicioS - $0.fimS) < 1e-9 && $1.inicioS > $0.inicioS })
        for s in d.secoes {
            let daSecao = d.compassos.filter { $0.secao == s.nome }
            #expect(daSecao.map(\.indiceNaSecao) == Array(0..<s.compassos), "\(s.nome)")
            #expect(daSecao.allSatisfy { $0.inicioS >= s.inicioS - 1e-9 && $0.fimS <= s.fimS + 1e-9 }, "\(s.nome)")
            #expect(iguais(daSecao.map(\.smrDb), s.smrPorCompasso), "\(s.nome)")
            #expect(iguais(daSecao.map(\.choque), s.choquePorCompasso.isEmpty ? Array(repeating: nil, count: s.compassos) : s.choquePorCompasso), "\(s.nome)")
        }
    }
}
