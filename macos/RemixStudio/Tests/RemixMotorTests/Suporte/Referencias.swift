import Foundation
import Testing

/// Onde ficam as referências capturadas do Python (Fase 1). As versionadas moram em `Tests/Referencias/`; as de músicas reais, em
/// `.stems/referencias/<musica>/` (ignorado pelo git), ou onde `REMIX_REFERENCIAS_LOCAIS` apontar. Os dois caminhos saem do `#filePath`.
enum Referencias {
    /// `<repo>/macos/RemixStudio/Tests/RemixMotorTests/Suporte/Referencias.swift`
    private static let esteArquivo = URL(fileURLWithPath: #filePath)
    private static let pastaDeTestes = esteArquivo.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()  // .../Tests

    static let versionadas = pastaDeTestes.appendingPathComponent("Referencias", isDirectory: true)

    static let locais: URL = {
        if let ambiente = ProcessInfo.processInfo.environment["REMIX_REFERENCIAS_LOCAIS"], !ambiente.isEmpty {
            return URL(fileURLWithPath: ambiente, isDirectory: true)
        }
        let repositorio = pastaDeTestes.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return repositorio.appendingPathComponent(".stems/referencias", isDirectory: true)
    }()

    /// Para `.enabled(if:)` das suítes que dependem de músicas reais: a pasta existe e tem o manifesto local.
    static let locaisDisponiveis: Bool = FileManager.default.fileExists(atPath: locais.appendingPathComponent("manifesto-local.json").path)

    static func versionada(_ relativo: String) -> URL { versionadas.appendingPathComponent(relativo) }
    /// Os modelos sintéticos da F-SAT-NEURAL (tarefa 47.9): calor.mlmodelc, fita.mlmodelc e clube.mlmodelc, de
    /// tools/conversao-coreml/modelos_sinteticos.py, para os testes da flag e o todasJuntas() rodarem sem os modelos treinados.
    static let pesosDeSaturacaoSinteticos = versionadas.appendingPathComponent("saturacao-neural", isDirectory: true)
    static func local(_ relativo: String) -> URL { locais.appendingPathComponent(relativo) }

    static func manifesto(local ehLocal: Bool = false) throws -> [String: Any] {
        let url = ehLocal ? locais.appendingPathComponent("manifesto-local.json") : versionadas.appendingPathComponent("manifesto.json")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] ?? [:]
    }

    /// B1: para os testes que uma variável de ambiente pediu, faltar as referências locais reprova alto em vez de pular.
    static func exigirLocais() throws {
        try #require(locaisDisponiveis, "referências locais ausentes em \(locais.path) (sem manifesto-local.json): a variável pediu testes que precisam delas")
    }

    /// A tolerância definitiva de uma primitiva, fixada no manifesto pela tarefa de porta (critério 47.2).
    static func toleranciaDefinitiva(_ primitiva: String) throws -> Double {
        let manifesto = try manifesto()
        let todas = try #require((manifesto["tolerancias_definitivas"] as? [String: Any])?["primitivas"] as? [String: [String: Any]])
        return try #require(todas[primitiva]?["definitiva"] as? Double)
    }
}
