import CryptoKit
import Foundation
import PropertyBased
import Testing

// Property 12: PCG64. O gerador do motor repete o do NumPy 2.4.6 bit a bit: SeedSequence, PCG64 XSL-RR de 128 bits, random() e o zigurate
// de standard_normal. As fixtures da tarefa 2.6 trazem os primeiros 4.096 valores das sementes do código.

private struct Normais {
    let valores: [Double]
    var media: Double { valores.reduce(0, +) / Double(valores.count) }
    var desvio: Double {
        let m = media
        return (valores.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(valores.count)).squareRoot()
    }
    var fracaoAlemDeTresSigmas: Double { Double(valores.filter { abs($0) > 3 }.count) / Double(valores.count) }
}

private func valoresDoMotor(semente: Int, n: Int, metodo: String = "standard_normal") throws -> [Double] {
    valores(try diagnosticar("pcg64_valores", #"{"semente": \#(semente), "n": \#(n), "metodo": "\#(metodo)"}"#))
}

private func brutos(semente: Int, n: Int) throws -> Data {
    let r = try diagnosticar("pcg64_valores", #"{"semente": \#(semente), "n": \#(n), "formato": "bytes"}"#)
    return try #require(Data(base64Encoded: r["base64"] as! String))
}

@Suite("PCG64 do NumPy")
struct PCG64Tests {
    @Test("propriedade: para qualquer semente, 10⁵ normais têm média 0, desvio 1 e caudas de ruído branco, e a sequência se repete")
    func estatisticaDasNormais() async {
        await propertyCheck(count: 25, input: Gen.int(in: 0...(1 << 31))) { semente in
            let dados = try brutos(semente: semente, n: 100_000)
            let valores = dados.withUnsafeBytes { Array($0.bindMemory(to: Double.self)) }
            let normais = Normais(valores: valores)
            #expect(abs(normais.media) < 5 / 100_000.0.squareRoot(), "média \(normais.media), semente \(semente)")
            #expect(abs(normais.desvio - 1) < 0.02, "desvio \(normais.desvio), semente \(semente)")
            #expect(abs(normais.fracaoAlemDeTresSigmas - 0.0026998) < 0.0008, "cauda \(normais.fracaoAlemDeTresSigmas), semente \(semente)")
            let todosFinitos = valores.allSatisfy { $0.isFinite }
            #expect(todosFinitos)
            let repetido = try brutos(semente: semente, n: 1000)
            #expect(repetido == dados.prefix(8000), "determinismo, semente \(semente)")
        }
    }

    @Test("propriedade: sementes diferentes dão sequências diferentes e random() fica em [0, 1)")
    func sementesDiferentes() async {
        await propertyCheck(count: 50, input: Gen.int(in: 0...100_000)) { semente in
            let a = try valoresDoMotor(semente: semente, n: 64, metodo: "random")
            let b = try valoresDoMotor(semente: semente + 1, n: 64, metodo: "random")
            #expect(a != b)
            let dentroDeZeroAUm = a.allSatisfy { $0 >= 0 && $0 < 1 }
            #expect(dentroDeZeroAUm)
        }
    }
}
