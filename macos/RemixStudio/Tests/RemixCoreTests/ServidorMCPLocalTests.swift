import Foundation
import Network
import Testing
@testable import RemixCore

// Tarefa 45.3: o servidor MCP local na ordem em que o `claude` 2.1.337 fala com ele (spike 45.1): `server/discover` (-32601), `initialize` com
// `2025-11-25` (a mesma versão de volta), `notifications/initialized` (202), `GET` (405), `tools/list` e `tools/call`. Um nome fora da lista é
// recusado sem chegar à ferramenta; sem o token, 401. Os testes de HTTP usam a pilha do sistema (URLSession) contra o servidor de verdade.

/// Ferramentas de teste: `eco` e `falha`, com as chamadas anotadas.
final class FerramentasDeEco: FerramentasDoServidorMCP, @unchecked Sendable {
    private let trava = NSLock()
    private var nomes: [String] = []
    private var ids: [String?] = []

    var chamadas: [String] { trava.withLock { nomes } }
    var idsDoUso: [String?] { trava.withLock { ids } }

    func listar() async -> [DeclaracaoDeFerramenta] {
        [DeclaracaoDeFerramenta(nome: "eco", descricao: "Devolve o texto.",
                                parametros: ["type": "object", "properties": ["texto": ["type": "string"]], "required": ["texto"]]),
         DeclaracaoDeFerramenta(nome: "falha", descricao: "Sempre recusa.")]
    }

    func chamar(nome: String, argumentos: JSONValor, idDoUso: String?) async -> ResultadoDaChamadaMCP {
        let conhecidas = await listar().map(\.nome)
        guard conhecidas.contains(nome) else { return .desconhecida }
        trava.withLock { nomes.append(nome); ids.append(idDoUso) }
        if nome == "falha" { return .resultado(texto: "recusado", erro: true) }
        let texto: String = if case .texto(let t)? = argumentos.campo("texto") { t } else { "" }
        return .resultado(texto: "ECO:\(texto)", erro: false)
    }
}

@Suite("Servidor MCP local (45.3)")
struct ServidorMCPLocalTests {
    static func rpc(_ id: Int, _ metodo: String, _ params: JSONValor? = nil) -> String {
        var m: JSONValor = ["jsonrpc": "2.0", "id": .inteiro(Int64(id)), "method": .texto(metodo)]
        if let params { m = m.comChave("params", params) }
        return EscritorJSON.escrever(m, indentacao: nil)
    }

