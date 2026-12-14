import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefa 13.5 — Property 7: Padrões de 32 passos.
// Para todo padrão `p` de 32 passos e todo compasso `k`, `padraoDoCompasso(p, k)` é a primeira metade de `p`
// se `k` é par e a segunda se é ímpar. Para todo padrão de 16 passos ou vazio, o resultado é o próprio padrão.

private func padraoDoCompasso(_ padrao: String, compasso: Int) throws -> String {
    let r = try diagnosticar("padrao_do_compasso", #"{"padrao": "\#(padrao)", "compasso": \#(compasso)}"#)
    return try #require(r["padrao"] as? String)
}

private func padroesDoCompasso(_ padrao: String, compassos: [Int]) throws -> [String] {
    let lista = "[" + compassos.map(String.init).joined(separator: ",") + "]"
    let r = try diagnosticar("padrao_do_compasso", #"{"padrao": "\#(padrao)", "compassos": \#(lista)}"#)
    return try #require(r["padroes"] as? [Any]).compactMap { $0 as? String }
}

private func padraoAleatorio(semente: UInt64, comprimento: Int) -> String {
    let alfabeto = ["x", "o", "."]
    var estado = semente
    var saida = ""
    saida.reserveCapacity(comprimento)
    for _ in 0..<comprimento {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= (z >> 31)
        saida += alfabeto[Int(z % 3)]
    }
    return saida
}

@Suite("Padrões de 32 passos (Property 7)")
struct PadroesTests {
    @Test("propriedade: padrões de 32 passos alternam primeira metade em compasso par e segunda em ímpar")
    func propriedadePadrao32Passos() async throws {
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 0...160)) { semente, k in
            let padrao = padraoAleatorio(semente: semente, comprimento: 32)
            let primeira = String(padrao.prefix(16))
            let segunda = String(padrao.suffix(16))
            let resultados = try padroesDoCompasso(padrao, compassos: [k, k + 1, k + 2])
            #expect(resultados.count == 3)
            #expect(resultados[0].count == 16)
            #expect(resultados[0] == (k % 2 == 0 ? primeira : segunda))
            #expect(resultados[1] == (k % 2 == 0 ? segunda : primeira))
            #expect(resultados[2] == resultados[0], "periodicidade de 2 compassos")
            let par = k % 2 == 0 ? resultados[0] : resultados[1]
            let impar = k % 2 == 0 ? resultados[1] : resultados[0]
            #expect(par + impar == padrao)
        }
    }

    @Test("propriedade: padrões de 16 passos ou vazios retornam o próprio padrão em qualquer compasso")
    func propriedadePadrao16OuVazio() async throws {
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max), Gen.bool, Gen.int(in: 0...160)) { semente, vazio, k in
            let padrao = vazio ? "" : padraoAleatorio(semente: semente, comprimento: 16)
            let obtido = try padraoDoCompasso(padrao, compasso: k)
            #expect(obtido == padrao)
        }
    }
}
