@preconcurrency import AVFoundation
import Foundation
import Observation
import Testing
@testable import RemixCore

/// Os dois players do transporte: o do set (`StudioAudioEngine`) e o do remix (`PlayerDoEstudio`). Os que tocam usam a saída de áudio no
/// volume zero e não rodam numa máquina sem saída.
@MainActor @Suite(.serialized)
struct PlayersDoTransporteTests {
    nonisolated static let temSaida: Bool = {
        let engine = AVAudioEngine()
        return withExtendedLifetime(engine) { engine.outputNode.outputFormat(forBus: 0).channelCount > 0 }
    }()

    private func wav(segundos: Double, taxa: Double = 44100, canais: AVAudioChannelCount = 2) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "player-\(UUID().uuidString).wav")
        let formato = try #require(AVAudioFormat(standardFormatWithSampleRate: taxa, channels: canais))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: AVAudioFrameCount(segundos * taxa)))
        buffer.frameLength = buffer.frameCapacity
        try AVAudioFile(forWriting: url, settings: formato.settings).write(from: buffer)
        return url
    }

    private func playerDoSet(_ url: URL) -> StudioAudioEngine {
        let player = StudioAudioEngine()
        player.volume = 0
        player.load(url: url)
        return player
    }

    private func esperar(_ segundos: Double) async throws { try await Task.sleep(for: .seconds(segundos)) }

    @Test(.enabled(if: temSaida)) func buscarTocandoContinuaTocando() async throws {
        let player = playerDoSet(try wav(segundos: 20))
        defer { player.stop() }
        player.play()
        try await esperar(0.3)
        player.seek(to: 10)
        try await esperar(0.5)
        #expect(player.isPlaying)
        #expect(player.playheadS > 10.1 && player.playheadS < 11.5)
    }

    @Test(.enabled(if: temSaida)) func buscarComRepetirNaoVoltaAoInicio() async throws {
        let player = playerDoSet(try wav(segundos: 20))
        defer { player.stop() }
        player.isLooping = true
        player.play()
        try await esperar(0.3)
        player.seek(to: 10)
        try await esperar(0.5)
        #expect(player.isPlaying)
        #expect(player.playheadS > 10)
    }

    @Test(.enabled(if: temSaida)) func pausarERetomarContinuaTocando() async throws {
        let player = playerDoSet(try wav(segundos: 20))
        defer { player.stop() }
        player.play()
        try await esperar(0.4)
        player.pause()
        let parada = player.playheadS
        player.play()
        try await esperar(0.4)
        #expect(player.isPlaying)
        #expect(player.playheadS > parada)
    }

    @Test(.enabled(if: temSaida)) func carregarOutraFaixaTocandoContinuaTocando() async throws {
        let player = playerDoSet(try wav(segundos: 20))
        defer { player.stop() }
        player.play()
        try await esperar(0.3)
        player.load(url: try wav(segundos: 20), autoPlay: true)
        try await esperar(0.4)
        #expect(player.isPlaying)
    }

    @Test(.enabled(if: temSaida)) func noFimParaETocarRecomeca() async throws {
        let player = playerDoSet(try wav(segundos: 1))
        defer { player.stop() }
        player.play()
        try await esperar(1.8)
        #expect(!player.isPlaying)
        player.play()
        try await esperar(0.4)
        #expect(player.isPlaying)
        #expect(player.playheadS < 0.9)
    }

    @Test(.enabled(if: temSaida), arguments: [22050.0, 48000, 96000]) func oCursorAndaNoTempoCertoEmQualquerTaxa(_ taxa: Double) async throws {
        let player = playerDoSet(try wav(segundos: 20, taxa: taxa, canais: 1))
        defer { player.stop() }
        player.play()
        try await esperar(0.3)
        let (cursor, relogio) = (player.playheadS, ContinuousClock.now)
        try await esperar(1.5)
        let passou = (ContinuousClock.now - relogio) / .seconds(1)
        #expect(abs((player.playheadS - cursor) - passou) < 0.15)
    }

    /// Diz se `mudanca` avisa quem leu `leitura` (é o que faz a tela redesenhar com o player parado).
    private func avisa(_ leitura: () -> Void, _ mudanca: () throws -> Void) rethrows -> Bool {
        final class Marca: @unchecked Sendable { var veio = false }
        let marca = Marca()
        withObservationTracking(leitura) { marca.veio = true }
        try mudanca()
        return marca.veio
    }

    @Test func oPlayerDoRemixParadoAvisaATela() throws {
        let player = PlayerDoEstudio()
        let musica = try wav(segundos: 20)
        let carregou = try avisa({ _ = player.duracao }) { try player.carregar(remix: nil, original: musica) }
        #expect(carregou)
        #expect(player.duracao > 19)
        // a segunda música entra na mesma faixa (Original): sem aviso, a tela ficava com a duração da anterior
        let outra = try wav(segundos: 30)
        #expect(try avisa({ _ = player.duracao }) { try player.carregar(remix: nil, original: outra) })
        #expect(avisa({ _ = player.posicao }) { player.posicao = 8 })
        #expect(avisa({ _ = player.posicao }) { player.avancar(5) })
        #expect(abs(player.posicao - 13) < 0.1)
    }
}
