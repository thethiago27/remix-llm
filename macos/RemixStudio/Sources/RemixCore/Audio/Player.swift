import Accelerate
@preconcurrency import AVFoundation
import Foundation
import Observation

// Componente 7 (Player) e Requisito 30: o remix e o original em dois `AVAudioPlayer`, trocando na mesma posição.

/// A forma de onda desenhada pela tela: o pico absoluto de cada coluna (vDSP sobre o buffer do motor), o maior entre os canais.
public enum FormaDeOnda {
    public static func picos(_ audio: AudioNativo, colunas pedidas: Int) -> [Float] {
        let n = audio.amostras
        let colunas = min(pedidas, n)
        guard colunas > 0 else { return [] }
        var picos = [Float](repeating: 0, count: colunas)
        for canal in 0..<audio.canais {
            audio.comCanal(canal) { buffer in
                guard let base = buffer.baseAddress else { return }
                for c in 0..<colunas {
                    let inicio = c * n / colunas
                    let fim = (c + 1) * n / colunas
                    var pico: Float = 0
                    vDSP_maxmgv(base + inicio, 1, &pico, vDSP_Length(fim - inicio))
                    picos[c] = max(picos[c], pico)
                }
            }
        }
        return picos
    }
}

/// O player do estúdio. Cada faixa tem o seu `AVAudioPlayer`; trocar pausa a atual, leva a posição (limitada à duração da outra) e
/// continua tocando se tocava.
@MainActor @Observable
public final class PlayerDoEstudio {
    public enum Faixa: String, Sendable, CaseIterable { case remix, original }

    public private(set) var faixa: Faixa = .remix
    @ObservationIgnored private var players: [Faixa: AVAudioPlayer] = [:]

    public init() {}

    public func carregar(remix: URL?, original: URL?) throws {
        players.values.forEach { $0.stop() }
        players = [:]
        if let remix { players[.remix] = try AVAudioPlayer(contentsOf: remix) }
        if let original { players[.original] = try AVAudioPlayer(contentsOf: original) }
        players.values.forEach { $0.prepareToPlay() }
        if players[faixa] == nil, let outra = Faixa.allCases.first(where: { players[$0] != nil }) { faixa = outra }
    }

    public func tem(_ faixa: Faixa) -> Bool { players[faixa] != nil }

    private var atual: AVAudioPlayer? { players[faixa] }

    public var duracao: TimeInterval { atual?.duration ?? 0 }
    public var tocando: Bool { atual?.isPlaying ?? false }

    public var posicao: TimeInterval {
        get { atual?.currentTime ?? 0 }
        set { atual.map { $0.currentTime = min(max(0, newValue), $0.duration) } }
    }

    public func tocar() { atual?.play() }
    public func pausar() { atual?.pause() }

    public func alternar(para nova: Faixa) {
        guard nova != faixa, let destino = players[nova] else { return }
        let posicao = self.posicao
        let tocava = tocando
        atual?.pause()
        faixa = nova
        destino.currentTime = min(posicao, destino.duration)
        if tocava { destino.play() }
    }
}
