import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.5 (Componente 12, Requisitos 36.3 e 49.3): a F-CHOPS-LIMITE limita a transposição de cada chop a `L-CHOPS-LIMITE-SEMITONS` (em vez
// dos 12 semitons do pedalboard) e escolhe cada chop entre todas as sílabas da seção, a mais próxima do alvo, para afinar o mínimo. Os sintomas
// são o 4 e o 2 da triagem: chops afinados até ±12 semitons a partir de uma nota medida com erro soam artificiais. Buses `chops` e master. Que
// a flag sozinha não muda a bateria, o baixo, a harmonia, os sintes, a voz nem o fx é a Propriedade 28 (`IsolamentoDasFlagsTests`); aqui também
// se confere, porque é a prova de que a música dos ganhos do fx e da voz vem dos chops sem a flag.

private let flag: Set<FlagDoMotor.ID> = ["F-CHOPS-LIMITE"]

/// Uma seção com chops grau 14 (quase duas oitavas acima da nota base): o alvo fica longe das sílabas do banco, então a transposição bate no
/// teto e o limite da flag muda o chop.
private func planoDosChops(kit: Kit) -> Plano {
    var build = SecaoDoPlano(nome: "build", compassos: 4)
    build.fonte = "S4"
    build.vocal = .normal
    build.kick = "x...x...x...x..."
    build.baixo.padrao = "x...x...x...x..."
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    build.sintes = [saw]
    var chops = Chops(padrao: "x.x.x.x.x.x.x.x.")
    chops.graus = [14]
    build.chops = chops
    var plano = Plano(bpm: 120, secoes: [build])
    plano.kit = kit
    return plano
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: flags))
}

@Suite("F-CHOPS-LIMITE (tarefa 36.5)", .serialized)
struct ChopsLimiteTests {
    @Test("a F-CHOPS-LIMITE está no catálogo do motor: sintomas 4 e 2, buses chops e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-CHOPS-LIMITE" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-CHOPS-LIMITE", sintomas: [4, 2], busesAlterados: ["chops", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a transposição de cada chop: o teto limita o ajuste, e entre mais sílabas o chop escolhe a mais próxima e afina menos")
    func transposicaoDeCadaChop() throws {
        // uma sílaba só em 60; alvos a +12, -12 e +6 dela. Com o teto 12, o ajuste vai ao alvo; com 7, para no teto.
        let doze = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72, 48, 66], "limite": 12}"#)
        #expect(valores(doze, "ajustes") == [12, -12, 6], "\(valores(doze, "ajustes"))")
        let sete = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72, 48, 66], "limite": 7}"#)
        #expect(valores(sete, "ajustes") == [7, -7, 6], "\(valores(sete, "ajustes"))")
        // com uma sílaba só, o alvo 72 pede +12; com uma sílaba em 70 também disponível, o chop escolhe a mais próxima e afina só +2
        let uma = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72], "limite": 12}"#)
        #expect(valores(uma, "escolhidas") == [60] && valores(uma, "ajustes") == [12])
        let duas = try diagnosticar(#"chops_limite"#, #"{"silabas": [60, 70], "alvos": [72], "limite": 12}"#)
        #expect(valores(duas, "escolhidas") == [70] && valores(duas, "ajustes") == [2], "\(valores(duas, "escolhidas")) \(valores(duas, "ajustes"))")
    }

    @Test("no render: com a flag, o bus chops e o master mudam, e a bateria, o baixo, a harmonia, os sintes, a voz e o fx ficam iguais (a música dos ganhos deles vem dos chops sem a flag)")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDosChops(kit: .house)
        let semFlag = try await renderizar(musica, plano)
        let comFlag = try await renderizar(musica, plano, flags: flag)
        #expect(comFlag.flagsEfetivas == ["F-CHOPS-LIMITE"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
        #expect(a.audio["chops"] != nil && a.audio["chops"] != b.audio["chops"], "a flag não mudou os chops")
        #expect(a.audio["master"] != b.audio["master"], "a flag não mudou o master")
        for bus in ["bateria", "baixo", "harmonia", "sintes", "vocal", "fx"] where a.audio[bus] != nil {
            #expect(a.audio[bus] == b.audio[bus], "a flag mudou o bus \(bus), que ela não declara")
        }
    }
}
