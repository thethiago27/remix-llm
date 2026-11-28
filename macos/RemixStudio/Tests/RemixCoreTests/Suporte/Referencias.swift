import Foundation

/// Onde ficam as fixtures versionadas capturadas do Python (Fase 1): `Tests/Referencias/`, achado a partir do `#filePath`.
enum Referencias {
    /// `<repo>/macos/RemixStudio/Tests/RemixCoreTests/Suporte/Referencias.swift`
    private static let esteArquivo = URL(fileURLWithPath: #filePath)
    static let versionadas = esteArquivo.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Referencias", isDirectory: true)

    static func versionada(_ relativo: String) -> URL { versionadas.appendingPathComponent(relativo) }

    static func texto(_ relativo: String) throws -> String {
        String(decoding: try Data(contentsOf: versionada(relativo)), as: UTF8.self)
    }

    /// Linhas não vazias de um `.jsonl`.
    static func linhas(_ relativo: String) throws -> [String] {
        try texto(relativo).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
    }
}

extension Referencias {
    static func manifesto() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: versionada("manifesto.json"))) as? [String: Any] ?? [:]
    }
}

extension Referencias {
    /// A raiz do repositório: `Tests/Referencias` fica em `<repo>/macos/RemixStudio/Tests/Referencias`.
    static let repositorio = versionadas.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// As referências locais (músicas reais), ignoradas pelo git: `.stems/referencias/<musica>/`, ou onde `REMIX_REFERENCIAS_LOCAIS` apontar.
    static let locais: URL = {
        if let ambiente = ProcessInfo.processInfo.environment["REMIX_REFERENCIAS_LOCAIS"], !ambiente.isEmpty { return URL(fileURLWithPath: ambiente, isDirectory: true) }
        return repositorio.appendingPathComponent(".stems/referencias", isDirectory: true)
    }()

    static let locaisDisponiveis: Bool = FileManager.default.fileExists(atPath: locais.appendingPathComponent("manifesto-local.json").path)

    /// As músicas reais que têm análise: o nome da pasta e o caminho dela.
    static func musicasLocais() -> [String] {
        guard locaisDisponiveis else { return [] }
        let nomes = (try? FileManager.default.contentsOfDirectory(atPath: locais.path)) ?? []
        return nomes.sorted().filter { FileManager.default.fileExists(atPath: locais.appendingPathComponent("\($0)/analise/analise.json").path) }
    }
}
