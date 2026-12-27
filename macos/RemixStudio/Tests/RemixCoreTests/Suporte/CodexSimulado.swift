import Foundation
@testable import RemixCore

// Um `codex exec` de mentira que segue o 0.180.0 da sonda (`docs/spikes-codex.md`): lê a porta do servidor MCP nos `-c` e o token no ambiente, faz o
// handshake MCP, escreve o JSONL (`thread.started`, `turn.started`, os itens e o `turn.completed`) e chama as ferramentas por HTTP, dentro de um item
// `exec`, como o Astra faz. O roteiro e o registro são os do Claude simulado.

/// Os testes com o Codex de verdade (`REMIX_TESTE_CODEX=1`) usam a rede e gastam a cota da assinatura do ChatGPT de quem roda.
enum CodexReal {
    static let ligado = ProcessInfo.processInfo.environment["REMIX_TESTE_CODEX"] == "1"
}

struct CodexSimulado: ExecutorDoClaudeCode {
    /// Os recursos que o `codex features list` da sonda mostrava, dos que o app desliga.
    static let recursos = Set(ArgumentosDoCodex.recursosDesligados)

    enum Passo: Sendable {
        /// Uma resposta do modelo: um `exec` com estas chamadas (nome sem o prefixo), ou as chamadas soltas, sem o `exec`.
        case chamadas([(String, JSONValor)], noExec: Bool = true)
        case texto(String)
        /// O `turn.failed`, código 1.
        case erro(String)
        /// Um item que não é do app (um comando, por exemplo), e a sessão segue.
        case item(JSONValor)
        case mudo
    }

    var passos: [Passo]
    let registro = RegistroDoSimulado()

    func iniciar(_ comando: ComandoDoClaudeCode) throws -> any ProcessoDoClaudeCode {
        _ = registro.novaSessao()
        return Processo(comando, self)
    }

    /// A CLI do Codex com a lista de recursos da sonda, sem rodar o `codex`.
    static func cli(_ modelo: ModeloDoCodex = .astra, esforco: EsforcoDoCodex = .high) -> CodexCLI {
        CodexCLI(modelo: modelo, esforco: esforco, recursosConhecidos: { _, _ in recursos })
    }

    private final class Processo: ProcessoDoClaudeCode, @unchecked Sendable {
        let linhas: AsyncStream<String>
        private let tarefa: Task<Int32, Never>

        init(_ comando: ComandoDoClaudeCode, _ sim: CodexSimulado) {
            let (linhas, continuacao) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .unbounded)
            self.linhas = linhas
            tarefa = Task {
                let codigo = await CodexSimulado.rodar(comando, sim, continuacao)
                continuacao.finish()
                sim.registro.terminou()
                return codigo
            }
        }

        func esperar() async -> (codigo: Int32, erro: [String]) { (await tarefa.value, []) }
        func encerrar() { tarefa.cancel() }
    }

    private static func rodar(_ comando: ComandoDoClaudeCode, _ sim: CodexSimulado, _ saida: AsyncStream<String>.Continuation) async -> Int32 {
        let argv = comando.argumentos
        func ajuste(_ chave: String) -> String? {
            argv.first { $0.hasPrefix(chave + "=") }.map { $0.dropFirst(chave.count + 1).trimmingCharacters(in: ["\""]) }
        }
        guard argv.first == "exec", argv.last == "-", let url = ajuste("mcp_servers.remix.url"),
              let variavel = ajuste("mcp_servers.remix.bearer_token_env_var"), let token = comando.ambiente[variavel],
              let sistema = ajuste("model_instructions_file").flatMap({ try? String(contentsOfFile: $0, encoding: .utf8) }) else { return 2 }
        sim.registro.iniciou(comando, sistema: sistema, token: token)

        let rede = URLSession(configuration: .ephemeral)
        defer { rede.invalidateAndCancel() }
        var idDaRequisicao = 0
        func pedir(_ metodo: String, _ parametros: JSONValor = [:]) async -> JSONValor? {
            idDaRequisicao += 1
            var r = URLRequest(url: URL(string: url)!)
            r.httpMethod = "POST"
            r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            r.httpBody = Data(EscritorJSON.escrever(["jsonrpc": "2.0", "id": .inteiro(Int64(idDaRequisicao)), "method": .texto(metodo), "params": parametros],
                                                    indentacao: nil).utf8)
            guard let (dados, _) = try? await rede.data(for: r), !dados.isEmpty else { return nil }
            return try? LeitorJSON.ler(String(decoding: dados, as: UTF8.self))
        }
        func emitir(_ v: JSONValor) { saida.yield(EscritorJSON.escrever(v, indentacao: nil)) }
        func item(_ fase: String, _ v: JSONValor) { emitir(["type": .texto("item.\(fase)"), "item": v]) }

        _ = await pedir("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "codex-mcp-client", "version": "0.180.0"]])
        let lista = await pedir("tools/list")
        sim.registro.listou((lista?["result"]?["tools"]?.lista ?? []).compactMap { $0["name"]?.texto })
        emitir(["type": "thread.started", "thread_id": "sessao-simulada"])
        emitir(["type": "turn.started"])
        var itens = 0
        func novoID() -> JSONValor { defer { itens += 1 }; return .texto("item_\(itens)") }

        for passo in sim.passos + [.texto("Encerrado.")] {
            if Task.isCancelled { return 143 }
            switch passo {
            case .mudo:
                try? await Task.sleep(for: .seconds(3600))
                return 143
            case .erro(let mensagem):
                emitir(["type": "error", "message": .texto(mensagem)])
                emitir(["type": "turn.failed", "error": ["message": .texto(mensagem)]])
                return 1
            case .item(let v):
                item("started", v)
            case .texto(let texto):
                sim.registro.mensagem()
                item("completed", ["id": novoID(), "type": "agent_message", "text": .texto(texto)])
                emitir(["type": "turn.completed", "usage": ["input_tokens": 3, "cached_input_tokens": 0, "output_tokens": 5]])
                return 0
            case .chamadas(let chamadas, let noExec):
                sim.registro.mensagem()
                let codigo: JSONValor = ["id": novoID(), "type": "tool_call", "tool": "exec"]
                if noExec { item("started", codigo) }
                for (nome, argumentos) in chamadas {
                    if Task.isCancelled { return 143 }
                    let id = novoID()
                    item("started", ["id": id, "type": "mcp_tool_call", "server": "remix", "tool": .texto(nome), "arguments": argumentos, "status": "in_progress"])
                    let resposta = await pedir("tools/call", ["name": .texto(nome), "arguments": argumentos])
                    if Task.isCancelled { return 143 }
                    let texto = resposta?["result"]?["content"]?.lista?.first?["text"]?.texto ?? resposta?["error"]?["message"]?.texto ?? "sem resposta"
                    let falhou = resposta?["error"] != nil || resposta?["result"]?["isError"] == true
                    sim.registro.chamou(nome, texto)
                    item("completed", ["id": id, "type": "mcp_tool_call", "server": "remix", "tool": .texto(nome), "arguments": argumentos,
                                       "result": ["content": [["type": "text", "text": .texto(texto)]]], "status": .texto(falhou ? "failed" : "completed")])
                }
                if noExec { item("completed", codigo) }
            }
        }
        return 0
    }
}