    static func corpo(_ r: RespostaHTTPDoMCP) throws -> JSONValor { try LeitorJSON.ler(try #require(r.corpo)) }

    @Test("o JSON-RPC na ordem do claude: discover desconhecido, initialize com a versão pedida, notificação 202, a lista e a chamada")
    func ordemDoClaude() async throws {
        let ferramentas = FerramentasDeEco()
        let p = ProcessadorMCP(ferramentas: ferramentas)

        let descoberta = try Self.corpo(await p.processar(Self.rpc(0, "server/discover")))
        #expect(descoberta["error"]?["code"] == -32601)

        let inicio = await p.processar(Self.rpc(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [:],
                                                                  "clientInfo": ["name": "claude-code", "version": "2.1.337"]]))
        #expect(inicio.status == 200)
        let i = try Self.corpo(inicio)
        #expect(i["id"] == 1 && i["result"]?["protocolVersion"] == "2025-11-25")
        #expect(i["result"]?["serverInfo"]?["name"] == "remix")
        #expect(i["result"]?["capabilities"]?["tools"] != nil)

        let antiga = try Self.corpo(await p.processar(Self.rpc(2, "initialize", ["protocolVersion": "2024-11-05"])))
        #expect(antiga["result"]?["protocolVersion"] == "2024-11-05")
        let desconhecida = try Self.corpo(await p.processar(Self.rpc(3, "initialize", ["protocolVersion": "1999-01-01"])))
        #expect(desconhecida["result"]?["protocolVersion"] == "2025-11-25")

        let notificacao = await p.processar(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(notificacao == RespostaHTTPDoMCP(status: 202, corpo: nil))

        let lista = try Self.corpo(await p.processar(Self.rpc(4, "tools/list")))
        guard case .lista(let tools)? = lista["result"]?["tools"] else { Issue.record("sem tools"); return }
        #expect(tools.map { $0["name"] } == ["eco", "falha"])
        #expect(tools[0]["inputSchema"]?["required"] == ["texto"])
        #expect(tools[1]["inputSchema"]?["type"] == "object", "sem parâmetros, o esquema vazio")

        let eco = try Self.corpo(await p.processar(Self.rpc(5, "tools/call", ["name": "eco", "arguments": ["texto": "oi"],
                                                                              "_meta": ["claudecode/toolUseId": "toolu_01", "progressToken": 2]])))
        #expect(eco["result"]?["content"] == [["type": "text", "text": "ECO:oi"]])
        #expect(eco["result"]?["isError"] == false)

        let falha = try Self.corpo(await p.processar(Self.rpc(6, "tools/call", ["name": "falha", "arguments": [:]])))
        #expect(falha["result"]?["isError"] == true && falha["result"]?["content"]?.lista?.first?["text"] == "recusado")

        let ping = try Self.corpo(await p.processar(Self.rpc(7, "ping")))
        #expect(ping["result"] == .objeto(ObjetoJSON()))
        #expect(ferramentas.chamadas == ["eco", "falha"])
        #expect(ferramentas.idsDoUso == ["toolu_01", nil], "o id do bloco tool_use do _meta chega à ferramenta")
    }

    @Test("uma ferramenta fora da lista é recusada sem chegar à ferramenta; JSON inválido e tools/call sem nome também")
    func recusas() async throws {
        let ferramentas = FerramentasDeEco()
        let p = ProcessadorMCP(ferramentas: ferramentas)
        for nome in ["ouvir_previa", "Bash", "mcp__remix__eco"] {
            let r = try Self.corpo(await p.processar(Self.rpc(1, "tools/call", ["name": .texto(nome), "arguments": [:]])))
            #expect(r["error"]?["code"] == -32602, "\(nome) passou")
            #expect(r["result"] == nil)
        }
        #expect(ferramentas.chamadas.isEmpty)
        let semNome = try Self.corpo(await p.processar(Self.rpc(2, "tools/call", ["arguments": [:]])))
        #expect(semNome["error"]?["code"] == -32602)
        let invalido = await p.processar("{nao é json")
        #expect(invalido.status == 400)
        #expect(try Self.corpo(invalido)["error"]?["code"] == -32700)
        let lote = try Self.corpo(await p.processar("[\(Self.rpc(1, "ping")), {\"jsonrpc\":\"2.0\",\"method\":\"notifications/x\"}]"))
        guard case .lista(let respostas) = lote else { Issue.record("o lote não voltou em lista"); return }
        #expect(respostas.count == 1 && respostas[0]["id"] == 1)
    }

    @Test("a leitura do pedido HTTP: espera o corpo inteiro do Content-Length, recusa chunked e corpo grande demais")
    func leituraDoPedido() {
        let corpo = "{\"a\":1}"
        let cabeca = "POST /mcp?x=1 HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer t\r\nContent-Length: \(corpo.utf8.count)\r\n\r\n"
        #expect(PedidoHTTP.ler(Data(cabeca.utf8)) == .incompleto)
        #expect(PedidoHTTP.ler(Data((cabeca + "{\"a\"").utf8)) == .incompleto)
        guard case .pronto(let pedido) = PedidoHTTP.ler(Data((cabeca + corpo).utf8)) else { Issue.record("não leu"); return }
        #expect(pedido.metodo == "POST" && pedido.caminho == "/mcp" && pedido.cabecalhos["authorization"] == "Bearer t")
        #expect(String(decoding: pedido.corpo, as: UTF8.self) == corpo)
        #expect(PedidoHTTP.ler(Data("GET /mcp HTTP/1.1\r\nHost: x\r\n\r\n".utf8)) != .incompleto)
        #expect(PedidoHTTP.ler(Data("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)) == .invalido(status: 411))
        #expect(PedidoHTTP.ler(Data("POST /mcp HTTP/1.1\r\nContent-Length: \(PedidoHTTP.limiteDoCorpo + 1)\r\n\r\n".utf8)) == .invalido(status: 413))
        #expect(PedidoHTTP.ler(Data("POST /mcp HTTP/1.1\r\nContent-Length: -3\r\n\r\n".utf8)) == .invalido(status: 400))
    }

    @Test("pelo HTTP de verdade em 127.0.0.1: sem o token 401, GET 405, outro caminho 404, POST com o token 200 e Connection: close")
    func http() async throws {
        let ferramentas = FerramentasDeEco()
        let servidor = ServidorMCPLocal(ferramentas: ferramentas)
        let porta = try await servidor.iniciar()
        defer { servidor.parar() }
        #expect(servidor.token.count == 64 && servidor.token != ServidorMCPLocal.novoToken())
        let sessao = URLSession(configuration: .ephemeral)

        func pedir(_ metodo: String, _ caminho: String = "/mcp", token: String?, corpo: String? = nil) async throws -> (Int, String, HTTPURLResponse) {
            var r = URLRequest(url: URL(string: "http://127.0.0.1:\(porta)\(caminho)")!)
            r.httpMethod = metodo
            r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
            if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
            if let corpo {
                r.httpBody = Data(corpo.utf8)
                r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (dados, resposta) = try await sessao.data(for: r)
            let http = try #require(resposta as? HTTPURLResponse)
            return (http.statusCode, String(decoding: dados, as: UTF8.self), http)
        }

        let semToken = try await pedir("POST", token: nil, corpo: Self.rpc(1, "tools/list"))
        #expect(semToken.0 == 401)
        let tokenErrado = try await pedir("POST", token: "errado", corpo: Self.rpc(1, "tools/list"))
        #expect(tokenErrado.0 == 401)
        let get = try await pedir("GET", token: servidor.token)
        #expect(get.0 == 405 && get.2.value(forHTTPHeaderField: "Allow") == "POST")
        let outro = try await pedir("POST", "/outro", token: servidor.token, corpo: Self.rpc(1, "ping"))
        #expect(outro.0 == 404)

        let notificacao = try await pedir("POST", token: servidor.token, corpo: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        #expect(notificacao.0 == 202)
        let grande = String(repeating: "x", count: 200_000)
        let eco = try await pedir("POST", token: servidor.token, corpo: Self.rpc(2, "tools/call", ["name": "eco", "arguments": ["texto": .texto(grande)]]))
        #expect(eco.0 == 200)
        #expect(eco.2.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(try LeitorJSON.ler(eco.1)["result"]?["content"]?.lista?.first?["text"] == .texto("ECO:\(grande)"))
        #expect(ferramentas.chamadas == ["eco"], "só o pedido com o token chegou à ferramenta")
        sessao.invalidateAndCancel()
    }

    @Test("soltar a referência fecha a porta (o deinit chama parar)")
    func deinitFechaAPorta() async throws {
        let porta: UInt16
        do {
            let servidor = ServidorMCPLocal(ferramentas: FerramentasDeEco())
            porta = try await servidor.iniciar()
        }
        try await Task.sleep(for: .milliseconds(300))
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(porta)/mcp")!, timeoutInterval: 3)
        r.httpMethod = "POST"
        let sessao = URLSession(configuration: .ephemeral)
        defer { sessao.invalidateAndCancel() }
        await #expect(throws: (any Error).self) { _ = try await sessao.data(for: r) }
    }

    @Test("cancelar quem espera o iniciar cancela o ouvinte, sai com CancellationError e o servidor pode subir de novo")
    func iniciarCancelado() async throws {
        let servidor = ServidorMCPLocal(ferramentas: FerramentasDeEco())
        let tarefa = Task { try await servidor.iniciar() }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
        let porta = try await servidor.iniciar()
        #expect(porta != 0)
        servidor.parar()
    }

    @Test("conexão aceita e muda sem enviar nada é fechada pelo tempo limite de leitura")
    func timeoutDeLeitura() async throws {
        let servidor = ServidorMCPLocal(ferramentas: FerramentasDeEco(), tempoLimiteDeLeitura: .milliseconds(300))
        let porta = try await servidor.iniciar()
        defer { servidor.parar() }
        let fechou = Protegido(false)
        let conexao = NWConnection(to: .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: porta)!), using: .tcp)
        conexao.stateUpdateHandler = { estado in
            switch estado {
            case .failed, .cancelled: fechou.mudar { $0 = true }
            default: break
            }
        }
        conexao.start(queue: DispatchQueue(label: "teste.timeout-de-leitura"))
        conexao.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _, _, completo, erro in
            if completo || erro != nil { fechou.mudar { $0 = true } }
        }
        let inicio = ContinuousClock.now
        while !fechou.mudar({ $0 }), inicio.duration(to: .now) < .seconds(4) {
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(fechou.mudar { $0 }, "o servidor manteve a conexão idle aberta")
        conexao.cancel()
    }

    @Test("parar fecha a porta")
    func parar() async throws {
        let servidor = ServidorMCPLocal(ferramentas: FerramentasDeEco())
        let porta = try await servidor.iniciar()
        servidor.parar()
        try await Task.sleep(for: .milliseconds(200))
        var r = URLRequest(url: URL(string: "http://127.0.0.1:\(porta)/mcp")!, timeoutInterval: 3)
        r.httpMethod = "POST"
        let sessao = URLSession(configuration: .ephemeral)
        defer { sessao.invalidateAndCancel() }
        await #expect(throws: (any Error).self) { _ = try await sessao.data(for: r) }
    }
}
