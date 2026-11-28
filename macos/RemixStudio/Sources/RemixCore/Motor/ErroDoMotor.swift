import Foundation
internal import RemixMotor

/// Erro do motor nativo, com a mensagem que o motor devolveu (já em português, pronta para a interface).
public enum ErroDoMotor: Error, Sendable, Equatable {
    case entrada(String)
    case analise(String)
    case arquivo(String)
    case memoria(String)
    case interno(String)

    public var mensagem: String {
        switch self {
        case .entrada(let m), .analise(let m), .arquivo(let m), .memoria(let m), .interno(let m): m
        }
    }
}

extension ErroDoMotor: LocalizedError {
    public var errorDescription: String? { mensagem }
}

/// Lê e libera um `RMTexto` devolvido pelo motor.
func consumirTexto(_ texto: OpaquePointer?) -> String {
    guard let texto else { return "" }
    defer { rm_texto_destruir(texto) }
    return String(cString: rm_texto_utf8(texto))
}

/// Converte o `RMStatus` de uma chamada da ABI: `RM_OK` passa, `RM_CANCELADO` vira `CancellationError` e o resto vira `ErroDoMotor`
/// com a mensagem do motor. Sempre libera o texto de erro.
func verificar(_ status: RMStatus, erro: OpaquePointer?) throws {
    let mensagem = consumirTexto(erro)
    switch status {
    case RM_OK: return
    case RM_CANCELADO: throw CancellationError()
    case RM_ERRO_ENTRADA: throw ErroDoMotor.entrada(mensagem)
    case RM_ERRO_ANALISE: throw ErroDoMotor.analise(mensagem)
    case RM_ERRO_ARQUIVO: throw ErroDoMotor.arquivo(mensagem)
    case RM_ERRO_MEMORIA: throw ErroDoMotor.memoria(mensagem)
    default: throw ErroDoMotor.interno(mensagem.isEmpty ? "Erro interno do motor (status \(status.rawValue))." : mensagem)
    }
}
