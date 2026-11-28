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
