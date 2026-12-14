import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 6.5 e Property 15 (loudness): ganho, troca de canais e silêncio.

private let taxa = 44100.0

private func audio(_ canais: [[Double]]) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais.count, amostras: canais[0].count, taxa: taxa) { canal, buffer in
        for i in buffer.indices { buffer[i] = Float(canais[canal][i]) }  // o motor guarda float32; o cálculo é em float64
    }
}

/// LUFS integrado pelo motor; nil quando o motor devolve null (-inf).
private func lufs(_ canais: [[Double]]) throws -> Double? {
    let a = try audio(canais)
    let r = try diagnosticar("lufs", entrada: a.handle)
    return r["lufs"] is NSNull ? nil : numero(r["lufs"])
}

@Suite("Loudness: propriedades (Property 15)")
struct LoudnessPropriedadesTests {
    private func sinal(frequencia: Double, nivelDb: Double, amostras: Int, fase: Double) -> [Double] {
        (0..<amostras).map { pow(10, nivelDb / 20) * sin(2 * .pi * frequencia * Double($0) / taxa + fase) }
    }

    @Test("propriedade: um ganho g soma 20·log10(g) ao LUFS (até 0,01 LU), e trocar os canais não muda nada")
    func ganhoETrocaDeCanais() async {
        await propertyCheck(count: 40, input: Gen.int(in: 100...8000), Gen.int(in: -10 ... -3), Gen.int(in: 20_000...66_150), Gen.int(in: 1...1000)) { hz, nivel, amostras, milGanho in
            // ganho em [0,01, 10] numa escala logarítmica; o sinal é forte o bastante (>= -10 dBFS) para ficar acima da porta de -70 LUFS mesmo com g = 0,01
            let g = pow(10, (Double(milGanho) / 1000) * 3 - 2)
            let esquerda = sinal(frequencia: Double(hz), nivelDb: Double(nivel), amostras: amostras, fase: 0.3)
            let direita = sinal(frequencia: Double(hz) * 1.5, nivelDb: Double(nivel) - 3, amostras: amostras, fase: 1.1)
            let medidoBase = try lufs([esquerda, direita])
            let medidoAmplificado = try lufs([esquerda.map { $0 * g }, direita.map { $0 * g }])
            let base = try #require(medidoBase)
            let amplificado = try #require(medidoAmplificado)
            #expect(abs((amplificado - base) - 20 * log10(g)) <= 0.01, "g = \(g): \(amplificado - base) contra \(20 * log10(g))")
            let medidoTrocado = try lufs([direita, esquerda])
            let trocado = try #require(medidoTrocado)
            #expect(abs(trocado - base) <= 1e-9, "trocar os canais mudou o resultado")
        }
    }

    @Test("silêncio de qualquer duração a partir de 0,4 s devolve nil")
    func silencio() async {
        await propertyCheck(count: 15, input: Gen.int(in: 17_640...100_000)) { amostras in
            let medido = try lufs([Array(repeating: 0, count: amostras)])
            #expect(medido == nil)
        }
    }
}
