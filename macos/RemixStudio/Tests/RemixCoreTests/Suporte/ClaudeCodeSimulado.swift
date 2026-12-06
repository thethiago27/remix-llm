import Foundation
@testable import RemixCore

// Tarefa 45.5: um `claude` de mentira que segue o 2.1.337 do spike 45.1. Lê o `--mcp-config` (url e token) e o `--max-turns` do argv, faz o
// handshake MCP na ordem real (`server/discover`, `initialize`, `notifications/initialized`, `GET`, `tools/list`), escreve o `stream-json` (init,
// thinking_tokens, um evento `assistant` por bloco com o mesmo `message.id`, rate_limit_event, tool_result, result) e chama as ferramentas por HTTP
// com o `_meta` `claudecode/toolUseId`. O roteiro diz o que o "modelo" faz em cada mensagem.

/// O que o simulado viu e fez, para os testes conferirem.
final class RegistroDoSimulado: @unchecked Sendable {
    private let trava = NSLock()
    private var _argv: [String] = []
    private var _entrada = ""
    private var _ambiente: [String: String] = [:]
    private var _sistema = ""
    private var _token = ""
    private var _pasta: URL?
    private var _ferramentas: [String] = []
    private var _mensagens = 0
    private var _chamadas: [(nome: String, resposta: String)] = []
    private var _terminou = false
    private var _sessoes = 0
    private var _entradas: [String] = []

    func iniciou(_ c: ComandoDoClaudeCode, sistema: String, token: String) {
        trava.withLock { _entradas.append(c.entrada); _argv = c.argumentos; _entrada = c.entrada; _ambiente = c.ambiente; _sistema = sistema; _token = token; _pasta = c.pasta }
    }
    func listou(_ nomes: [String]) { trava.withLock { _ferramentas = nomes } }
    func mensagem() { trava.withLock { _mensagens += 1 } }
    func chamou(_ nome: String, _ resposta: String) { trava.withLock { _chamadas.append((nome, resposta)) } }
    func terminou() { trava.withLock { _terminou = true } }
    /// O número (de 0) da sessão que começa.
    func novaSessao() -> Int { trava.withLock { defer { _sessoes += 1 }; return _sessoes } }

    var argv: [String] { trava.withLock { _argv } }
    var entrada: String { trava.withLock { _entrada } }
    var ambiente: [String: String] { trava.withLock { _ambiente } }
    var sistema: String { trava.withLock { _sistema } }
    var token: String { trava.withLock { _token } }
    var pasta: URL? { trava.withLock { _pasta } }
    var ferramentas: [String] { trava.withLock { _ferramentas } }
    var mensagens: Int { trava.withLock { _mensagens } }
    /// O pedido de cada sessão, na ordem (a do plano e a da revisão).
    var entradas: [String] { trava.withLock { _entradas } }
    var sessoes: Int { trava.withLock { _sessoes } }
    var chamadas: [(nome: String, resposta: String)] { trava.withLock { _chamadas } }
    var terminouOProcesso: Bool { trava.withLock { _terminou } }
}

struct ClaudeCodeSimulado: ExecutorDoClaudeCode {
    enum Passo: Sendable {
        /// Uma mensagem do modelo com estas chamadas de ferramenta (nome sem o prefixo).
        case chamadas([(String, JSONValor)])
        /// Uma mensagem só com texto: o `claude` termina com `success`.
        case texto(String)
        /// O `result` com erro (limite da assinatura, por exemplo), código 1.
        case erro(String)
        /// Fica parado até ser encerrado.
        case mudo
        /// Sai com este código, sem `result`.
        case sair(Int32)
    }

    var passos: [Passo]
    /// Se não vazio, o roteiro de cada sessão, na ordem (a do plano, depois a da revisão); passada a última, valem os `passos`.
    var passosPorSessao: [[Passo]] = []
    var origemDaChave = "none"
    var ferramentasExtras: [String] = []
    var servidoresExtras: [String] = []
    /// Um `claude` que não respeita o `--max-turns` (para a segunda proteção do supervisor).
    var ignorarTeto = false
    let registro = RegistroDoSimulado()

    func iniciar(_ comando: ComandoDoClaudeCode) throws -> any ProcessoDoClaudeCode {
        let n = registro.novaSessao()
        return ProcessoSimulado(comando, self, passos: n < passosPorSessao.count ? passosPorSessao[n] : passos)
    }
}

