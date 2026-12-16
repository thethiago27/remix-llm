import Foundation

// Os serviços auxiliares de um transporte, cada um no seu protocolo (segregação de interfaces): quem só envia turnos (os planejadores) não
// depende de testar chave, contar tokens ou apagar interações, e Ajustes depende só do que usa.

/// "Testar chave" em Ajustes: uma consulta barata que só passa com a chave válida.
public protocol VerificadorDeChave: Sendable {
    /// A rota consultada, para a mensagem da tela ("GET /v1beta/models").
    var rotaDoTesteDaChave: String { get }
    func testarChave(_ chave: String) async throws
}

/// A contagem de tokens de um texto no modelo, feita pela API.
public protocol ContadorDeTokens: Sendable {
    func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int
}

/// A exclusão de uma interação guardada no servidor (só com `store=true`).
public protocol ApagadorDeInteracoes: Sendable {
    func apagarInteracao(id: String, chave: String) async throws
}
