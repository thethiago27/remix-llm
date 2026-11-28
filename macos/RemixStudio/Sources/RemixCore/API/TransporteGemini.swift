import Foundation

// Tarefa 11.1 — Protocolo e tipos de transporte do cliente Gemini (Componente 5, D12, Reqs 24, 25.5, 53.1).

public struct DeclaracaoDeFerramenta: Sendable, Equatable {
    public var nome: String
    public var descricao: String
    /// JSON Schema dos parâmetros (omitido quando a ferramenta não recebe argumentos, como `obter_schema_plano`).
    public var parametros: JSONValor?

    public init(nome: String, descricao: String, parametros: JSONValor? = nil) {
        self.nome = nome
        self.descricao = descricao
        self.parametros = parametros
    }
}

public struct ChamadaDeFuncao: Sendable, Equatable {
    public var id: String
    public var nome: String
    public var argumentos: JSONValor

    public init(id: String, nome: String, argumentos: JSONValor) {
        self.id = id
        self.nome = nome
        self.argumentos = argumentos
    }
}

/// Uma requisição já sem detalhes de API: o transporte traduz para o corpo de cada endpoint.
public struct RequisicaoAoModelo: Sendable, Equatable {
    public var modelo: String
    public var instrucaoDeSistema: String
    /// Reenviadas em toda requisição (escopo por interação).
    public var ferramentas: [DeclaracaoDeFerramenta]
    public var nivel: NivelDeRaciocinio?
    /// Passos novos (com `store=true`) ou o histórico inteiro (com `store=false`).
    public var entradas: [JSONValor]
    /// `store`; padrão `false` (D12).
    public var guardarNoServidor: Bool
    /// `previous_interaction_id`, usado apenas quando `guardarNoServidor == true`.
    public var interacaoAnterior: String?

    public init(
        modelo: String,
        instrucaoDeSistema: String,
        ferramentas: [DeclaracaoDeFerramenta],
        nivel: NivelDeRaciocinio? = nil,
        entradas: [JSONValor],
        guardarNoServidor: Bool = false,
        interacaoAnterior: String? = nil
    ) {
        self.modelo = modelo
        self.instrucaoDeSistema = instrucaoDeSistema
        self.ferramentas = ferramentas
        self.nivel = nivel
        self.entradas = entradas
        self.guardarNoServidor = guardarNoServidor
        self.interacaoAnterior = interacaoAnterior
    }
}

/// O turno do modelo normalizado. `passosBrutos` volta sem alteração quando o histórico é mantido no cliente (`store=false`).
public struct TurnoDoModelo: Sendable, Equatable {
    public let idDaInteracao: String?
    /// Passos crus retornados pela API (`thought` com `signature`, `function_call`, `model_output`, etc.), sem modificação.
    public let passosBrutos: [JSONValor]
    public let chamadas: [ChamadaDeFuncao]
    public let texto: String
    public let motivoDeFim: String?
    public let motivoDeBloqueio: String?
    public let uso: JSONValor?
    public let chamadaMalformada: Bool

    public init(
        idDaInteracao: String? = nil,
        passosBrutos: [JSONValor] = [],
        chamadas: [ChamadaDeFuncao] = [],
        texto: String = "",
        motivoDeFim: String? = nil,
        motivoDeBloqueio: String? = nil,
        uso: JSONValor? = nil,
        chamadaMalformada: Bool? = nil
    ) {
        self.idDaInteracao = idDaInteracao
        self.passosBrutos = passosBrutos
        self.chamadas = chamadas
        self.texto = texto
        self.motivoDeFim = motivoDeFim
        self.motivoDeBloqueio = motivoDeBloqueio
        self.uso = uso
        self.chamadaMalformada = chamadaMalformada
            ?? (Self.ehMotivoMalformado(motivoDeFim) || Self.ehMotivoMalformado(motivoDeBloqueio))
    }

    public static func ehMotivoMalformado(_ motivo: String?) -> Bool {
        guard let motivo else { return false }
        let normalizado = motivo.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalizado == "malformed_function_call"
            || normalizado.contains("malformed_function_call")
            || normalizado.contains("malformed function call")
    }
}