final class ProcessoSimulado: ProcessoDoClaudeCode, @unchecked Sendable {
    let linhas: AsyncStream<String>
    private let continuacao: AsyncStream<String>.Continuation
    private let tarefa: Task<Int32, Never>

    init(_ comando: ComandoDoClaudeCode, _ simulado: ClaudeCodeSimulado, passos: [ClaudeCodeSimulado.Passo]) {
        let (linhas, continuacao) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .unbounded)
        self.linhas = linhas
        self.continuacao = continuacao
        self.tarefa = Task {
            let codigo = await Self.rodar(comando, simulado, passos, continuacao)
            continuacao.finish()
            simulado.registro.terminou()
            return codigo
        }
    }

    func esperar() async -> (codigo: Int32, erro: [String]) { (await tarefa.value, []) }

    func encerrar() { tarefa.cancel() }

    static func emitir(_ c: AsyncStream<String>.Continuation, _ v: JSONValor) {
        c.yield(EscritorJSON.escrever(v, indentacao: nil))
    }

    static func rodar(_ comando: ComandoDoClaudeCode, _ sim: ClaudeCodeSimulado, _ passos: [ClaudeCodeSimulado.Passo],
                      _ saida: AsyncStream<String>.Continuation) async -> Int32 {
        let argv = comando.argumentos
        func valor(_ flag: String) -> String? { argv.firstIndex(of: flag).flatMap { $0 + 1 < argv.count ? argv[$0 + 1] : nil } }
        guard let caminhoDoMCP = valor("--mcp-config"), let maxTurnos = valor("--max-turns").flatMap(Int.init),
              let configuracao = try? LeitorJSON.ler(String(contentsOfFile: caminhoDoMCP, encoding: .utf8)),
              case .texto(let url)? = configuracao["mcpServers"]?["remix"]?["url"],
              case .texto(let autorizacao)? = configuracao["mcpServers"]?["remix"]?["headers"]?["Authorization"] else { return 2 }
        let sistema = valor("--system-prompt-file").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? ""
        sim.registro.iniciou(comando, sistema: sistema, token: String(autorizacao.dropFirst("Bearer ".count)))

        let sessao = URLSession(configuration: .ephemeral)
        defer { sessao.invalidateAndCancel() }
        func pedir(_ corpo: JSONValor?, metodo: String = "POST") async -> JSONValor? {
            var r = URLRequest(url: URL(string: url)!)
            r.httpMethod = metodo
            r.setValue(autorizacao, forHTTPHeaderField: "Authorization")
            r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            if let corpo { r.httpBody = Data(EscritorJSON.escrever(corpo, indentacao: nil).utf8) }
            guard let (dados, _) = try? await sessao.data(for: r), !dados.isEmpty else { return nil }
            return try? LeitorJSON.ler(String(decoding: dados, as: UTF8.self))
        }
        // o handshake, na ordem do 2.1.337
        _ = await pedir(["jsonrpc": "2.0", "id": "server-discover-probe-1", "method": "server/discover"])
        _ = await pedir(["jsonrpc": "2.0", "id": 0, "method": "initialize",
                         "params": ["protocolVersion": "2025-11-25", "capabilities": [:], "clientInfo": ["name": "claude-code", "version": "2.1.337"]]])
        _ = await pedir(["jsonrpc": "2.0", "method": "notifications/initialized"])
        _ = await pedir(nil, metodo: "GET")
        let lista = await pedir(["jsonrpc": "2.0", "id": 1, "method": "tools/list"])
        let nomes: [String] = (lista?["result"]?["tools"]?.lista ?? []).compactMap { $0["name"]?.texto }
        sim.registro.listou(nomes)
        if Task.isCancelled { return 143 }

        let servidores: [JSONValor] = (["remix"] + sim.servidoresExtras).map { (nome: String) -> JSONValor in ["name": .texto(nome), "status": "connected"] }
        let ferramentas: [String] = nomes.map { SessaoDoClaudeCode.prefixo + $0 } + sim.ferramentasExtras
        let inicio: JSONValor = ["type": "system", "subtype": "init", "apiKeySource": .texto(sim.origemDaChave), "claude_code_version": "2.1.337",
                                 "model": "claude-simulado", "permissionMode": "dontAsk", "tools": .textos(ferramentas), "mcp_servers": .lista(servidores)]
        emitir(saida, inicio)
        var mensagens = 0
        var indice = 0
        var idDaRequisicao = 2
        while true {
            if Task.isCancelled { return 143 }
            let passo = indice < passos.count ? passos[indice] : .texto("Encerrado.")
            indice += 1
            switch passo {
            case .mudo:
                try? await Task.sleep(for: .seconds(3600))
                return 143
            case .sair(let codigo):
                return codigo
            case .erro(let mensagem):
                emitir(saida, ["type": "result", "subtype": "error_during_execution", "is_error": true, "result": .texto(mensagem),
                               "num_turns": .inteiro(Int64(mensagens))])
                return 1
            case .texto(let texto):
                mensagens += 1
                sim.registro.mensagem()
                let id = "msg_sim_\(mensagens)"
                emitir(saida, ["type": "system", "subtype": "thinking_tokens", "estimated_tokens": 10])
                emitir(saida, ["type": "assistant", "message": ["id": .texto(id), "role": "assistant", "content": [["type": "text", "text": .texto(texto)]],
                                                                "usage": ["input_tokens": 3, "output_tokens": 5]]])
                emitir(saida, ["type": "result", "subtype": "success", "is_error": false, "num_turns": .inteiro(Int64(mensagens)), "result": .texto(texto),
                               "total_cost_usd": 0.001, "terminal_reason": "completed", "usage": ["input_tokens": 3, "output_tokens": 5]])
                return 0
            case .chamadas(let chamadas):
                mensagens += 1
                sim.registro.mensagem()
                let id = "msg_sim_\(mensagens)"
                emitir(saida, ["type": "system", "subtype": "thinking_tokens", "estimated_tokens": 10])
                emitir(saida, ["type": "assistant", "message": ["id": .texto(id), "content": [["type": "thinking", "thinking": ""]]]])
                var usos: [(id: String, nome: String, argumentos: JSONValor)] = []
                for (j, (nome, argumentos)) in chamadas.enumerated() {
                    let uso = "toolu_sim_\(mensagens)_\(j)"
                    usos.append((uso, nome, argumentos))
                    let bloco: JSONValor = ["type": "tool_use", "id": .texto(uso), "name": .texto(SessaoDoClaudeCode.prefixo + nome), "input": argumentos]
                    let uso7: JSONValor = ["input_tokens": 3, "output_tokens": .inteiro(Int64(7 * (j + 1)))]
                    let mensagem: JSONValor = ["id": .texto(id), "content": .lista([bloco]), "usage": uso7]
                    emitir(saida, ["type": "assistant", "message": mensagem])
                }
                emitir(saida, ["type": "rate_limit_event", "rate_limit_info": ["status": "allowed", "rateLimitType": "five_hour", "resetsAt": 1796523000]])
                for uso in usos {
                    if Task.isCancelled { return 143 }
                    idDaRequisicao += 1
                    let meta: JSONValor = ["claudecode/toolUseId": .texto(uso.id), "progressToken": .inteiro(Int64(idDaRequisicao))]
                    let parametros: JSONValor = ["name": .texto(uso.nome), "arguments": uso.argumentos, "_meta": meta]
                    let resposta = await pedir(["jsonrpc": "2.0", "id": .inteiro(Int64(idDaRequisicao)), "method": "tools/call", "params": parametros])
                    if Task.isCancelled { return 143 }
                    let texto = resposta?["result"]?["content"]?.lista?.first?["text"]?.texto ?? resposta?["error"]?["message"]?.texto ?? "sem resposta"
                    let erro = resposta?["error"] != nil || resposta?["result"]?["isError"] == true
                    sim.registro.chamou(uso.nome, texto)
                    let resultado: JSONValor = ["tool_use_id": .texto(uso.id), "type": "tool_result", "content": [["type": "text", "text": .texto(texto)]],
                                                "is_error": .booleano(erro)]
                    emitir(saida, ["type": "user", "message": ["role": "user", "content": .lista([resultado])]])
                }
                if mensagens >= maxTurnos, !sim.ignorarTeto {
                    emitir(saida, ["type": "result", "subtype": "error_max_turns", "is_error": true, "num_turns": .inteiro(Int64(mensagens + 1)),
                                   "terminal_reason": "max_turns", "errors": .textos(["Reached maximum number of turns (\(maxTurnos))"])])
                    return 1
                }
            }
        }
    }
}
