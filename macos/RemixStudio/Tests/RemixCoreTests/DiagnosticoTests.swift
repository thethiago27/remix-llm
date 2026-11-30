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

    @Test("as áreas de lint, verificador, skills e orçamento ficam vazias até a Q2 e a Q4")
    func areasPendentes() {
        #expect(DiagnosticoDoRender.areasPendentes.map(\.titulo) == ["Lint musical", "Verificador", "Skills", "Orçamento"])
        #expect(DiagnosticoDoRender.areasPendentes.map(\.fase) == ["Q2", "Q2", "Q4", "Q4"])
    }
}
