import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 9.2: o PCG64 do Swift (sorteio da sessão A/B) repete o do NumPy 2.4.6, como o do motor (Property 12). Fixtures da tarefa 2.6.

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

    @Test("propriedade: embaralhar é uma permutação, igual para a mesma semente, e inteiro(abaixoDe:) respeita o limite")
    func embaralhamento() async {
        await propertyCheck(count: 100, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 0...40)) { semente, n in
            var g1 = Pcg64(semente: semente), g2 = Pcg64(semente: semente)
            var a = Array(0..<n), b = Array(0..<n)
            g1.embaralhar(&a)
            g2.embaralhar(&b)
            #expect(a == b)
            #expect(a.sorted() == Array(0..<n))
            if n > 0 {
                let dentro = (0..<50).allSatisfy { _ in (0..<n).contains(g1.inteiro(abaixoDe: n)) }
                #expect(dentro)
            }
        }
    }

    @Test("inteiro(abaixoDe:) é uniforme: 6 faces, 60.000 sorteios, cada uma perto de 10.000")
    func uniformidade() {
        var g = Pcg64(semente: 2026)
        var contagem = [Int](repeating: 0, count: 6)
        for _ in 0..<60_000 { contagem[g.inteiro(abaixoDe: 6)] += 1 }
        for (face, n) in contagem.enumerated() { #expect(abs(n - 10_000) < 400, "face \(face): \(n)") }  // 4 desvios-padrão ≈ 365
    }
}
