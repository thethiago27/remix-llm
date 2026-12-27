import Foundation

/// Uma sessão a abrir: o executável, a instrução de sistema, o servidor MCP local do app (a porta e o token), o teto de chamadas de modelo e o
/// ambiente do app.
struct AberturaDaCLI: Sendable {
    let executavel: URL
    let sistema: String
    let porta: UInt16
    let token: String
    let maxTurnos: Int
    let ambiente: [String: String]
}

/// A linha de comando de um modelo que roda uma sessão com as ferramentas do app: o Claude Code ou o Codex. A rodada, a supervisão e as sessões
/// são as mesmas; aqui fica o que muda de uma para a outra: os argumentos, o ambiente, o formato dos eventos, as garantias do início e os textos.
protocol CLIDoModelo: Sendable {
    /// O nome gravado no registro da sessão e no histórico das revisões.
    var provedor: String { get }
    var origemDoPlano: OrigemDoPlano { get }
    /// O nome do programa, para o log e a tela.
    var nome: String { get }
    var nomeDoModelo: String { get }
    var idDoModelo: String { get }
    /// O modelo e o esforço, para o status.
    var rotulo: String { get }
    /// Por que a sessão não tem áudio.
    var semAudio: String { get }
    /// Quanto tempo sem nenhum evento encerra a sessão.
    var inatividade: Duration { get }

    /// A linha depois da instrução de sistema: como as ferramentas do app aparecem para o modelo.
    func linhaDoPrefixo(exemplo: String) -> String
    /// Grava a pasta temporária da sessão e monta os argumentos e o ambiente. Quem chama apaga a pasta.
    func abrir(_ abertura: AberturaDaCLI) async throws -> (pasta: PastaDaSessaoDoClaudeCode, argumentos: [String], ambiente: [String: String])
    func novoLeitor() -> any LeitorDaCLI
    /// O que há de errado com o que a sessão carregou (a cobrança, uma ferramenta ou um servidor de fora do app); `nil` deixa seguir.
    func recusa(_ inicio: InicioDoClaudeCode) -> ErroDoClaudeCode?
    func linhaDoLog(_ inicio: InicioDoClaudeCode) -> String
    /// O erro com o texto desta CLI.
    func erro(_ causa: ErroDoClaudeCode) -> any LocalizedError
}

/// Lê a saída da CLI, uma linha por vez.
protocol LeitorDaCLI: Sendable {
    /// `nil` para uma linha vazia ou que não é um evento.
    mutating func ler(_ linha: String) -> EventoDoClaudeCode?
}

struct ClaudeCodeCLI: CLIDoModelo {
    var modelo = ModeloDoClaudeCode.opus
    var esforco: EsforcoDoClaudeCode?

    let provedor = "claude-code"
    let origemDoPlano = OrigemDoPlano.claudeCode
    let nome = "Claude Code"
    let nomeDoModelo = "Claude"
    let semAudio = "o Claude não recebe áudio"
    let inatividade = Duration.seconds(300)
    var idDoModelo: String { modelo.rawValue }
    var rotulo: String { "claude \(modelo.rawValue)\(esforco.map { " [effort=\($0.rawValue)]" } ?? "")" }

    func linhaDoPrefixo(exemplo: String) -> String {
        "As ferramentas desta sessão aparecem para você com o prefixo \(SessaoDoClaudeCode.prefixo) (por exemplo, "
            + "\(SessaoDoClaudeCode.prefixo)\(exemplo)). Não há outras ferramentas: nada de arquivos, terminal ou web."
    }

    func abrir(_ a: AberturaDaCLI) async throws -> (pasta: PastaDaSessaoDoClaudeCode, argumentos: [String], ambiente: [String: String]) {
        let pasta = try PastaDaSessaoDoClaudeCode.criar(sistema: a.sistema, mcp: ArgumentosDoClaudeCode.configuracaoMCP(porta: a.porta, token: a.token))
        return (pasta, ArgumentosDoClaudeCode.argv(modelo: modelo, esforco: esforco, maxTurnos: a.maxTurnos, sistema: pasta.sistema, mcp: pasta.mcp),
                ArgumentosDoClaudeCode.ambiente(a.ambiente))
    }

    func novoLeitor() -> any LeitorDaCLI { Leitor() }

    func recusa(_ inicio: InicioDoClaudeCode) -> ErroDoClaudeCode? {
        if inicio.origemDaChave != "none" { return .foraDaAssinatura("apiKeySource \(inicio.origemDaChave ?? "ausente")") }
        if let estranha = inicio.ferramentas.first(where: { !$0.hasPrefix(SessaoDoClaudeCode.prefixo) }) { return .isolamento("a ferramenta \(estranha)") }
        if let outro = inicio.servidoresMCP.keys.sorted().first(where: { $0 != ArgumentosDoClaudeCode.nomeDoServidor }) {
            return .isolamento("o servidor MCP \(outro)")
        }
        return nil
    }

    func linhaDoLog(_ inicio: InicioDoClaudeCode) -> String {
        "Claude Code \(inicio.versao ?? "?"): modelo \(inicio.modelo ?? "?"), \(inicio.ferramentas.count) ferramentas do app, na assinatura."
    }

    func erro(_ causa: ErroDoClaudeCode) -> any LocalizedError { causa }

    private struct Leitor: LeitorDaCLI {
        mutating func ler(_ linha: String) -> EventoDoClaudeCode? { LeitorDoStreamJSON.ler(linha) }
    }
}
