import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 6.4: reamostragem soxr HQ e conversão de canais: canais, tamanho de saída e erros.

@Suite("Conversão de taxa e canais")
struct ConversaoTests {
    @Test("estéreo: mono é duplicado e acima de 2 canais ficam os dois primeiros")
    func paraEstereo() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let mono = try AudioNativo.construir(canais: 1, amostras: 100, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(i) / 100 } }
        let estereo = try await motor.converter(mono, taxa: 44100, canais: 2)
        #expect(estereo.canais == 2)
        #expect(estereo.copiarCanal(0) == estereo.copiarCanal(1))
        #expect(estereo.copiarCanal(0) == mono.copiarCanal(0))
        let tres = try AudioNativo.construir(canais: 3, amostras: 50, taxa: 44100) { c, b in for i in b.indices { b[i] = Float(c * 100 + i) } }
        let dois = try await motor.converter(tres, taxa: 44100, canais: 2)
        #expect(dois.canais == 2)
        #expect(dois.copiarCanal(0) == tres.copiarCanal(0) && dois.copiarCanal(1) == tres.copiarCanal(1))
    }

    @Test("o tamanho de saída é ceil(N · razão) e a taxa do resultado é a pedida")
    func tamanhos() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for (n, taxaIn, taxaOut) in [(44100, 44100.0, 22050.0), (44101, 44100.0, 22050.0), (22050, 22050.0, 44100.0), (100_001, 48000.0, 44100.0), (3, 44100.0, 22050.0)] {
            let a = try AudioNativo.construir(canais: 1, amostras: n, taxa: taxaIn) { _, b in for i in b.indices { b[i] = sinf(Float(i) * 0.1) } }
            let r = try await motor.converter(a, taxa: taxaOut, canais: 1)
            #expect(r.amostras == Int((Double(n) * taxaOut / taxaIn).rounded(.up)), "N = \(n), \(taxaIn) -> \(taxaOut)")
            #expect(r.taxa == taxaOut)
        }
    }

    @Test("argumentos inválidos viram erro de entrada e job cancelado vira CancellationError")
    func errosECancelamento() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let a = try AudioNativo.construir(canais: 1, amostras: 1000, taxa: 44100) { _, _ in }
        await #expect(throws: ErroDoMotor.self) { _ = try await motor.converter(a, taxa: 22050, canais: 3) }
        await #expect(throws: ErroDoMotor.self) { _ = try await motor.converter(a, taxa: -1, canais: 1) }
        let tarefa = Task { await Task.yield(); return try await motor.converter(a, taxa: 22050, canais: 1) }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
    }
}
