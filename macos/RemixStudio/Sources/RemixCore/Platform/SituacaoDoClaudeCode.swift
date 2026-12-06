import Foundation

// Tarefa 45.7 (design do planejador Claude pelo Claude Code, seção 5.7): o que Ajustes ▸ Qualidade ▸ Claude Code mostra do `claude` instalado: o
// caminho, a versão e o login (só o método, a assinatura e o plano; nunca o e-mail nem a organização). A leitura roda `claude --version` e
// `claude auth status`, que não gastam a cota da assinatura.

public enum SituacaoDoClaudeCode: Sendable, Equatable {
    /// Nenhum `claude` nos caminhos tentados.
    case naoEncontrado(procurados: [String])
    /// O `claude` achado não respondeu como esperado.
    case semResposta(caminho: String, motivo: String)
    case lido(caminho: String, versao: String, login: LoginDoClaudeCode)

    /// Acha o `claude` (o caminho dos Ajustes, o `PATH` e os lugares de instalação) e lê a versão e o login.
    public static func verificar(caminho: String?, ambiente: [String: String] = ProcessInfo.processInfo.environment) async -> SituacaoDoClaudeCode {
        let localizador = LocalizadorDoClaudeCode(configurado: caminho, ambiente: ambiente)
        guard let executavel = localizador.localizar() else { return .naoEncontrado(procurados: localizador.candidatos().map(\.path)) }
        do {
            let lido = try await localizador.inspecionar(executavel)
            return .lido(caminho: executavel.path, versao: lido.versao, login: lido.login)
        } catch {
            return .semResposta(caminho: executavel.path, motivo: (error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// O `claude` está achado, com login e na assinatura: o job do Claude pode rodar.
    public var pronto: Bool {
        if case .lido(_, _, let login) = self { return login.naAssinatura }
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

    /// A linha do estado do login, sem o e-mail.
    public var linhaDoLogin: String {
        switch self {
        case .naoEncontrado: return "Sem o claude, sem login para ler."
        case .semResposta(_, let motivo): return "O claude não respondeu: \(motivo)"
        case .lido(_, _, let login):
            guard login.conectado else { return "Sem login. No Terminal, rode `claude auth login` e entre com a conta do claude.ai." }
            if login.naAssinatura {
                let partes = [login.assinatura.map { "assinatura \($0)" }, login.plano.map { "plano \($0)" }].compactMap { $0 }
                return "Conectado na conta do claude.ai" + (partes.isEmpty ? "" : " (" + partes.joined(separator: ", ") + ")")
            }
            return "Conectado por \(login.metodo ?? "um método desconhecido"), que não é o da assinatura do claude.ai."
        }
    }

    /// O aviso quando há login mas ele não é o da assinatura: a sessão seria cobrada por uso, e o app a recusa antes de começar.
    public var avisoDeCobranca: String? {
        guard case .lido(_, _, let login) = self, login.conectado, !login.naAssinatura else { return nil }
        return "Este login não é o da assinatura do claude.ai: uma sessão com ele seria cobrada por uso. O app recusa a sessão nesse caso; "
            + "entre com `claude auth login` na conta do claude.ai."
    }

    /// Quando o `claude` não foi achado, a lista dos lugares procurados.
    public var procurados: [String] {
        if case .naoEncontrado(let p) = self { return p }
        return []
    }
}
