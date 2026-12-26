import Foundation
import Testing
@testable import RemixCore

/// O tempo dos perfis harmônicos com os loops desta máquina. Só roda com `REMIX_MEDIR_SONS=<cópia do indice.sqlite>`; com
/// `REMIX_MEDIR_SONS_SAIDA=<arquivo.json>`, grava os perfis para comparar duas versões do cálculo.
@Suite("Medição da busca de sons", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMIX_MEDIR_SONS"] != nil))
struct MedicaoDaBuscaDeSonsTests {
    private static func ambiente(_ nome: String) -> String? { ProcessInfo.processInfo.environment[nome] }

    private func tonais() throws -> (indice: IndiceDoCatalogo, recursos: [RecursoDeSom]) {
        let indice = try IndiceDoCatalogo(url: URL(fileURLWithPath: try #require(Self.ambiente("REMIX_MEDIR_SONS"))))
        return (indice, try indice.todosRecursos().filter { $0.tipo == .loop && ($0.papelPadrao?.ehTonal ?? false) }.sorted { $0.id < $1.id })
    }

    @Test("o perfil de 60 loops espalhados pelo catálogo, um por vez")
    func umPorVez() throws {
        let (_, todos) = try tonais()
        let amostra = stride(from: 0, to: todos.count, by: max(1, todos.count / 60)).prefix(60).map { todos[$0] }
        var perfis: [String: [[Double]]] = [:]
        let inicio = ContinuousClock.now
        for r in amostra { perfis[r.id] = PerfilHarmonico.obterOuCalcular(recurso: r, indice: nil) }
        let tempo = inicio.duration(to: .now)
        print("MEDIDA um por vez: \(amostra.count) de \(todos.count) loops tonais em \(tempo), \(tempo / amostra.count) por loop, \(perfis.count) com perfil")
        #expect(!perfis.isEmpty)
        if let saida = Self.ambiente("REMIX_MEDIR_SONS_SAIDA") {
            try JSONEncoder().encode(perfis).write(to: URL(fileURLWithPath: saida))
        }
    }

    @Test("a busca harmônica no catálogo inteiro, a primeira vez e a segunda")
    func buscaInteira() throws {
        let (indice, _) = try tonais()
        let retrato = RetratoDoCatalogo(recursos: try indice.todosRecursos())
        let secoes = [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 8, energia: 0.5, vocal: 0.5)]
        let acordes = ["S1": (0..<8).map { Acorde(tonica: [9, 5, 0, 7][$0 / 2], qualidade: $0 < 2 ? .menor : .maior) }]
        let consulta = ConsultaDeSons(papel: .harmonico, secoes: secoes, bpmAlvo: 126, acordesPorSecao: acordes, limite: 0)
        for vez in ["primeira", "segunda"] {
            let inicio = ContinuousClock.now
            let achados = RanqueadorDeSons.buscar(consulta, no: retrato, indice: indice)
            print("MEDIDA \(vez) busca: \(achados.count) candidatos em \(inicio.duration(to: .now)), "
                + "\(achados.count { $0.compatibilidadeIndisponivel }) sem perfil")
            #expect(!achados.isEmpty)
        }
    }
}
