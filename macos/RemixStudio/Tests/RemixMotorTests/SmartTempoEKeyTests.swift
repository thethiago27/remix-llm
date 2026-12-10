import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes do Smart Tempo (`F-SMART-TEMPO` / `smart_tempo_pos_processar`) e `KeyAccumulator` multi-janela (35 classes enarmônicas).

private let analiseSinteticaJSON: String = {
    (try? String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)) ?? "{}"
}()

@Suite("Smart Tempo (F-SMART-TEMPO) e KeyAccumulator (35 classes)", .serialized)
struct SmartTempoEKeyTests {
    @Test("a flag F-SMART-TEMPO está no catálogo com alteraAnalise = true e pré-requisito de detalhes.smart_tempo")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-SMART-TEMPO" })
        #expect(flag.sintomas == [1])
        #expect(flag.alteraAnalise)
        #expect(flag.busesAlterados.contains("master") && flag.busesAlterados.contains("vocal"))
    }

    @Test("pós-processamento Smart Tempo detecta tempo '1' deslocado, aplica dejitter/snap e honra hints interativos preservando nCompassos")
    func smartTempoPosProcessamentoEHints() throws {
        // Grave concentrado no tempo 2 (índice 2) e backbeat agudo nos tempos 1 e 3 -> downbeat real está em deslocamento = 2
        let params = """
        {"analise": \(analiseSinteticaJSON), "grave": [0.1, 0.1, 1.0, 0.1], "agudo": [0.2, 1.0, 0.2, 1.0], "harmonia": [0.1, 0.1, 1.0, 0.1]}
        """
        let r = try diagnosticar("smart_tempo_pos_processar", params)
        #expect((r["deslocamento_tempos"] as? Int) == 2)
        #expect(((r["confianca_downbeat"] as? Double) ?? 0) > 0.3)
        let inicios = (r["inicios_compasso_s"] as? [Any]) ?? []
        let analise = try Analise(json: try LeitorJSON.ler(analiseSinteticaJSON))
        #expect(inicios.count == analise.iniciosCompasso.count, "Smart Tempo deve preservar nCompassos() + 1")

        // Hint interativo: dobrar tempo e forçar deslocamento 1 sem refazer extração DSP (`analyzePostProcessOnly`)
        let paramsHint = """
        {"analise": \(analiseSinteticaJSON), "grave": [1.0, 0.2, 0.2, 0.2], "agudo": [0.2, 1.0, 0.2, 1.0],
         "hints": {"deslocamento": 1, "dobrar": true, "snap": true}}
        """
        let rHint = try diagnosticar("smart_tempo_pos_processar", paramsHint)
        #expect((rHint["deslocamento_tempos"] as? Int) == 1)
        let bpmOrig = (rHint["bpm_original"] as? NSNumber)?.doubleValue ?? 0
        let bpmAj = (rHint["bpm_ajustado"] as? NSNumber)?.doubleValue ?? 0
        #expect(abs(bpmAj - round(bpmOrig * 2.0)) < 1.0, "hint dobrar deveria aproximar 2x BPM: orig=\(bpmOrig) aj=\(bpmAj)")
    }

    @Test("KeyAccumulator multi-janela agrega janelas deslizantes, calcula estabilidade e devolve grafia enarmônica das 35 classes")
    func keyAccumulator35Classes() throws {
        // 1200 quadros em Mib maior (pitch classes: Eb=3, G=7, Bb=10, mais escala Eb maior: 3,5,7,8,10,0,2)
        var quadro = Array(repeating: 0.05, count: 12)
        for p in [3, 5, 7, 8, 10, 0, 2] { quadro[p] = 0.5 }
        quadro[3] = 1.0; quadro[7] = 0.9; quadro[10] = 0.9
        let croma = Array(repeating: quadro, count: 1200)
        let r = try diagnosticar("key_accumulator", #"{"croma": \#(croma), "janela": 400, "hop": 200}"#)
        #expect((r["janelas_acumuladas"] as? Int ?? 0) >= 4)
        #expect(((r["estabilidade"] as? NSNumber)?.doubleValue ?? 0) > 0.9)
        #expect((r["tom_enarmonico"] as? String) == "Eb", "esperado grafia enarmônica Eb, veio \(String(describing: r["tom_enarmonico"]))")
        #expect((r["indice_classe_35"] as? Int) == 6)
        let candidatos = (r["candidatos_ranqueados"] as? [[String: Any]]) ?? []
        #expect(candidatos.count == 5)

        // Silêncio -> classe 0 ("No Key")
        let silencio = Array(repeating: Array(repeating: 0.0, count: 12), count: 100)
        let rSil = try diagnosticar("key_accumulator", #"{"croma": \#(silencio)}"#)
        #expect((rSil["tom_enarmonico"] as? String) == "No Key" && (rSil["indice_classe_35"] as? Int) == 0)
    }

    @Test("rm_detalhar_analise popula smart_tempo e key_accumulator em DetalhesDaAnalise e F-SMART-TEMPO roda limpa no render")
    func detalhesERenderComSmartTempo() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let detalhes = try await musica.motor.detalharAnalise(
            EntradaDaAnalise(mix: musica.stems.vocal, vocal: musica.stems.vocal, bateria: musica.stems.bateria),
            analise: musica.analise
        )
        let st = try #require(detalhes.smartTempo, "detalhes.json sem smart_tempo")
        let ka = try #require(detalhes.keyAccumulator, "detalhes.json sem key_accumulator")
        #expect(st.iniciosCompasso.count == musica.analise.iniciosCompasso.count)
        #expect(ka.janelasAcumuladas >= 1 && !ka.candidatosRanqueados.isEmpty)

        // Sem detalhes, F-SMART-TEMPO deve ser ignorada com aviso sem quebrar
        var secao = SecaoDoPlano(nome: "st", compassos: 4)
        secao.fonte = "S2"
        secao.kick = "x...x...x...x..."
        let plano = Plano(bpm: 124, secoes: [secao])
        let semDetalhes = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                            opcoes: OpcoesDeRender(flags: ["F-SMART-TEMPO"]))
        #expect(semDetalhes.flagsEfetivas.isEmpty && semDetalhes.avisos.contains { $0.contains("F-SMART-TEMPO") })

        // Com detalhes, F-SMART-TEMPO entra efetiva e produz áudio finito
        let comDetalhes = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                            opcoes: OpcoesDeRender(flags: ["F-SMART-TEMPO"], detalhes: detalhes))
        #expect(comDetalhes.flagsEfetivas == ["F-SMART-TEMPO"])
        #expect(comDetalhes.master.amostras > 0)
    }
}