public protocol TransporteGemini: Sendable {
    var tipo: TipoDeTransporte { get }
    func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo
}

public enum ErroGemini: Error, Sendable, Equatable, LocalizedError {
    case semChave
    /// Erro HTTP retornado pela API (mensagem já sanitizada, nunca contendo a chave).
    case http(status: Int, mensagem: String)
    /// Resposta sem candidato ou bloqueada (ex.: `blockReason` ou `finishReason`).
    case semCandidato(motivo: String?)
    case rede(String)

    public static let mensagemSemChave =
        "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)"

    public static let mensagemAutenticacaoInvalida =
        "Chave do Gemini inválida ou sem permissão."

    public var errorDescription: String? {
        switch self {
        case .semChave:
            return Self.mensagemSemChave
        case .http(let status, let mensagem):
            if status == 401 || status == 403 {
                return Self.mensagemAutenticacaoInvalida
            }
            if mensagem.isEmpty {
                return "Erro HTTP \(status) na API do Gemini."
            }
            return "Erro HTTP \(status) na API do Gemini: \(mensagem)"
        case .semCandidato(let motivo):
            if let motivo, !motivo.isEmpty {
                return "O Gemini não retornou conteúdo (\(motivo))."
            }
            return "O Gemini não retornou conteúdo."
        case .rede(let mensagem):
            return "Falha de rede ao falar com o Gemini: \(mensagem)"
        }
    }

    /// Devolve uma cópia garantindo que a chave de API não esteja presente na mensagem.
    public func sanitizado(chave: String) -> ErroGemini {
        switch self {
        case .semChave:
            return .semChave
        case .http(let status, let mensagem):
            return .http(status: status, mensagem: SanitizadorDeChave.sanitizar(mensagem, chave: chave))
        case .semCandidato(let motivo):
            return .semCandidato(motivo: motivo.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        case .rede(let mensagem):
            return .rede(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
        }
    }
}

/// Filtro de privacidade (Reqs 25.5 e 53.1) que remove qualquer ocorrência da chave de API de textos, logs e erros.
public enum SanitizadorDeChave {
    public static let mascara = "[CHAVE_OMITIDA]"

    public static func sanitizar(_ texto: String, chave: String) -> String {
        guard !texto.isEmpty else { return texto }
        var candidatos: [String] = []
        let bruta = chave
        let aparada = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        for item in [bruta, aparada] where !item.isEmpty {
            if !candidatos.contains(item) { candidatos.append(item) }
            if let urlCodificada = item.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               !urlCodificada.isEmpty, !candidatos.contains(urlCodificada) {
                candidatos.append(urlCodificada)
            }
            let jsonEscapada = item
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            if !jsonEscapada.isEmpty, !candidatos.contains(jsonEscapada) {
                candidatos.append(jsonEscapada)
            }
        }
        guard !candidatos.isEmpty else { return texto }
        var resultado = texto
        for segredo in candidatos.sorted(by: { $0.count > $1.count }) {
            resultado = resultado.replacingOccurrences(of: segredo, with: mascara)
        }
        return resultado
    }
}

/// Construtores dos blocos de entrada da Interactions API (`input`).
public extension JSONValor {
    /// Bloco `user_input` com conteúdo textual, conforme o Componente 5 de `design.md`.
    static func entradaDoUsuario(texto: String) -> JSONValor {
        .objeto(ObjetoJSON([
            ("type", .texto("user_input")),
            ("content", .lista([
                .objeto(ObjetoJSON([
                    ("type", .texto("text")),
                    ("text", .texto(texto)),
                ])),
            ])),
        ]))
    }

    /// Bloco `function_result` pareado pelo `call_id` da chamada correspondente.
    static func resultadoDeFuncao(id: String, nome: String, texto: String) -> JSONValor {
        .objeto(ObjetoJSON([
            ("type", .texto("function_result")),
            ("name", .texto(nome)),
            ("call_id", .texto(id)),
            ("result", .lista([
                .objeto(ObjetoJSON([
                    ("type", .texto("text")),
                    ("text", .texto(texto)),
                ])),
            ])),
        ]))
    }
}
