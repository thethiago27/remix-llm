import Foundation

// Componente 9 (D13): o protocolo `Separador`, os stems prontos (`PastaDeStems`) e a separação nativa pelo htdemucs do demucs.cpp.
// UVR/MDX-Net não migra: vocal mais limpo e instrumental entram como stems prontos (`vocals.wav` + `instrumental.wav`), e a harmonia
// sai do HPSS do instrumental, como `Stems.carregar_harmonia` (Pipeline.fonteDaHarmonia).

/// Uma pasta de stems: `<nome>.wav` para cada nome de `Stems.todos` que existir.
public struct Stems: Sendable, Equatable {
    public static let todos = ["vocals", "drums", "bass", "other", "instrumental", "harmonia"]
    /// Os 4 do htdemucs, na ordem do motor.
    public static let doDemucs = ["drums", "bass", "other", "vocals"]
    /// Os 4 sub-stems da bateria do DrumSep, na ordem fixa da ABI 7.
    public static let pecasDeBateria = ["kick", "snare", "toms", "cymbals"]
    /// Os nomes reportados em `StemsEncontrados.disponiveis` quando o DrumSep populou o cache.
    public static let subStemsDeBateriaDisponiveis: Set<String> = ["drums_kick", "drums_snare", "drums_toms", "drums_cymbals"]

    public let pasta: URL

    public init(pasta: URL) { self.pasta = pasta }

    public func caminho(_ nome: String) -> URL { pasta.appendingPathComponent("\(nome).wav") }
    public func tem(_ nome: String) -> Bool { FileManager.default.fileExists(atPath: caminho(nome).path) }
    public func disponiveis() -> Set<String> { Set(Self.todos.filter(tem)) }
}

public protocol Separador: Sendable {
    /// "htdemucs-cpp" ou "pasta".
    var identificador: String { get }
    func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void) async throws -> Stems
}

/// Stems já separados (por outra ferramenta, pela DAW ou num teste), como `PastaDeStems` do Python: exige `vocals.wav`.
public struct PastaDeStems: Separador {
    public let identificador = "pasta"
    public let pasta: URL

    public init(pasta: URL) { self.pasta = pasta }

    public func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> Stems {
        let stems = Stems(pasta: pasta)
        guard stems.tem("vocals") else { throw ErroDeStemsProntos(pasta: pasta) }
        return stems
    }
}

/// Os pesos ainda não estão verificados: a separação nativa só baixa depois de o usuário confirmar.
public struct PesosNaoVerificados: Error, Equatable, Sendable, LocalizedError {
    public init() {}
    public var errorDescription: String? { GerenciadorDePesos.perguntaDoDownload }
}

/// A separação nativa: decodifica a música, converte para 44.100 Hz estéreo (soxr, como `rm_audio_converter`), separa com o htdemucs
/// e grava os 4 stems em float32 em `stems/htdemucs-cpp/<chave>/`. Os stems só aparecem na pasta final depois dos quatro gravados
/// (pasta temporária renomeada no fim); qualquer falha ou cancelamento apaga a temporária.
public struct SeparadorNativo: Separador {
    public let identificador = "htdemucs-cpp"
    public let motor: MotorNativo
    public let caches: GerenciadorDeCaches
    public let pesos: GerenciadorDePesos
    public let opcoes: OpcoesDaSeparacao
    /// "Separar de novo": ignora os stems nativos já em cache e separa outra vez.
    public let separarDeNovo: Bool

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, pesos: GerenciadorDePesos, opcoes: OpcoesDaSeparacao = OpcoesDaSeparacao(),
                separarDeNovo: Bool = false) {
        self.motor = motor
        self.caches = caches
        self.pesos = pesos
        self.opcoes = opcoes
        self.separarDeNovo = separarDeNovo
    }

    public func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> Stems {
        let chave = try chaveDaMusica(musica)
        let destino = Stems(pasta: caches.pastaStemsNativos(chave: chave))
        if !separarDeNovo, Stems.doDemucs.allSatisfy(destino.tem) { return destino }
        guard await pesos.situacao() == .verificado else { throw PesosNaoVerificados() }
        let caminhoDosPesos = pesos.caminho

        let mix = try await motor.converter(try await motor.decodificar(musica), taxa: 44100, canais: 2)
        let separados = try await motor.separar(mix, pesos: caminhoDosPesos, opcoes: opcoes, progresso: progresso)
        let audios = [separados.drums, separados.bass, separados.other, separados.vocals]
        try await Stems.gravarDoDemucs(em: destino.pasta, chave: chave, motor: motor) { audios[$0] }
        return destino
    }
}

extension Stems {
    /// Grava os 4 stems do demucs (na ordem de `doDemucs`) em float32 (D17) numa pasta temporária ao lado de `pasta` e só no fim a põe no lugar
    /// dela; qualquer falha ou cancelamento apaga a temporária. `audio(i)` é chamado uma vez por stem, na hora de gravar (a separação em CoreML
    /// monta cada um só então, para não ter os quatro no motor ao mesmo tempo).
    static func gravarDoDemucs(em pasta: URL, chave: String, motor: MotorNativo, _ audio: (Int) throws -> AudioNativo) async throws {
        let fm = FileManager.default
        let pai = pasta.deletingLastPathComponent()
        let temporaria = pai.appendingPathComponent(".tmp_\(chave)_\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: temporaria) }
        do { try fm.createDirectory(at: temporaria, withIntermediateDirectories: true) }
        catch { throw ErroDePersistencia.gravacao(arquivo: temporaria.lastPathComponent, motivo: error.localizedDescription) }
        for (indice, nome) in doDemucs.enumerated() {
            try Task.checkCancellation()
            try await motor.gravarWAV(try audio(indice), em: temporaria.appendingPathComponent("\(nome).wav"), bits: 32)
        }
        try Task.checkCancellation()
        do {
            if fm.fileExists(atPath: pasta.path) { try fm.removeItem(at: pasta) }
            try fm.moveItem(at: temporaria, to: pasta)
        } catch {
            throw ErroDePersistencia.gravacao(arquivo: pasta.lastPathComponent, motivo: error.localizedDescription)
        }
    }
}
