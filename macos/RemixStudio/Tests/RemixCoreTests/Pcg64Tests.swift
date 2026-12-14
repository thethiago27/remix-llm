import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 9.2: o PCG64 do Swift, que gera os bytes reproduzíveis dos testes da chave de cache: mesma semente, mesma sequência.

@Suite("PCG64 em Swift")
struct Pcg64Tests {

    @Test("propriedade: mesma semente, mesma sequência; random() fica em [0, 1); sementes vizinhas divergem")
    func determinismo() async {
        await propertyCheck(count: 100, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var a = Pcg64(semente: semente), b = Pcg64(semente: semente), c = Pcg64(semente: semente &+ 1)
            let sequenciaA = (0..<32).map { _ in a.random() }
            let sequenciaB = (0..<32).map { _ in b.random() }
            let sequenciaC = (0..<32).map { _ in c.random() }
            #expect(sequenciaA == sequenciaB)
            #expect(sequenciaA != sequenciaC)
            let dentro = sequenciaA.allSatisfy { $0 >= 0 && $0 < 1 }
            #expect(dentro)
        }
    }
}
