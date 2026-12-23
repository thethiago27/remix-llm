import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes da flag `F-VOZ-ESTUDIO` (cadeia vocal de estúdio inspirada no `CAutoVox` do Logic Pro).

private func vozSintetica(freqHz: Double, amplitude: Float, duracaoS: Double = 0.8, taxa: Double = 44100.0) throws -> AudioNativo {
    let n = Int(duracaoS * taxa)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { _, buf in
        for i in 0..<n {
            buf[i] = amplitude * Float(sin(2.0 * Double.pi * freqHz * Double(i) / taxa))
        }
    }
}

@Suite("F-VOZ-ESTUDIO: cadeia vocal de estúdio (CAutoVox)", .serialized)
struct VozEstudioTests {
    @Test("a flag F-VOZ-ESTUDIO está no catálogo: sintoma [6], buses [vocal, master], fixa")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-VOZ-ESTUDIO" })
        #expect(flag == FlagDoMotor(id: "F-VOZ-ESTUDIO", sintomas: [6], busesAlterados: ["vocal", "master"], estado: .padraoDoV2))
    }

    @Test("de-esser split-band atua fortemente em sibilância de 7 kHz e quase nada em fundamental vocal limpa de 1 kHz")
    func deEsserSplitBand() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let sibilante = try vozSintetica(freqHz: 7000.0, amplitude: 0.25)
        let rSib = try await motor.diagnosticar("voz_estudio", entrada: sibilante)
        let jSib = try #require(try LeitorJSON.ler(rSib.json).objeto)
        let redSib = jSib["reducao_maxima_deesser_db"]?.comoNumero ?? 0

        let limpa = try vozSintetica(freqHz: 1000.0, amplitude: 0.25)
        let rLimpa = try await motor.diagnosticar("voz_estudio", entrada: limpa)
        let jLimpa = try #require(try LeitorJSON.ler(rLimpa.json).objeto)
        let redLimpa = jLimpa["reducao_maxima_deesser_db"]?.comoNumero ?? 0

        #expect(redSib > 3.0, "de-esser não atuou em sibilância 7 kHz: \(redSib) dB")
        #expect(redLimpa < 0.5, "de-esser atuou indevidamente em voz limpa 1 kHz: \(redLimpa) dB")
    }
}
