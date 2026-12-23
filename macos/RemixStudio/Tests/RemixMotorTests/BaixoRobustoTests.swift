import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.11 (Componente 12, Requisitos 36.3 e 49.3): a F-BAIXO-ROBUSTO tira a nota do baixo por compasso do segundo estimador dos detalhes da
// análise (o pYIN do stem de baixo) quando a confiança na nota da análise fica abaixo de `L-BAIXO-CONFIANCA-MIN`: se a nota da análise é um
// harmônico do segundo estimador, o baixo toca a fundamental; senão, recua para a tônica ou a quinta. O sintoma é o 2 da triagem (choque
// harmônico): em S7 de "Guess", a análise diz Sol onde o pYIN diz Dó. Buses `baixo`, MIDI e master. O contrato do MIDI é a decisão do condutor
// da R13: o `rm_exportar_midi` recebe as mesmas flags do render (ABI 6), e sem flags o MIDI sai igual. Que a flag sozinha não muda os outros
// buses é a Propriedade 28; aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-BAIXO-ROBUSTO"]

/// A nota MIDI do baixo para uma classe, como `resolverNotaBaixo`: entre Mi1 (28) e Ré#2, sem transposição.
private func notaDoBaixo(_ classe: Int) -> Int { 28 + ((classe - 4) % 12 + 12) % 12 }

/// Uma análise de 5 compassos de 2 s em Dó maior, com as notas do baixo dadas, e um plano de uma seção de 808 que segue o baixo original.
private func analiseEPlano(_ notas: [Int]) throws -> (Analise, Plano) {
    let n = notas.count
    let analise = try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(Double(n) * 2), "notas_baixo": .lista(notas.map { .inteiro(Int64($0)) }),
        "acordes": .lista(notas.map { _ in .lista([0, "maior"]) }),
    ])
    var drop = SecaoDoPlano(nome: "drop", compassos: n)
    drop.fonte = "S1"
    drop.baixo.padrao = "x..............."
    drop.baixo.timbre = .b808
    drop.baixo.seguirOriginal = true
    return (analise, Plano(bpm: 120, secoes: [drop]))
}

private func midi(_ motor: MotorNativo, _ analise: Analise, _ plano: Plano, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("baixo-robusto-\(UUID().uuidString)/arranjo.mid")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await motor.exportarMIDI(analise: analise, plano: plano, destino: url, flags: flags, detalhes: detalhes)
    return try Data(contentsOf: url)
}

/// `rm_exportar_midi` direto, com o opcoes_json cru: o status e a mensagem de erro.
private func exportarCru(_ analise: Analise, _ plano: Plano, opcoes: String?) -> (RMStatus, String) {
    let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("baixo-robusto-cru-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: pasta) }
    var erro: OpaquePointer?
    let status = rm_exportar_midi(EscritorJSON.escrever(analise.paraDict(), indentacao: nil), EscritorJSON.escrever(plano.paraDict(), indentacao: nil),
                                  opcoes, pasta.appendingPathComponent("arranjo.mid").path, &erro)
    return (status, consumir(erro) ?? "")
}

@Suite("F-BAIXO-ROBUSTO (tarefa 36.11)", .serialized)
struct BaixoRobustoTests {
    @Test("a F-BAIXO-ROBUSTO está no catálogo do motor: sintoma 2, buses baixo, MIDI e master, fixa e sem campo do plano; a ABI é a 6")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BAIXO-ROBUSTO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-BAIXO-ROBUSTO", sintomas: [2], busesAlterados: ["baixo", "midi", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
        #expect(rm_versao_abi() == 11)
    }

    @Test("notas do baixo no MIDI: com confiança baixa, a quinta e a terça acima do segundo estimador viram a fundamental dele, uma nota sem relação recua para a tônica, a quinta fica, e confiança alta não muda nada")
    func notasNoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano([7, 4, 9, 0, 7])
        var d = DetalhesDeTeste()
        let segundo: [(Int, Double?)] = [(0, 0.0), (0, 0.1), (10, 0.0), (5, 0.9), (2, 0.2)]
        d.baixo = { k, _ in segundo[k] }
        let detalhes = try d.detalhes(para: analise)
        let sem = notasDaFaixa(try await midi(motor, analise, plano), "Baixo").map(\.nota)
        let com = notasDaFaixa(try await midi(motor, analise, plano, flags: flag, detalhes: detalhes), "Baixo").map(\.nota)
        #expect(sem == [7, 4, 9, 0, 7].map(notaDoBaixo), "sem a flag: \(sem)")
        // Sol e Mi são o 3º e o 5º harmônicos de Dó; Lá contra Si bemol não tem relação e recua para a tônica; Sol é a quinta e fica
        #expect(com == [0, 0, 0, 0, 7].map(notaDoBaixo), "com a flag: \(com)")
    }

    @Test("o contrato do MIDI (ABI 6): sem flags, com detalhes ou sem eles, o MIDI é o mesmo byte a byte; a flag sem os detalhes fica de fora; flag desconhecida, \"perfil\" e detalhes que não são objeto são erro de entrada")
    func contratoDoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano([7, 4, 9, 0, 7])
        var d = DetalhesDeTeste()
        d.baixo = { _, _ in (0, 0.0) }
        let detalhes = try d.detalhes(para: analise)
        let base = try await midi(motor, analise, plano)
        #expect(try await midi(motor, analise, plano, detalhes: detalhes) == base, "os detalhes sem a flag mudaram o MIDI")
        #expect(try await midi(motor, analise, plano, flags: flag) == base, "a flag sem os detalhes mudou o MIDI")
        #expect(try await midi(motor, analise, plano, flags: ["F-SWING-VOCAL"], detalhes: detalhes) == base, "uma flag que não é do MIDI mudou o MIDI")
        #expect(try await midi(motor, analise, plano, flags: flag, detalhes: detalhes) != base, "a flag com os detalhes não mudou o MIDI")
        #expect(exportarCru(analise, plano, opcoes: nil).0 == RM_OK)
        #expect(exportarCru(analise, plano, opcoes: "").0 == RM_OK)
        let desconhecida = exportarCru(analise, plano, opcoes: #"{"flags": ["F-NAO-EXISTE"]}"#)
        #expect(desconhecida.0 == RM_ERRO_ENTRADA && desconhecida.1 == "Flag desconhecida: F-NAO-EXISTE.", "\(desconhecida)")
        #expect(exportarCru(analise, plano, opcoes: #"{"perfil": "v1"}"#).0 == RM_ERRO_ENTRADA)
        let detalhesRuins = exportarCru(analise, plano, opcoes: #"{"detalhes": 3}"#)
        #expect(detalhesRuins.0 == RM_ERRO_ENTRADA && detalhesRuins.1.hasPrefix("opcoes_midi.json: 'detalhes' precisa ser o objeto"), "\(detalhesRuins)")
        #expect(exportarCru(analise, plano, opcoes: "[]").1 == "opcoes_midi.json precisa ser um objeto.")
    }
}

