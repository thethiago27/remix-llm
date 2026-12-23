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
/// continua tocando se tocava. `tocando` é observável (também quando a faixa chega ao fim sozinha), para a tela animar o cursor só enquanto
/// toca, sem relógio fixo (item 1.7 do mapeamento de 22/12). Carregar e buscar também avisam a tela, que com o player parado não tem
/// relógio nenhum.
@MainActor @Observable
public final class PlayerDoEstudio {
    public enum Faixa: String, Sendable, CaseIterable { case remix, original }

    public private(set) var faixa: Faixa = .remix
    public private(set) var tocando = false
    /// Muda a cada carga e a cada busca. `AVAudioPlayer` não é observável: quem lê a posição, a duração ou as faixas lê isto junto.
    private var revisao = 0
    @ObservationIgnored private var players: [Faixa: AVAudioPlayer] = [:]
    @ObservationIgnored private lazy var fimDaFaixa = FimDaFaixa { [weak self] in self?.tocando = self?.atual?.isPlaying ?? false }

    public init() {}

    public func carregar(remix: URL?, original: URL?) throws {
        defer { revisao += 1 }
        players.values.forEach { $0.stop() }
        players = [:]
        tocando = false
        if let remix { players[.remix] = try AVAudioPlayer(contentsOf: remix) }
        if let original { players[.original] = try AVAudioPlayer(contentsOf: original) }
        players.values.forEach {
            $0.delegate = fimDaFaixa
            $0.prepareToPlay()
        }
        if players[faixa] == nil, let outra = Faixa.allCases.first(where: { players[$0] != nil }) { faixa = outra }
    }

    public func tem(_ faixa: Faixa) -> Bool {
        _ = revisao
        return players[faixa] != nil
    }

    private var atual: AVAudioPlayer? { players[faixa] }

    public var duracao: TimeInterval {
        _ = revisao
        return atual?.duration ?? 0
    }

    public var posicao: TimeInterval {
        get {
            _ = revisao
            return atual?.currentTime ?? 0
        }
        set {
            guard let atual else { return }
            atual.currentTime = min(max(0, newValue), atual.duration)
            revisao += 1
        }
    }

    public func tocar() {
        atual?.play()
        tocando = atual?.isPlaying ?? false
    }

    public func pausar() {
        atual?.pause()
        tocando = false
    }

    /// Tocar ou pausar (a barra de espaço).
    public func alternarTocar() { tocando ? pausar() : tocar() }

    /// Anda `segundos` para a frente (ou para trás, se negativo), dentro da faixa.
    public func avancar(_ segundos: TimeInterval) { posicao += segundos }

    public func alternar(para nova: Faixa) {
        guard nova != faixa, let destino = players[nova] else { return }
        let posicao = self.posicao
        let tocava = tocando
        atual?.pause()
        faixa = nova
        destino.currentTime = min(posicao, destino.duration)
        if tocava { destino.play() }
        tocando = destino.isPlaying
    }

    /// A outra faixa (Remix ↔ Original), na mesma posição.
    public func alternarFaixa() { alternar(para: faixa == .remix ? .original : .remix) }
}

/// Avisa o player quando um `AVAudioPlayer` chega ao fim, para `tocando` voltar a falso sem a tela perguntar.
private final class FimDaFaixa: NSObject, AVAudioPlayerDelegate, @unchecked Sendable {
    private let aoTerminar: @MainActor () -> Void
    init(_ aoTerminar: @escaping @MainActor () -> Void) { self.aoTerminar = aoTerminar }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let aviso = aoTerminar
        Task { @MainActor in aviso() }
    }
}

/// A forma de onda de um render guardada ao lado do `remix.wav` (`picos.json`), para a tela não decodificar o WAV inteiro a cada abertura do
/// projeto só para tirar os picos (item 1.6 do mapeamento de 22/12). O tamanho do WAV confere que o cache é dele.
public struct PicosDoRender: Codable, Equatable, Sendable {
    public static let nomeDoArquivo = "picos.json"
    /// O dobro das colunas da tela larga, para o zoom de até 4× da forma de onda do remix continuar nítido.
    public static let colunas = 2400
    static let versaoAtual = 1

    public let versao: Int
    public let duracao: Double
    public let bytesDoWAV: Int
    public let picos: [Float]

    public init(picos: [Float], duracao: Double, bytesDoWAV: Int) {
        versao = Self.versaoAtual
        self.duracao = duracao
        self.bytesDoWAV = bytesDoWAV
        self.picos = picos
    }

    /// Os picos de um áudio, com a duração dele, para o `remix.wav` de `pasta`.
    public static func calcular(_ audio: AudioNativo, wav: URL) -> PicosDoRender {
        PicosDoRender(picos: FormaDeOnda.picos(audio, colunas: colunas), duracao: audio.duracao, bytesDoWAV: tamanho(de: wav))
    }

    /// Grava num temporário e renomeia. Um cache que não grava não é erro: a tela recalcula.
    public func gravar(em pasta: URL) {
        guard let dados = try? JSONEncoder().encode(self) else { return }
        try? dados.write(to: pasta.appendingPathComponent(Self.nomeDoArquivo), options: .atomic)
    }

    /// Os picos guardados do `remix.wav` de `pasta`, ou `nil` sem cache, com outra versão ou com um WAV de outro tamanho.
    public static func ler(pasta: URL) -> PicosDoRender? {
        guard let dados = try? Data(contentsOf: pasta.appendingPathComponent(nomeDoArquivo)),
              let lidos = try? JSONDecoder().decode(PicosDoRender.self, from: dados),
              lidos.versao == versaoAtual,
              lidos.bytesDoWAV == tamanho(de: pasta.appendingPathComponent("remix.wav")) else { return nil }
        return lidos
    }

    static func tamanho(de arquivo: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: arquivo.path))?[.size] as? NSNumber)?.intValue ?? -1
    }
}

// Funções puras da forma de onda e do transporte (itens 1.7 e 4.1 do mapeamento de 22/12), aqui para os testes do RemixCore.
extension PicosDoRender {
    /// Os picos reduzidos a `colunas` (o máximo de cada grupo), quando há mais picos que pixels; com menos, os mesmos picos.
    public static func agrupar(_ picos: [Float], em colunas: Int) -> [Float] {
        guard colunas > 0, picos.count > colunas else { return picos }
        return (0..<colunas).map { c in
            let inicio = c * picos.count / colunas
            let fim = max(inicio + 1, (c + 1) * picos.count / colunas)
            return picos[inicio..<fim].max() ?? 0
        }
    }

    /// Para onde ⇧← e ⇧→ levam: a próxima seção depois da posição, ou a anterior. Perto (1 s) do começo de uma seção, "anterior" volta
    /// mais uma, como o botão de voltar dos players. Sem seção para onde ir, `nil` na próxima e a primeira na anterior.
    public static func inicioDaSecao(proxima: Bool, posicao: Double, inicios: [Double]) -> Double? {
        let ordenados = inicios.sorted()
        if proxima { return ordenados.first { $0 > posicao + 0.05 } }
        return ordenados.last { $0 < posicao - 1.0 } ?? ordenados.first
    }
}
