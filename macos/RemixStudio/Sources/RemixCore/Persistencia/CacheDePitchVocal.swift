import CryptoKit
import Foundation

/// Cache em disco do contorno F0 vocal neural (`F-CHOPS-PITCH-NEURAL`, Frente 2):
/// `<pasta dos detalhes>/<stem do vocal>_<assinatura>_pitch-vocal.json`, separado do cache dos detalhes.
/// A assinatura parte da assinatura do vocal e leva o identificador do modelo.
public struct CacheDePitchVocal: Sendable {
    public static let versao = "pitch-vocal-v1"

    public let pasta: URL

    public init(caches: GerenciadorDeCaches = GerenciadorDeCaches()) { pasta = caches.pastaDeDetalhes }
    public init(pasta: URL) { self.pasta = pasta }

    public static func assinatura(vocal: URL, modelo: String) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        hasher.update(data: Data(try CacheDeAnalise.assinaturaDaAnalise(mix: vocal).utf8))
        hasher.update(data: Data(modelo.utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public func arquivo(vocal: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(vocal.deletingPathExtension().lastPathComponent)_\(assinatura)_pitch-vocal.json")
    }

    /// O contorno guardado em cache, ou `nil` se ausente ou corrompido.
    public func ler(vocal: URL, modelo: String) throws -> PitchVocalNeural? {
        let destino = arquivo(vocal: vocal, assinatura: try Self.assinatura(vocal: vocal, modelo: modelo))
        guard let texto = try? String(contentsOf: destino, encoding: .utf8),
              let json = try? LeitorJSON.ler(texto)
        else { return nil }
        return PitchVocalNeural(json: json)
    }

    @discardableResult
    public func gravar(_ pitch: PitchVocalNeural, vocal: URL) throws -> URL {
        let destino = arquivo(vocal: vocal, assinatura: try Self.assinatura(vocal: vocal, modelo: pitch.modelo))
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let temporario = pasta.appending(path: ".\(destino.lastPathComponent).tmp")
        try Data(EscritorJSON.escrever(pitch.json, indentacao: nil).utf8).write(to: temporario)
        _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        return destino
    }

    /// Lê do cache ou roda o modelo neural no vocal e guarda. Propagates CancellationError.
    public func pitchComCache(motor: MotorNativo, vocal: URL, modelo: any ModeloDePitchVocal,
                              leitor: LeitorDeAudio? = nil) async throws -> (pitch: PitchVocalNeural?, doCache: Bool) {
        if let guardado = try ler(vocal: vocal, modelo: modelo.identificador) {
            return (guardado, true)
        }
        let pitch = try await AnalisadorDePitchVocal.pitch(vocal: vocal, motor: motor, modelo: modelo, leitor: leitor)
        try Task.checkCancellation()
        if let pitch {
            try gravar(pitch, vocal: vocal)
        }
        return (pitch, false)
    }
}

extension DetalhesDaAnalise {
    /// Os mesmos detalhes com o contorno `f0_vocal` neural preenchido (substituindo se já houver), para a flag `F-CHOPS-PITCH-NEURAL`.
    public func comPitchVocal(_ pitch: PitchVocalNeural) throws -> DetalhesDaAnalise {
        var o = objeto
        o["f0_vocal"] = pitch.json
        return try DetalhesDaAnalise(texto: EscritorJSON.escrever(.objeto(o), indentacao: nil))
    }

    /// O contorno `f0_vocal` neural destes detalhes, se houver.
    public var pitchVocal: PitchVocalNeural? { objeto["f0_vocal"].flatMap(PitchVocalNeural.init(json:)) }
}
