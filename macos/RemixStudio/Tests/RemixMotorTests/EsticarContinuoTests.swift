import Foundation
import Testing
@testable import RemixCore

// Tarefa 36.1 (Componente 12, Requisitos 36.3 e 49.3): a F-ESTICAR-CONTINUO estica cada região de compassos consecutivos numa passada só do
// Rubber Band, no lugar do compasso a compasso, para não afundar o envelope nas emendas. Sintoma 4 (artefatos na voz): o render atual estica
// cada compasso sozinho e os emenda com rampas de 6 ms, e as bordas afundam o envelope (queda mediana medida de -8,3 dB nas emendas com voz,
// contra -2,1 dB esticando a seção inteira). Buses `vocal`, `bateria`, `harmonia`, `chops` e master; os chops e as regiões com corte seguem o
// compasso a compasso. O render estica duas vezes: a passada sem a flag dá os ganhos de `sintes`, `fx` e `baixo` (Propriedade 28), e a passada
// contínua vai à saída e ao master.

private let flag: Set<FlagDoMotor.ID> = ["F-ESTICAR-CONTINUO"]

/// Uma seção com a voz normal sobre uma fonte de 16 compassos (S2): um bloco de 8 compassos consecutivos, com 7 emendas internas que a flag
/// torna contínuas.
private func planoDaVoz(kit: Kit) -> Plano {
    var build = SecaoDoPlano(nome: "build", compassos: 8)
    build.fonte = "S2"
    build.vocal = .normal
    build.kick = "x...x...x...x..."
    build.baixo.padrao = "x...x...x...x..."
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    build.sintes = [saw]
    build.fx = [.sirene]
    var plano = Plano(bpm: 118, secoes: [build])
    plano.kit = kit
    return plano
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: flags))
}

@Suite("F-ESTICAR-CONTINUO (tarefa 36.1)", .serialized)
struct EsticarContinuoTests {
    @Test("a F-ESTICAR-CONTINUO está no catálogo do motor: sintoma 4, buses vocal, bateria, harmonia, chops e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-ESTICAR-CONTINUO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-ESTICAR-CONTINUO", sintomas: [4], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a queda do envelope nas emendas da voz: com a flag, a região contínua não afunda o envelope nas emendas internas, então a queda mediana sobe (fica menos negativa); o bus vocal e o master mudam, e os sintes, o fx e o baixo ficam iguais")
    func quedaNasEmendas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDaVoz(kit: .house)
        let semFlag = try await renderizar(musica, plano)
        let comFlag = try await renderizar(musica, plano, flags: flag)
        #expect(comFlag.flagsEfetivas == ["F-ESTICAR-CONTINUO"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
        #expect(a.audio["vocal"] != b.audio["vocal"], "a flag não mudou a voz")
        #expect(a.audio["master"] != b.audio["master"], "a flag não mudou o master")
        for bus in ["sintes", "fx", "baixo"] where a.audio[bus] != nil {
            #expect(a.audio[bus] == b.audio[bus], "a flag mudou o bus \(bus), que ela não declara")
        }
        let quedaSem = try #require(semFlag.metricasV2?.numero(secao: "build", "emendas_queda_db_mediana"), "sem a flag, sem a queda das emendas")
        let quedaCom = try #require(comFlag.metricasV2?.numero(secao: "build", "emendas_queda_db_mediana"), "com a flag, sem a queda das emendas")
        print("F-ESTICAR-CONTINUO: queda mediana nas emendas sem a flag \(quedaSem) dB, com a flag \(quedaCom) dB")
        // as emendas internas da região ficam contínuas, então o envelope afunda menos (a queda, negativa, sobe)
        #expect(quedaCom > quedaSem + 0.5, "a queda das emendas não melhorou: \(quedaSem) -> \(quedaCom)")
    }
}
