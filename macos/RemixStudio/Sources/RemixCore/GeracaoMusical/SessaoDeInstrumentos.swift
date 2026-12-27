import Foundation

/// Os músicos de um job ou de um projeto aberto no editor: mede uma vez o ritmo da música original, compõe as partes do plano e guarda o som de
/// cada uma. É o único caminho do plano até o som, então o render, as prévias, o verificador, o set, a escuta e o MIDI tocam as mesmas notas.
public final class SessaoDeInstrumentos: @unchecked Sendable {
    /// O que a clave precisa: a voz e a bateria originais.
    private let voz: AudioNativo
    private let bateria: AudioNativo?
    private let analise: Analise
    private let detalhes: DetalhesDaAnalise?

    private let trava = NSLock()
    private var claves: ClavesDaMusica?
    private var sons: [ChaveDaParte: AudioNativo] = [:]
    private var ordem: [ChaveDaParte] = []
    /// Perto de 500 MB: umas 40 seções de 16 compassos.
    private static let maximoDeAmostras = 64_000_000

    /// O que muda o som de uma parte. O volume e a seção ficam de fora: dois drops iguais usam o mesmo áudio.
    private struct ChaveDaParte: Hashable {
        let parte: ParteGerada
        let bpm: Double

        init(_ parte: ParteGerada, bpm: Double) {
            var semLugar = parte
            semLugar.secao = 0
            semLugar.volume = 1
            self.parte = semLugar
            self.bpm = bpm
        }
    }

    public init(voz: AudioNativo, bateria: AudioNativo?, analise: Analise, detalhes: DetalhesDaAnalise?) {
        self.voz = voz
        self.bateria = bateria
        self.analise = analise
        self.detalhes = detalhes
    }

    public convenience init(stems: StemsDoRender, analise: Analise, detalhes: DetalhesDaAnalise?) {
        self.init(voz: stems.vocal, bateria: stems.bateria, analise: analise, detalhes: detalhes)
    }

    /// O ritmo da voz e da bateria originais, medido na primeira vez em que alguém precisa.
    public func clavesDaMusica() -> ClavesDaMusica {
        if let prontas = trava.withLock({ claves }) { return prontas }
        let novas = ClavesDaMusica.medir(voz: voz, bateria: bateria, analise: analise)
        return trava.withLock {
            claves = claves ?? novas
            return claves!
        }
    }

    public func preparo(_ plano: Plano) -> PreparoDaGeracao {
        PreparoDaGeracao(plano: plano, analise: analise, detalhes: detalhes, claves: clavesDaMusica())
    }

    /// As partes do plano, na ordem das seções; vazia sem medir nada quando ele não tem músicos.
    public func partes(_ plano: Plano) -> [ParteGerada] { plano.temInstrumentos ? preparo(plano).partes() : [] }

    /// Os stems com o som dos músicos do plano. Um plano sem músicos devolve os mesmos stems.
    public func aplicar(em stems: StemsDoRender, plano: Plano) async throws -> StemsDoRender {
        var saida = stems
        saida.partes = try await tocar(partes(plano), bpm: plano.bpm)
        return saida
    }

    /// O som de cada parte, tocando ao mesmo tempo as que ainda não estavam prontas.
    public func tocar(_ partes: [ParteGerada], bpm: Double) async throws -> [ParteDoRender] {
        let pedidas = partes.filter { !$0.notas.isEmpty }.map { ($0, ChaveDaParte($0, bpm: bpm)) }
        var prontas = trava.withLock { Dictionary(pedidas.compactMap { par in sons[par.1].map { (par.1, $0) } }) { a, _ in a } }
        let faltam = Array(Set(pedidas.map(\.1)).subtracting(prontas.keys))
        try await withThrowingTaskGroup(of: (ChaveDaParte, AudioNativo).self) { grupo in
            // uma por núcleo, menos um: a síntese é conta pura, e a tela continua respondendo
            var fila = faltam.makeIterator()
            func proxima() {
                guard let chave = fila.next() else { return }
                grupo.addTask { (chave, try await MotorNativo.tocar(chave.parte, bpm: bpm)) }
            }
            for _ in 0..<max(1, ProcessInfo.processInfo.activeProcessorCount - 1) { proxima() }
            while let (chave, audio) = try await grupo.next() {
                prontas[chave] = audio
                proxima()
            }
        }
        guardar(faltam.compactMap { chave in prontas[chave].map { (chave, $0) } })
        return pedidas.compactMap { parte, chave in
            prontas[chave].map { ParteDoRender(secao: parte.secao, tipo: parte.tipo, audio: $0, volume: parte.volume) }
        }
    }

    private func guardar(_ novos: [(ChaveDaParte, AudioNativo)]) {
        trava.withLock {
            for (chave, audio) in novos where sons[chave] == nil {
                sons[chave] = audio
                ordem.append(chave)
            }
            var total = sons.values.reduce(0) { $0 + $1.amostras }
            while total > Self.maximoDeAmostras, let velha = ordem.first {
                ordem.removeFirst()
                total -= sons.removeValue(forKey: velha)?.amostras ?? 0
            }
        }
    }
}
