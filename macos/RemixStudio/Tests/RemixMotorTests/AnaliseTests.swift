import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 19.4 e 19.6, Property 19 (Análise): áudio silencioso ou com menos de 1 s dá o erro de análise, e o cache da análise.

private func audioSilencioso(_ segundos: Double, amplitude: Float = 0) throws -> AudioNativo {
    let n = Int(segundos * 22050)
    return try AudioNativo.construir(canais: 1, amostras: n, taxa: 22050) { _, buffer in
        for i in 0..<n { buffer[i] = amplitude * sin(Float(i) * 0.05) }
    }
}

@Suite("Análise nativa (Property 19)")
struct AnaliseTests {
    @Test("áudio silencioso ou com menos de 1 s dá o erro de análise")
    func erros() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        for audio in [try audioSilencioso(3), try audioSilencioso(0.5, amplitude: 0.5), try audioSilencioso(3, amplitude: 1e-7)] {
            do {
                _ = try await motor.analisar(EntradaDaAnalise(mix: audio))
                Issue.record("a análise deveria falhar")
            } catch let erro as ErroDoMotor {
                #expect(erro == .analise("Áudio silencioso ou curto demais para analisar."))
            }
        }
    }

    @Test("um áudio com NaN dá o erro de análise, com o nome dele, em vez de derrubar o app")
    func audioComNaN() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let baixo = stems.bass
        let ruim = try AudioNativo.construir(canais: baixo.canais, amostras: baixo.amostras, taxa: baixo.taxa) { canal, b in
            let x = baixo.copiarCanal(canal)
            for i in x.indices { b[i] = i >= x.count - 100_000 ? .nan : x[i] }
        }
        await #expect(throws: ErroDoMotor.analise("O áudio base tem valores inválidos (NaN ou infinito) e não pode ser analisado.")) {
            _ = try await motor.analisar(EntradaDaAnalise(mix: mix, base: ruim))
        }
    }

    @Test("analisarComCache analisa uma vez, guarda e depois lê do cache; base e harmonia no mesmo arquivo são decodificadas uma vez")
    func cacheDeAnalise() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let dir = FileManager.default.temporaryDirectory.appending(path: "remix-cache-analise-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urlMix = dir.appending(path: "musica_teste.wav"), urlVocal = dir.appending(path: "vocals.wav"), urlBase = dir.appending(path: "bass.wav")
        try await motor.gravarWAV(mix, em: urlMix, bits: 16)
        try await motor.gravarWAV(stems.vocals, em: urlVocal, bits: 16)
        try await motor.gravarWAV(stems.bass, em: urlBase, bits: 16)

        let cache = CacheDeAnalise(pasta: dir.appending(path: "analises", directoryHint: .isDirectory))
        let primeira = try await cache.analisarComCache(motor: motor, mix: urlMix, vocal: urlVocal, base: urlBase, harmonia: urlBase)
        #expect(primeira.doCache == false)
        let segunda = try await cache.analisarComCache(motor: motor, mix: urlMix, vocal: urlVocal, base: urlBase, harmonia: urlBase)
        #expect(segunda.doCache == true)
        #expect(segunda.analise == primeira.analise)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path).count == 1)
        // outro conjunto de arquivos tem outra assinatura: analisa de novo
        let semVocal = try await cache.analisarComCache(motor: motor, mix: urlMix)
        #expect(semVocal.doCache == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: cache.pasta.path).count == 2)
    }
}
