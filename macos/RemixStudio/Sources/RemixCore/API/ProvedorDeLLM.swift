import Foundation

// Os provedores de LLM que o app chama direto pela rede (Gemini e Meta). O que era copiado de um para o outro (o erro, o cofre da chave,
// o cliente HTTP e o laço do planejador v2) é genérico sobre o provedor: cada provedor só declara o que é dele (nome, Keychain e dialeto
// HTTP), e um provedor novo adota estes protocolos em vez de copiar um dos existentes.

/// Onde a chave de um provedor fica guardada e de onde mais ela pode vir.
public struct DescritorDaChave: Sendable, Equatable {
    /// `kSecAttrService` do item no Keychain de login.
    public let servico: String
    /// `kSecAttrAccount` do item.
    public let conta: String
    /// As variáveis aceitas no ambiente e no `.env`, em ordem de precedência.
    public let variaveis: [String]

    public init(servico: String, conta: String, variaveis: [String]) {
        self.servico = servico
        self.conta = conta
        self.variaveis = variaveis
    }
}

/// A preposição que contrai com o artigo do nome do provedor nas mensagens ("do Gemini", "na Meta").
public enum Preposicao: Sendable {
    case de, em, por, com
}

/// A identidade de um provedor: o nome nas mensagens, as mensagens fixas da tela e o lugar da chave.
public protocol ProvedorDeLLM: Sendable {
    /// "Gemini", "Meta".
    static var nome: String { get }
    /// O artigo do nome ("o" Gemini, "a" Meta).
    static var artigo: String { get }
    /// Como as mensagens de erro chamam a API ("API do Gemini", "Meta Model API").
    static var nomeDaAPI: String { get }
    static var mensagemSemChave: String { get }
    static var mensagemAutenticacaoInvalida: String { get }
    static var chave: DescritorDaChave { get }
}

public extension ProvedorDeLLM {
    /// "O Gemini", "A Meta": o provedor como sujeito no começo da frase.
    static var sujeito: String { artigo.uppercased() + " " + nome }

    /// O nome com a preposição contraída no artigo: "do Gemini", "no Gemini", "pelo Gemini", "com o Gemini" (e "da Meta", "na Meta"...).
    static func nome(_ preposicao: Preposicao) -> String {
        switch preposicao {
        case .de: "d\(artigo) \(nome)"
        case .em: "n\(artigo) \(nome)"
        case .por: "pel\(artigo) \(nome)"
        case .com: "com \(artigo) \(nome)"
        }
    }
}

/// O Gemini pela Interactions API (`generativelanguage.googleapis.com`).
public enum ProvedorGemini: ProvedorDeLLM {
    public static let nome = "Gemini"
    public static let artigo = "o"
    public static let nomeDaAPI = "API do Gemini"
    public static let mensagemSemChave = "Configure a chave do Gemini em Ajustes ▸ Gemini (crie em https://aistudio.google.com/app/api-keys)"
    public static let mensagemAutenticacaoInvalida = "Chave do Gemini inválida ou sem permissão."
    /// Requisito 33.1: serviço `RemixStudio.Gemini` e conta `GEMINI_API_KEY`; no ambiente, `GEMINI_API_KEY` antes de `GOOGLE_API_KEY`.
    public static let chave = DescritorDaChave(servico: "RemixStudio.Gemini", conta: "GEMINI_API_KEY", variaveis: ["GEMINI_API_KEY", "GOOGLE_API_KEY"])
}

/// A Meta Model API pela Responses API (`api.meta.ai`).
public enum ProvedorMeta: ProvedorDeLLM {
    public static let nome = "Meta"
    public static let artigo = "a"
    public static let nomeDaAPI = "Meta Model API"
    public static let mensagemSemChave = "Configure a chave da Meta em Ajustes ▸ Meta (crie em https://dev.meta.ai)"
    public static let mensagemAutenticacaoInvalida = "Chave da Meta inválida ou sem permissão."
    /// Serviço `RemixStudio.Meta` e conta `MODEL_API_KEY`; no ambiente, `MODEL_API_KEY` antes de `META_API_KEY` (achado 16 da revisão).
    public static let chave = DescritorDaChave(servico: "RemixStudio.Meta", conta: "MODEL_API_KEY", variaveis: ["MODEL_API_KEY", "META_API_KEY"])
}

/// O erro de um provedor. `ErroGemini` e `ErroMeta` são este erro com o provedor de cada um: mesmos casos, mensagens com o nome certo.
public enum ErroDoProvedor<Provedor: ProvedorDeLLM>: Error, Sendable, Equatable, LocalizedError {
    case semChave
    /// Erro HTTP retornado pela API (mensagem já sanitizada, nunca contendo a chave).
    case http(status: Int, mensagem: String)
    /// Resposta sem conteúdo útil ou bloqueada (ex.: `block_reason` ou `finish_reason`).
    case semCandidato(motivo: String?)
    case rede(String)

    public static var mensagemSemChave: String { Provedor.mensagemSemChave }
    public static var mensagemAutenticacaoInvalida: String { Provedor.mensagemAutenticacaoInvalida }

    public var errorDescription: String? {
        switch self {
        case .semChave:
            return Self.mensagemSemChave
        case .http(let status, let mensagem):
            if status == 401 || status == 403 {
                return Self.mensagemAutenticacaoInvalida
            }
            if mensagem.isEmpty {
                return "Erro HTTP \(status) na \(Provedor.nomeDaAPI)."
            }
            return "Erro HTTP \(status) na \(Provedor.nomeDaAPI): \(mensagem)"
        case .semCandidato(let motivo):
            if let motivo, !motivo.isEmpty {
                return "\(Provedor.sujeito) não retornou conteúdo (\(motivo))."
            }
            return "\(Provedor.sujeito) não retornou conteúdo."
        case .rede(let mensagem):
            return "Falha de rede ao falar \(Provedor.nome(.com)): \(mensagem)"
        }
    }

    /// Devolve uma cópia garantindo que a chave de API não esteja presente na mensagem.
    public func sanitizado(chave: String) -> Self {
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

public typealias ErroGemini = ErroDoProvedor<ProvedorGemini>
public typealias ErroMeta = ErroDoProvedor<ProvedorMeta>
