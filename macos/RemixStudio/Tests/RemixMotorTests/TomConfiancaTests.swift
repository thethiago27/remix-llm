import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.13 (Componente 12, Requisitos 36.3 e 49.3): com a F-TOM-CONFIANCA e a margem do tom dos detalhes abaixo de `L-TOM-MARGEM`, os graus
// do baixo, dos sintes e dos chops usam as classes presentes na voz e na harmonia: um grau fora delas vira o mesmo grau do candidato rival, a
// um semitom, quando ele está entre as presentes. O sintoma é o 2 da triagem (choque harmônico): "Guess" empata Dó maior e Dó menor (margem de
// 0,006), com Dó# e Si fortes na harmonia, e o plano pôs Dó menor. Buses `chops`, `sintes`, `baixo`, MIDI e master, com o mesmo contrato de
// MIDI da 36.11 (ABI 6). Que a flag sozinha não muda os outros buses é a Propriedade 28; aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-TOM-CONFIANCA"]

/// Os detalhes de "Guess" na linha de base: Dó maior 0,607 contra Dó menor 0,601, Dó, Dó# e Si fortes na harmonia, Sol, Sol# e Fá# na voz.
private func detalhesDeGuess(_ analise: Analise, margem: Double = 0.0058) throws -> DetalhesDaAnalise {
    var d = DetalhesDeTeste()
    d.margem = margem
    d.candidatos = [(0, "maior", 0.607), (0, "menor", 0.601), (9, "menor", 0.287)]
    d.fortesDaHarmonia = [0, 1, 11]
    d.fortesDaVoz = [7, 8, 6]
    return try d.detalhes(para: analise)
}

/// Uma análise de 4 compassos de 2 s em Dó maior e um plano com o tom dado: chops nos graus 1 a 8, uma melodia nos graus 1 a 7 e um 808 no
/// grau 7, sem seguir o original.
private func analiseEPlano(tom modo: Modo) throws -> (Analise, Plano) {
    let analise = try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": [0.0, 2.0, 4.0, 6.0, 8.0],
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 0.5]],
        "duracao": 8.0, "notas_baixo": [0, 0, 0, 0], "acordes": [[0, "maior"], [0, "maior"], [0, "maior"], [0, "maior"]],
    ])
    var secao = SecaoDoPlano(nome: "drop", compassos: 1)
    secao.fonte = "S1"
    secao.baixo.padrao = "x..............."
    secao.baixo.timbre = .b808
    secao.baixo.graus = [7]
    var chops = Chops(padrao: "x.x.x.x.x.x.x.x.")
    chops.graus = [1, 2, 3, 4, 5, 6, 7, 8]
    secao.chops = chops
    var melodia = Sinte(instrumento: .pluck)
    melodia.papel = .melodia
    melodia.padrao = "x.x.x.x.x.x.x..."
    melodia.graus = [1, 2, 3, 4, 5, 6, 7]
    secao.sintes = [melodia]
    var plano = Plano(bpm: 120, secoes: [secao])
    plano.tom = Tonalidade(tonica: 0, modo: modo)
    return (analise, plano)
}

private func midi(_ motor: MotorNativo, _ analise: Analise, _ plano: Plano, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tom-confianca-\(UUID().uuidString)/arranjo.mid")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await motor.exportarMIDI(analise: analise, plano: plano, destino: url, flags: flags, detalhes: detalhes)
    return try Data(contentsOf: url)
}

@Suite("F-TOM-CONFIANCA (tarefa 36.13)", .serialized)
struct TomConfiancaTests {
    @Test("a F-TOM-CONFIANCA está no catálogo do motor: sintoma 2, buses chops, sintes, baixo, MIDI e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-TOM-CONFIANCA" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-TOM-CONFIANCA", sintomas: [2], busesAlterados: ["chops", "sintes", "baixo", "midi", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("o tom empatado de Guess no MIDI: em Dó menor, o grau 7 (Si bemol, fora das classes presentes) vira o Si de Dó maior nos chops, na melodia e no baixo; em Dó maior, o grau 6 (Lá) vira Lá bemol; o resto fica")
    func tomEmpatadoNoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        for (modo, esperada) in [(Modo.menor, [0, 2, 3, 5, 7, 8, 11]), (.maior, [0, 2, 4, 5, 7, 8, 11])] {
            let (analise, plano) = try analiseEPlano(tom: modo)
            let detalhes = try detalhesDeGuess(analise)
            let sem = try await midi(motor, analise, plano)
            let com = try await midi(motor, analise, plano, flags: flag, detalhes: detalhes)
            let escala = modo == .maior ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
            #expect(notasDaFaixa(sem, "Vocal Chops").map(\.nota) == (escala + [12]).map { 60 + $0 }, "\(modo), sem a flag: chops")
            #expect(notasDaFaixa(com, "Vocal Chops").map(\.nota) == (esperada + [12]).map { 60 + $0 }, "\(modo), com a flag: chops")
            #expect(notasDaFaixa(sem, "Pluck").map(\.nota) == escala.map { 60 + $0 }, "\(modo), sem a flag: melodia")
            #expect(notasDaFaixa(com, "Pluck").map(\.nota) == esperada.map { 60 + $0 }, "\(modo), com a flag: melodia")
            // o 808 no grau 7: entre Mi1 e Ré#2
            let baixo = { (classe: Int) in 28 + ((classe - 4) % 12 + 12) % 12 }
            #expect(notasDaFaixa(sem, "Baixo").map(\.nota) == [baixo(escala[6])] && notasDaFaixa(com, "Baixo").map(\.nota) == [baixo(esperada[6])],
                    "\(modo): baixo \(notasDaFaixa(sem, "Baixo").map(\.nota)) e \(notasDaFaixa(com, "Baixo").map(\.nota))")
        }
    }

    @Test("com a margem do tom acima de L-TOM-MARGEM, ou sem os detalhes, a flag não muda o MIDI")
    func margemLargaNaoMuda() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano(tom: .menor)
        let base = try await midi(motor, analise, plano)
        #expect(try await midi(motor, analise, plano, flags: flag, detalhes: try detalhesDeGuess(analise, margem: 0.1)) == base, "margem 0,1")
        #expect(try await midi(motor, analise, plano, flags: flag) == base, "sem os detalhes")
    }
}

