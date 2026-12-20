import Foundation

public struct AutoMixLLMMessage: Sendable, Equatable {
    public enum Role: String, Sendable {
        case user
        case model
        case toolResult
    }
    public let role: Role
    public let text: String
    public let toolCallID: String?
    public let toolName: String?

    public init(role: Role, text: String, toolCallID: String? = nil, toolName: String? = nil) {
        self.role = role
        self.text = text
        self.toolCallID = toolCallID
        self.toolName = toolName
    }
}

/// Abstração unificada de cliente LLM para o Revisor e Compositor AutoMix (permite testes determinísticos com mock).
public protocol AutoMixLLMClient: Sendable {
    var providerName: String { get }
    func send(
        systemPrompt: String,
        messages: [AutoMixLLMMessage],
        tools: [DeclaracaoDeFerramenta]
    ) async throws -> TurnoDoModelo
}

/// Adaptador que reutiliza `TransporteInteractions` (Gemini v2) e Keychain do `RemixCore`.
public struct GeminiAutoMixLLMClient: AutoMixLLMClient {
    public let providerName: String
    public let model: String
    private let transporte: TransporteInteractions
    private let apiKeyProvider: @Sendable () -> String?

    public init(
        model: String = "gemini-2.5-flash",
        transporte: TransporteInteractions = TransporteInteractions(),
        apiKeyProvider: @escaping @Sendable () -> String? = {
            ProcessInfo.processInfo.environment["GEMINI_API_KEY"]
                ?? ProcessInfo.processInfo.environment["GOOGLE_API_KEY"]
        }
    ) {
        self.providerName = "gemini"
        self.model = model
        self.transporte = transporte
        self.apiKeyProvider = apiKeyProvider
    }

    public func send(
        systemPrompt: String,
        messages: [AutoMixLLMMessage],
        tools: [DeclaracaoDeFerramenta]
    ) async throws -> TurnoDoModelo {
        guard let key = apiKeyProvider(), !key.isEmpty else {
            throw ErroDoProvedor<ProvedorGemini>.semChave
        }
        let entradas: [JSONValor] = messages.map { msg in
            switch msg.role {
            case .user:
                return ["role": "user", "content": .texto(msg.text)]
            case .model:
                return ["role": "model", "content": .texto(msg.text)]
            case .toolResult:
                return [
                    "type": "function_result",
                    "name": .texto(msg.toolName ?? "tool"),
                    "call_id": .texto(msg.toolCallID ?? ""),
                    "result": .texto(msg.text),
                ]
            }
        }
        let req = RequisicaoAoModelo(
            modelo: model,
            instrucaoDeSistema: systemPrompt,
            ferramentas: tools,
            entradas: entradas,
            guardarNoServidor: false
        )
        return try await transporte.enviar(req, chave: key)
    }
}

/// Adaptador que reutiliza `TransporteMetaResponses` (Meta Model API) e Keychain do `RemixCore`.
public struct MetaAutoMixLLMClient: AutoMixLLMClient {
    public let providerName: String
    public let model: String
    private let transporte: TransporteMetaResponses
    private let apiKeyProvider: @Sendable () -> String?

    public init(
        model: String = "Llama-4-Maverick-17B-128E-Instruct-FP8",
        transporte: TransporteMetaResponses = TransporteMetaResponses(),
        apiKeyProvider: @escaping @Sendable () -> String? = {
            ProcessInfo.processInfo.environment["MODEL_API_KEY"]
                ?? ProcessInfo.processInfo.environment["META_API_KEY"]
        }
    ) {
        self.providerName = "meta"
        self.model = model
        self.transporte = transporte
        self.apiKeyProvider = apiKeyProvider
    }

    public func send(
        systemPrompt: String,
        messages: [AutoMixLLMMessage],
        tools: [DeclaracaoDeFerramenta]
    ) async throws -> TurnoDoModelo {
        guard let key = apiKeyProvider(), !key.isEmpty else {
            throw ErroDoProvedor<ProvedorMeta>.semChave
        }
        let entradas: [JSONValor] = messages.map { msg in
            switch msg.role {
            case .user:
                return ["role": "user", "content": .texto(msg.text)]
            case .model:
                return ["role": "assistant", "content": .texto(msg.text)]
            case .toolResult:
                return [
                    "type": "function_call_output",
                    "call_id": .texto(msg.toolCallID ?? ""),
                    "output": .texto(msg.text),
                ]
            }
        }
        let req = RequisicaoMeta(
            modelo: model,
            instrucaoDeSistema: systemPrompt,
            ferramentas: tools,
            entradas: entradas
        )
        return try await transporte.enviar(req, chave: key)
    }
}
