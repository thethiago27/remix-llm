import Foundation

/// O que Ajustes ▸ Qualidade ▸ Codex mostra do `codex` instalado: o caminho, a versão e o método do login, nunca o e-mail nem a chave. A leitura
/// não gasta a cota.
public enum SituacaoDoCodex: Sendable, Equatable {
    case naoEncontrado(procurados: [String])
    /// O `codex` achado não respondeu como esperado.
    case semResposta(caminho: String, motivo: String)
    case lido(caminho: String, versao: String, login: LoginDoCodex)

    public static func verificar(caminho: String?, ambiente: [String: String] = ProcessInfo.processInfo.environment) async -> SituacaoDoCodex {
        let localizador = LocalizadorDoCodex(configurado: caminho, ambiente: ambiente)
        guard let executavel = localizador.localizar() else { return .naoEncontrado(procurados: localizador.candidatos().map(\.path)) }
        do {
            let lido = try await localizador.inspecionar(executavel)
            return .lido(caminho: executavel.path, versao: lido.versao, login: lido.login)
        } catch {
            return .semResposta(caminho: executavel.path, motivo: (error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// O `codex` está achado e com o login do ChatGPT.
    public var pronto: Bool {
        if case .lido(_, _, .chatGPT) = self { return true }
        return false
    }

    public var caminho: String? {
        switch self {
        case .naoEncontrado: nil
        case .semResposta(let c, _), .lido(let c, _, _): c
        }
    }

    public var versao: String? {
        if case .lido(_, let v, _) = self { return v }
        return nil
    }

    public var linhaDoLogin: String {
        switch self {
        case .naoEncontrado: "Sem o codex, sem login para ler."
        case .semResposta(_, let motivo): motivo
        case .lido(_, _, .nenhum): "Sem login. No Terminal, rode `codex login` e entre com a conta do ChatGPT."
        case .lido(_, _, .chatGPT): "Conectado na conta do ChatGPT."
        case .lido(_, _, .outro(let metodo)):
            "Conectado por \(metodo), que cobra por uso. O app só abre a sessão com o login do ChatGPT: rode `codex login` no Terminal."
        }
    }

    /// Quando o `codex` não foi achado, a lista dos lugares procurados.
    public var procurados: [String] {
        if case .naoEncontrado(let p) = self { return p }
        return []
    }
}
