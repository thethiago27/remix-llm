import Foundation
import Testing
@testable import RemixCore

private func seno(freq: Double, segundos: Double = 4, amp: Float = 0.5) throws -> AudioNativo {
    let taxa = 44100.0
    let n = Int(segundos * taxa)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { _, buf in
        for i in 0..<n { buf[i] = amp * Float(sin(2.0 * .pi * freq * Double(i) / taxa)) }
    }
}

private func renderizar(_ tr: TempoRealNativo, segundos: Double) -> (l: [Float], r: [Float]) {
    let total = Int(segundos * 44100)
    var l = [Float](repeating: 0, count: total), r = [Float](repeating: 0, count: total)
    var feito = 0
    while feito < total {
        let n = min(512, total - feito)  // blocos pequenos, como a thread de áudio
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                tr.renderizar(esquerda: lp.baseAddress! + feito, direita: rp.baseAddress! + feito, quadros: n)
            }
        }
        feito += n
    }
    return (l, r)
}

private func rms(_ x: ArraySlice<Float>) -> Double {
    (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot()
}

@Suite("Console DJ em tempo real no motor (ABI 11)", .serialized)
struct TempoRealTests {
    @Test("o deck toca, a posição anda no ritmo do pitch e o crossfader isola o deck")
    func tocaEPosiciona() throws {
        let tr = try TempoRealNativo(taxa: 44100)
        try tr.carregar(try seno(freq: 1000), deck: 0)
        tr.definirMestre(crossfader: -1, volume: 1)
        tr.definir(.tocando, deck: 0, valor: 1)
        let (l, _) = renderizar(tr, segundos: 1)
        #expect(rms(l[4410...]) > 0.2)
        #expect(abs(tr.posicao(deck: 0) - 1.0) < 0.01)

        tr.definir(.pitchPercent, deck: 0, valor: 10)
        _ = renderizar(tr, segundos: 1)
        #expect(abs(tr.posicao(deck: 0) - 2.1) < 0.02)

        tr.definirMestre(crossfader: 1, volume: 1)  // tudo no deck B, que está vazio
        _ = renderizar(tr, segundos: 0.2)  // deixa o fader descer
        let (mudo, _) = renderizar(tr, segundos: 0.5)
        #expect(rms(mudo[0...]) < 1e-3)
    }

    @Test("o EQ de grave em -24 dB reduz o grave a menos de um quarto")
    func eqDeGrave() throws {
        let tr = try TempoRealNativo(taxa: 44100)
        try tr.carregar(try seno(freq: 80), deck: 0)
        tr.definirMestre(crossfader: -1, volume: 1)
        tr.definir(.tocando, deck: 0, valor: 1)
        let (cheio, _) = renderizar(tr, segundos: 1)
        tr.definir(.eqBaixoDB, deck: 0, valor: -24)
        _ = renderizar(tr, segundos: 0.5)
        let (cortado, _) = renderizar(tr, segundos: 1)
        #expect(rms(cortado[4410...]) < rms(cheio[4410...]) * 0.25)
    }

    @Test("a saída nunca passa de 1,0, mesmo com os dois decks no máximo")
    func limite() throws {
        let tr = try TempoRealNativo(taxa: 44100)
        try tr.carregar(try seno(freq: 200, amp: 0.95), deck: 0)
        try tr.carregar(try seno(freq: 200, amp: 0.95), deck: 1)
        tr.definirMestre(crossfader: 0, volume: 1.5)
        tr.definir(.ganho, deck: 0, valor: 1.5)
        tr.definir(.ganho, deck: 1, valor: 1.5)
        tr.definir(.tocando, deck: 0, valor: 1)
        tr.definir(.tocando, deck: 1, valor: 1)
        let (l, r) = renderizar(tr, segundos: 1)
        #expect((l + r).allSatisfy { $0.isFinite && abs($0) <= 1.0 })
    }
}
