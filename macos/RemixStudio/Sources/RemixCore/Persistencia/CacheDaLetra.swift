import CryptoKit
import Foundation

// Feature da Letra (Componente 2, tarefa 3.1): cache em disco das Transcrições e das decisões de idioma automático, espelhando o `CacheDePitchVocal`.
// `<pasta dos detalhes>/<stem da voz>_<assinatura>_letra.json` e `..._letra-idioma.json`. A assinatura parte da assinatura da Voz Separada e leva o
// transcritor, a versão do formato e (na Transcrição) o idioma — assim trocar qualquer um troca o arquivo (Property 3).

public struct CacheDaLetra: Sendable {
    public static let versao = TranscricaoDaVoz.versaoDoFormato   // "letra-v1"

    public let pasta: URL

    public init(caches: GerenciadorDeCaches = GerenciadorDeCaches()) { pasta = caches.pastaDeDetalhes }
    public init(pasta: URL) { self.pasta = pasta }

    // MARK: Transcrição

    /// Chave da Transcrição: assinatura da Voz Separada + transcritor + versão do formato + idioma.
    public static func assinatura(voz: URL, transcritor: String, idioma: String) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        hasher.update(data: Data(try CacheDeAnalise.assinaturaDaAnalise(mix: voz).utf8))
        hasher.update(data: Data(transcritor.utf8))
        hasher.update(data: Data(idioma.utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public func arquivoDaTranscricao(voz: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(voz.deletingPathExtension().lastPathComponent)_\(assinatura)_letra.json")
    }

    /// A Transcrição guardada, ou `nil` se ausente ou ilegível.
    public func lerTranscricao(voz: URL, transcritor: String, idioma: String) throws -> TranscricaoDaVoz? {
        let destino = arquivoDaTranscricao(voz: voz, assinatura: try Self.assinatura(voz: voz, transcritor: transcritor, idioma: idioma))
        guard let texto = try? String(contentsOf: destino, encoding: .utf8),
              let json = try? LeitorJSON.ler(texto)
        else { return nil }
        return TranscricaoDaVoz(json: json)
    }

    @discardableResult
    public func gravarTranscricao(_ t: TranscricaoDaVoz, voz: URL, transcritor: String) throws -> URL {
        let destino = arquivoDaTranscricao(voz: voz, assinatura: try Self.assinatura(voz: voz, transcritor: transcritor, idioma: t.idioma))
        try gravarAtomico(t.json, em: destino)
        return destino
    }

    // MARK: Decisão de idioma

    /// Chave da decisão: assinatura da Voz Separada + transcritor + versão (sem idioma, que é o que ela decide).
    public static func assinaturaDaDecisao(voz: URL, transcritor: String) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        hasher.update(data: Data("decisao-2".utf8))   // 2: as decisões de antes da detecção do Whisper só podiam ser português ou inglês
        hasher.update(data: Data(try CacheDeAnalise.assinaturaDaAnalise(mix: voz).utf8))
        hasher.update(data: Data(transcritor.utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    public func arquivoDaDecisao(voz: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(voz.deletingPathExtension().lastPathComponent)_\(assinatura)_letra-idioma.json")
    }

    public func lerDecisaoDeIdioma(voz: URL, transcritor: String) throws -> DecisaoDeIdioma? {
        let destino = arquivoDaDecisao(voz: voz, assinatura: try Self.assinaturaDaDecisao(voz: voz, transcritor: transcritor))
        guard let texto = try? String(contentsOf: destino, encoding: .utf8),
              let json = try? LeitorJSON.ler(texto)
        else { return nil }
        return DecisaoDeIdioma(json: json)
    }

    @discardableResult
    public func gravarDecisaoDeIdioma(_ d: DecisaoDeIdioma, voz: URL, transcritor: String) throws -> URL {
        let destino = arquivoDaDecisao(voz: voz, assinatura: try Self.assinaturaDaDecisao(voz: voz, transcritor: transcritor))
        try gravarAtomico(d.json, em: destino)
        return destino
    }

    // MARK: Gravação atômica

    private func gravarAtomico(_ json: JSONValor, em destino: URL) throws {
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let temporario = pasta.appending(path: ".\(destino.lastPathComponent).tmp")
        try Data(EscritorJSON.escrever(json, indentacao: nil).utf8).write(to: temporario)
        _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
    }
}
