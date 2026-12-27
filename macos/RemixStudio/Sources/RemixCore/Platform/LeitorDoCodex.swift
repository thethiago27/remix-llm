import Foundation

/// Lê os eventos do `codex exec --json` como os do Claude Code. O Codex não numera as respostas do modelo nem tem um teto delas, então o leitor as
/// conta: uma resposta nova começa quando o modelo fala ou chama algo depois de receber o resultado do que tinha chamado. No modo de código, a
/// chamada do modelo é o `exec` (ou o `wait`), e as ferramentas do app rodam dentro dele.
struct LeitorDoCodex: LeitorDaCLI {
    let modelo: String
    private var respostas = 0
    private var aberta = false
    /// Os `exec` em curso.
    private var codigos: Set<String> = []
    /// As ferramentas em curso que o modelo chamou sem o `exec`.
    private var diretas: Set<String> = []

    init(modelo: String) { self.modelo = modelo }

    /// Os itens de uma sessão isolada. Um comando, um arquivo mudado, uma busca na web ou um subagente encerram a sessão.
    private static let itensDoApp: Set<String> = ["agent_message", "reasoning", "todo_list", "tool_call", "mcp_tool_call", "error"]
    /// O `codex` é o servidor interno dele, que só lista os recursos dos servidores MCP.
    private static let servidores: Set<String> = [ArgumentosDoClaudeCode.nomeDoServidor, "codex"]

    mutating func ler(_ linha: String) -> EventoDoClaudeCode? {
        let limpa = linha.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limpa.hasPrefix("{"), let valor = try? LeitorJSON.ler(limpa), case .objeto(let o) = valor else { return nil }
        let tipo = LeitorDoStreamJSON.texto(o["type"]) ?? ""
        switch tipo {
        case "thread.started":
            return .inicio(InicioDoClaudeCode(modelo: modelo, versao: nil, origemDaChave: nil, ferramentas: [], servidoresMCP: [:], modoDePermissao: nil))
        case "item.started", "item.completed":
            guard let item = o["item"], let id = LeitorDoStreamJSON.texto(item.campo("id")) else { return .outro(tipo) }
            return ler(item, id: id, comecou: tipo == "item.started")
        case "turn.completed":
            return .fim(FimDoClaudeCode(subtipo: "success", erro: false, turnos: respostas, custoUSD: nil, motivoTerminal: nil, mensagens: [], uso: o["usage"]))
        case "turn.failed":
            let mensagem = LeitorDoStreamJSON.texto(o["error"]?.campo("message"))
            return .fim(FimDoClaudeCode(subtipo: "turn.failed", erro: true, turnos: respostas, custoUSD: nil, motivoTerminal: nil,
                                        mensagens: mensagem.map { [$0] } ?? [], uso: nil))
        default:
            // um `error` solto também avisa uma reconexão; o erro que encerra vem no `turn.failed`
            return .outro(tipo)
        }
    }

    private mutating func ler(_ item: JSONValor, id: String, comecou: Bool) -> EventoDoClaudeCode {
        let tipo = LeitorDoStreamJSON.texto(item.campo("type")) ?? ""
        guard Self.itensDoApp.contains(tipo) else { return .foraDoIsolamento("um item `\(tipo)`") }
        switch tipo {
        case "tool_call" where comecou:
            codigos.insert(id)
            return bloco()
        case "tool_call":
            // o `wait` só aparece no fim, e também é uma resposta do modelo
            let conhecido = codigos.remove(id) != nil
            let evento = conhecido ? .outro(tipo) : bloco()
            if codigos.isEmpty { aberta = false }
            return evento
        case "mcp_tool_call":
            let servidor = LeitorDoStreamJSON.texto(item.campo("server")) ?? ""
            guard Self.servidores.contains(servidor) else { return .foraDoIsolamento("o servidor MCP \(servidor)") }
            if comecou {
                if codigos.isEmpty { diretas.insert(id) }
                let nome = LeitorDoStreamJSON.texto(item.campo("tool")) ?? ""
                return bloco(chamadas: [UsoDeFerramentaDoClaudeCode(id: id, nome: "mcp__\(servidor)__\(nome)", entrada: item.campo("arguments") ?? .objeto(ObjetoJSON()))])
            }
            if diretas.remove(id) != nil, diretas.isEmpty { aberta = false }
            return .resultadoDeFerramenta(idDoUso: id, erro: LeitorDoStreamJSON.texto(item.campo("status")) == "failed")
        case "agent_message" where !comecou:
            return bloco(texto: LeitorDoStreamJSON.texto(item.campo("text")) ?? "")
        case "reasoning":
            return .pensando
        default:
            return .outro(tipo)
        }
    }

    /// Um bloco da resposta em curso, ou o primeiro de uma nova.
    private mutating func bloco(texto: String = "", chamadas: [UsoDeFerramentaDoClaudeCode] = []) -> EventoDoClaudeCode {
        if !aberta {
            respostas += 1
            aberta = true
        }
        return .modelo(BlocoDoModeloClaudeCode(idDaMensagem: "codex-\(respostas)", texto: texto, chamadas: chamadas, pensamento: false, uso: nil))
    }
}
