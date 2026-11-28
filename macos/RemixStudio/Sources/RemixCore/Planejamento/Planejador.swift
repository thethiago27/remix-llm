import Foundation

/// Contrato comum dos planejadores de arranjo (regras, Gemini clássico e Gemini v2).
public protocol Planejador: Sendable {
    func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor
}

/// Planejador capaz de revisar um plano já renderizado a partir do relatório objetivo da crítica.
public protocol PlanejadorRevisor: Planejador {
    func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor
}

/// Lançado quando o LLM não produz um plano aprovado por `validarPlano` dentro do orçamento de tentativas.
public struct PlanoInvalido: Error, Sendable, Equatable, LocalizedError {
    public let erros: [String]

    public init(erros: [String]) {
        self.erros = erros
    }

    public var errorDescription: String? {
        "O LLM não conseguiu gerar um plano válido:\n- " + erros.joined(separator: "\n- ")
    }
}
