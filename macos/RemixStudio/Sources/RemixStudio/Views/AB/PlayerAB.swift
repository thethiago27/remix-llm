@preconcurrency import AVFoundation
import Foundation
import Observation
import RemixCore

/// Toca os botões de um ensaio com `AVAudioPlayer`. Quando os trechos têm a mesma duração e o mesmo começo musical, trocar de botão continua da
/// mesma posição (troca sincronizada). Nos outros casos cada botão toca do começo, e "em sequência" toca um depois do outro.
@Observable
final class PlayerAB: NSObject, AVAudioPlayerDelegate {
    private var players: [String: AVAudioPlayer] = [:]
    private var fila: [String] = []
    private(set) var ativo: String?
    private(set) var sincronizada = false
    private(set) var erro: String?
    private var pausadoEm: Double = 0

    var rotulos: [String] { players.keys.sorted() }
    var duracao: Double { players.values.map(\.duration).max() ?? 0 }

    /// Posição de reprodução em segundos (do botão ativo, ou de onde ficou a pausa).
    var posicao: Double { ativo.flatMap { players[$0]?.currentTime } ?? pausadoEm }

    func carregar(_ ensaio: EnsaioParaOuvinte) {
        parar()
        players = [:]
        erro = nil
        sincronizada = ensaio.trocaSincronizada
        for botao in ensaio.botoes {
            do {
                let player = try AVAudioPlayer(contentsOf: botao.arquivo)
                player.delegate = self
                player.prepareToPlay()
                players[botao.rotulo] = player
            } catch {
                self.erro = "Não foi possível abrir o áudio do ensaio (\(error.localizedDescription))."
            }
        }
    }

    /// Toca o botão. Em modo sincronizado continua da posição em que o anterior estava; tocar o botão que já toca pausa.
    func tocar(_ rotulo: String) {
        guard let novo = players[rotulo] else { return }
        if ativo == rotulo, novo.isPlaying {
            pausadoEm = novo.currentTime
            novo.pause()
            ativo = nil
            return
        }
        fila = []
        let partida = sincronizada ? posicao : 0
        pausarTodos()
        novo.currentTime = min(partida, max(0, novo.duration - 0.01))
        novo.play()
        ativo = rotulo
    }

    /// Toca os botões, um depois do outro, do começo (para trechos que não permitem a troca sincronizada).
    func tocarEmSequencia(_ rotulos: [String]) {
        pausarTodos()
        pausadoEm = 0
        fila = Array(rotulos.dropFirst())
        guard let primeiro = rotulos.first, let player = players[primeiro] else { return }
        player.currentTime = 0
        player.play()
        ativo = primeiro
    }

    func parar() {
        fila = []
        pausarTodos()
        pausadoEm = 0
    }

    func posicionar(_ segundos: Double) {
        pausadoEm = segundos
        if let ativo, let player = players[ativo] { player.currentTime = min(segundos, player.duration) }
    }

    private func pausarTodos() {
        for player in players.values where player.isPlaying { player.pause() }
        ativo = nil
    }

    // MARK: AVAudioPlayerDelegate

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.terminou() }
    }

    private func terminou() {
        if let proximo = fila.first, let player = players[proximo] {
            fila.removeFirst()
            player.currentTime = 0
            player.play()
            ativo = proximo
        } else {
            ativo = nil
            pausadoEm = 0
        }
    }
}
