import CryptoKit
import Foundation

/// Cache em disco dos detalhes da análise (tarefa 30.5): `~/Library/Caches/RemixStudio/detalhes/<stem do mix>_<assinatura>.json`.
///
/// A assinatura parte da assinatura da análise (`CacheDeAnalise.assinaturaDaAnalise`, mix, vocal, base e harmonia) e acrescenta a bateria, que só os
/// detalhes leem, com o prefixo de `versao`. O JSON e o cache da análise v1 não mudam. O arquivo é gravado num temporário e renomeado, então um
/// job cancelado deixa o cache como estava ou com a entrada completa.
public struct CacheDeDetalhes: Sendable {
    /// Muda quando o cálculo dos detalhes muda de um jeito que altera o resultado, e quando o JSON ganha campos: o v1 tinha entradas sem
    /// `smart_tempo` e `harmonia_viterbi`, que desligavam as flags deles. O `smart_tempo` saiu em 22/12/2026; entradas com ele continuam válidas.
    public static let versao = "detalhes-v2"

    public let pasta: URL

    public init(caches: GerenciadorDeCaches = GerenciadorDeCaches()) { pasta = caches.pastaDeDetalhes }
    public init(pasta: URL) { self.pasta = pasta }

    public static func assinatura(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, bateria: URL? = nil) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        hasher.update(data: Data(try CacheDeAnalise.assinaturaDaAnalise(mix: mix, vocal: vocal, base: base, harmonia: harmonia).utf8))
        hasher.update(data: Data((try bateria.map { try CacheDeAnalise.assinaturaDaAnalise(mix: $0) } ?? "<none>").utf8))
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// `<pasta>/<stem do mix>_<assinatura>.json`
    public func arquivo(mix: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(mix.deletingPathExtension().lastPathComponent)_\(assinatura).json")
    }

    /// Os detalhes guardados, ou `nil` se não existem ou se o arquivo está corrompido (então os detalhes se refazem).
    public func ler(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, bateria: URL? = nil) throws -> DetalhesDaAnalise? {
        let destino = arquivo(mix: mix, assinatura: try Self.assinatura(mix: mix, vocal: vocal, base: base, harmonia: harmonia, bateria: bateria))
        guard let texto = try? String(contentsOf: destino, encoding: .utf8) else { return nil }
        return try? DetalhesDaAnalise(texto: texto)
    }

    /// Grava no temporário `.<nome>.tmp` e renomeia; devolve o arquivo final.
    @discardableResult
    public func gravar(_ detalhes: DetalhesDaAnalise, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, bateria: URL? = nil) throws -> URL {
        let destino = arquivo(mix: mix, assinatura: try Self.assinatura(mix: mix, vocal: vocal, base: base, harmonia: harmonia, bateria: bateria))
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let temporario = pasta.appending(path: ".\(destino.lastPathComponent).tmp")
        try Data(detalhes.texto.utf8).write(to: temporario)
        _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        return destino
    }

    /// Lê do cache ou detalha e guarda. `doCache` diz de onde veio. Cancelado no meio, nada é gravado.
    public func detalharComCache(motor: MotorNativo, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil, bateria: URL? = nil,
                                 analise: Analise, leitor: LeitorDeAudio? = nil,
                                 progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> (detalhes: DetalhesDaAnalise, doCache: Bool) {
        if let guardados = try ler(mix: mix, vocal: vocal, base: base, harmonia: harmonia, bateria: bateria) { return (guardados, true) }
        // em paralelo, pelo leitor do job quando há um: a análise acabou de ler os mesmos arquivos (item 1.2 do mapeamento de 22/12)
        @Sendable func abrir(_ url: URL?) async throws -> AudioNativo? {
            guard let url else { return nil }
            return try await motor.decodificar(url, via: leitor)
        }
        async let m = motor.decodificar(mix, via: leitor)
        async let v = abrir(vocal)
        async let b = abrir(base)
        async let h = abrir(harmonia)
        async let d = abrir(bateria)
        let entrada = try await EntradaDaAnalise(mix: m, vocal: v, base: b, harmonia: h, bateria: d)
        let detalhes = try await motor.detalharAnalise(entrada, analise: analise, progresso: progresso)
        try Task.checkCancellation()
        try gravar(detalhes, mix: mix, vocal: vocal, base: base, harmonia: harmonia, bateria: bateria)
        return (detalhes, false)
    }
}
