import Foundation

/// A Cópia das Edições (R1-B1, R2-I4): o texto do plano com edições não salvas, guardado em `editor/rascunho.json` na pasta do projeto, para
/// sobreviver a um job, a "Usar esta", a "Importar", à troca de projeto e ao fim do app. O texto vai cru, mesmo com o JSON quebrado.
public struct RascunhoDoEditor: Codable, Sendable, Equatable {
    /// Relativo à pasta do projeto.
    public static let arquivo = "editor/rascunho.json"
    public let texto: String
    /// A versão sobre a qual as edições foram feitas.
    public let versaoAtual: Int?
    public let gravadoEm: Date

    enum CodingKeys: String, CodingKey {
        case texto
        case versaoAtual = "versao_atual"
        case gravadoEm = "gravado_em"
    }

    public init(texto: String, versaoAtual: Int?, gravadoEm: Date) {
        self.texto = texto
        self.versaoAtual = versaoAtual
        self.gravadoEm = gravadoEm
    }

    /// O rascunho do projeto; ausente ou ilegível dá `nil`.
    public static func ler(pastaDoProjeto: URL) -> RascunhoDoEditor? {
        guard let dados = try? Data(contentsOf: pastaDoProjeto.appendingPathComponent(arquivo)) else { return nil }
        let leitor = JSONDecoder()
        leitor.dateDecodingStrategy = .iso8601
        return try? leitor.decode(Self.self, from: dados)
    }

    /// Grava num temporário e troca pelo arquivo (`.atomic`), para nunca deixar um rascunho pela metade.
    public func gravar(pastaDoProjeto: URL) throws {
        let destino = pastaDoProjeto.appendingPathComponent(Self.arquivo)
        try FileManager.default.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
        let escritor = JSONEncoder()
        escritor.dateEncodingStrategy = .iso8601
        escritor.outputFormatting = [.prettyPrinted, .sortedKeys]
        try escritor.encode(self).write(to: destino, options: .atomic)
    }

    public static func apagar(pastaDoProjeto: URL) {
        try? FileManager.default.removeItem(at: pastaDoProjeto.appendingPathComponent(arquivo))
    }
}
