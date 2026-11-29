import CryptoKit
import Foundation

/// Cache em disco da análise nativa (tarefa 19.8, Requisitos 32.3 e 34.6): `~/Library/Caches/RemixStudio/analises/<stem>_<assinatura>.json`.
///
/// A assinatura segue `_assinatura_analise` do Python, com o prefixo `"nativo-v1"` no lugar de `"v2"`: o mesmo nome, o mesmo tamanho e os
/// 64 KiB iniciais e finais de cada arquivo (mix, vocal, base e harmonia). O prefixo diferente garante que uma análise gravada pelo Python
/// nunca seja reaproveitada, e vice-versa. O arquivo é gravado num temporário e renomeado, então nunca existe um JSON pela metade.
public struct CacheDeAnalise: Sendable {
    /// Muda quando o algoritmo da análise nativa muda de um jeito que altera o resultado.
    public static let versao = "nativo-v1"
    private static let bloco = 65_536

    public let pasta: URL

    public init(caches: GerenciadorDeCaches = GerenciadorDeCaches()) {
        pasta = caches.pastaDeAnalises
    }

    public init(pasta: URL) { self.pasta = pasta }

    /// Os 12 primeiros dígitos do SHA-256 de `"nativo-v1"` e, para cada arquivo, `nome:tamanho:` mais os 64 KiB iniciais e (se o arquivo for maior
    /// que 64 KiB) os 64 KiB finais. Um arquivo ausente (ou `nil`) entra como `<none>`.
    public static func assinaturaDaAnalise(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil) throws -> String {
        var hasher = SHA256()
        hasher.update(data: Data(versao.utf8))
        for caminho in [mix, vocal, base, harmonia] {
            var ehArquivo: ObjCBool = false
            guard let caminho, FileManager.default.fileExists(atPath: caminho.path, isDirectory: &ehArquivo), !ehArquivo.boolValue else {
                hasher.update(data: Data("<none>".utf8))
                continue
            }
            let handle = try FileHandle(forReadingFrom: caminho)
            defer { try? handle.close() }
            let tamanho = try handle.seekToEnd()
            try handle.seek(toOffset: 0)
            hasher.update(data: Data("\(caminho.lastPathComponent):\(tamanho):".utf8))
            hasher.update(data: try handle.read(upToCount: bloco) ?? Data())
            if tamanho > UInt64(bloco) {
                try handle.seek(toOffset: tamanho - UInt64(bloco))
                hasher.update(data: try handle.read(upToCount: bloco) ?? Data())
            }
        }
        return hasher.finalize().prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    /// `<pasta>/<stem do mix>_<assinatura>.json`
    public func arquivo(mix: URL, assinatura: String) -> URL {
        pasta.appending(path: "\(stemEstiloPython(mix.lastPathComponent))_\(assinatura).json")
    }

    /// A análise guardada, ou `nil` se não existe ou se o arquivo está corrompido ou é de outra versão (então a análise se refaz).
    public func ler(mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil) throws -> Analise? {
        let arquivo = arquivo(mix: mix, assinatura: try Self.assinaturaDaAnalise(mix: mix, vocal: vocal, base: base, harmonia: harmonia))
        guard let texto = try? String(contentsOf: arquivo, encoding: .utf8) else { return nil }
        guard let json = try? LeitorJSON.ler(texto), let analise = try? Analise(json: json) else { return nil }
        return analise
    }

    /// Grava no temporário `.<nome>.tmp` e renomeia; devolve o arquivo final.
    @discardableResult
    public func gravar(_ analise: Analise, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil) throws -> URL {
        let destino = arquivo(mix: mix, assinatura: try Self.assinaturaDaAnalise(mix: mix, vocal: vocal, base: base, harmonia: harmonia))
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let temporario = pasta.appending(path: ".\(destino.lastPathComponent).tmp")
        try Data(EscritorJSON.escrever(analise.paraDict(), indentacao: nil).utf8).write(to: temporario)
        _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        return destino
    }

    /// Lê a análise do cache ou analisa e guarda. `doCache` diz de onde veio.
    public func analisarComCache(motor: MotorNativo, mix: URL, vocal: URL? = nil, base: URL? = nil, harmonia: URL? = nil,
                                 progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> (analise: Analise, doCache: Bool) {
        if let guardada = try ler(mix: mix, vocal: vocal, base: base, harmonia: harmonia) { return (guardada, true) }
        let mixAudio = try await motor.decodificar(mix)
        let vocalAudio = try await vocal.asyncMap { try await motor.decodificar($0) }
        let baseAudio = try await base.asyncMap { try await motor.decodificar($0) }
        // base e harmonia no mesmo arquivo (o caso do UVR): um único áudio, e o motor reaproveita o HPSS
        let harmoniaAudio: AudioNativo?
        if let harmonia, let base, harmonia.standardizedFileURL == base.standardizedFileURL { harmoniaAudio = baseAudio }
        else { harmoniaAudio = try await harmonia.asyncMap { try await motor.decodificar($0) } }
        let analise = try await motor.analisar(EntradaDaAnalise(mix: mixAudio, vocal: vocalAudio, base: baseAudio, harmonia: harmoniaAudio), progresso: progresso)
        try gravar(analise, mix: mix, vocal: vocal, base: base, harmonia: harmonia)
        return (analise, false)
    }
}

private extension Optional {
    func asyncMap<T>(_ transformar: (Wrapped) async throws -> T) async rethrows -> T? {
        switch self {
        case .some(let valor): try await transformar(valor)
        case .none: nil
        }
    }
}
