import Foundation
import Network

// Tarefa 45.3 (design do planejador Claude pelo Claude Code, seção 5.2; spike 45.1): o servidor MCP que o `claude` usa para chamar as ferramentas
// do v2 que rodam no app. MCP por HTTP, só `POST` com resposta `application/json` (sem SSE): um `GET` ou `DELETE` responde 405 e uma notificação
// responde 202. Escuta só em 127.0.0.1, numa porta livre, e exige `Authorization: Bearer <token>`, com um token novo por sessão. Cada resposta
// fecha a conexão (`Connection: close`). Conexão aceita e muda por `tempoLimiteDeLeitura` é fechada. O processador JSON-RPC fica separado do
// HTTP, para os testes.

/// Uma ferramenta chamada pelo cliente MCP: o texto do resultado e se é uma recusa, ou "não existe" (nome fora da lista).
public enum ResultadoDaChamadaMCP: Sendable, Equatable {
    case resultado(texto: String, erro: Bool)
    case desconhecida
}

/// O que o servidor expõe. A lista é a fonte da verdade: um `tools/call` com nome fora dela é recusado antes de chegar à ferramenta.
public protocol FerramentasDoServidorMCP: Sendable {
    func listar() async -> [DeclaracaoDeFerramenta]
    /// `idDoUso` é o id do bloco `tool_use` do modelo, que o `claude` manda em `_meta` (`claudecode/toolUseId`); `nil` se não veio.
    func chamar(nome: String, argumentos: JSONValor, idDoUso: String?) async -> ResultadoDaChamadaMCP
}

public struct RespostaHTTPDoMCP: Sendable, Equatable {
    public let status: Int
    public let corpo: String?
}

/// O JSON-RPC do MCP: `initialize`, `notifications/*`, `ping`, `tools/list` e `tools/call`. O resto, `server/discover` incluso, é método
/// desconhecido (`-32601`), e o `claude` segue (spike 45.1).
public struct ProcessadorMCP: Sendable {
    public static let versoesSuportadas = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    public let ferramentas: any FerramentasDoServidorMCP

    public init(ferramentas: any FerramentasDoServidorMCP) {
        self.ferramentas = ferramentas
    }

    public func processar(_ corpo: String) async -> RespostaHTTPDoMCP {
        let valor: JSONValor
        do { valor = try LeitorJSON.ler(corpo) } catch {
            return RespostaHTTPDoMCP(status: 400, corpo: Self.texto(Self.erro(id: .nulo, codigo: -32700, mensagem: "JSON inválido.")))
        }
        switch valor {
        case .lista(let mensagens):
            var respostas: [JSONValor] = []
            for m in mensagens { if let r = await responder(m) { respostas.append(r) } }
            return respostas.isEmpty ? RespostaHTTPDoMCP(status: 202, corpo: nil) : RespostaHTTPDoMCP(status: 200, corpo: Self.texto(.lista(respostas)))
        default:
            guard let r = await responder(valor) else { return RespostaHTTPDoMCP(status: 202, corpo: nil) }
            return RespostaHTTPDoMCP(status: 200, corpo: Self.texto(r))
        }
    }

    /// A resposta a uma mensagem; `nil` para notificação (sem `id`) e para respostas do cliente.
    func responder(_ mensagem: JSONValor) async -> JSONValor? {
        guard case .objeto(let o) = mensagem else { return Self.erro(id: .nulo, codigo: -32600, mensagem: "Mensagem JSON-RPC inválida.") }
        guard let id = o["id"] else { return nil }
        guard case .texto(let metodo)? = o["method"] else { return nil }
        let parametros = o["params"] ?? .objeto(ObjetoJSON())
        switch metodo {
        case "initialize":
            let pedida: String? = if case .texto(let v)? = parametros.campo("protocolVersion") { v } else { nil }
            let versao = pedida.flatMap { Self.versoesSuportadas.contains($0) ? $0 : nil } ?? Self.versoesSuportadas[0]
            return Self.resultado(id: id, [
                "protocolVersion": .texto(versao),
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": .texto(ArgumentosDoClaudeCode.nomeDoServidor), "version": "1"],
            ])
        case "ping":
            return Self.resultado(id: id, .objeto(ObjetoJSON()))
        case "tools/list":
            let lista = await ferramentas.listar().map { d -> JSONValor in
                ["name": .texto(d.nome), "description": .texto(d.descricao), "inputSchema": d.parametros ?? ["type": "object", "properties": [:]]]
            }
            return Self.resultado(id: id, ["tools": .lista(lista)])
        case "tools/call":
            guard case .texto(let nome)? = parametros.campo("name") else {
                return Self.erro(id: id, codigo: -32602, mensagem: "tools/call sem o nome da ferramenta.")
            }
            let argumentos = parametros.campo("arguments") ?? .objeto(ObjetoJSON())
            let idDoUso: String? = if case .texto(let t)? = parametros.campo("_meta")?.campo("claudecode/toolUseId") { t } else { nil }
            switch await ferramentas.chamar(nome: nome, argumentos: argumentos, idDoUso: idDoUso) {
            case .desconhecida:
                return Self.erro(id: id, codigo: -32602, mensagem: "Ferramenta desconhecida: \(nome).")
            case .resultado(let texto, let erro):
                return Self.resultado(id: id, ["content": [["type": "text", "text": .texto(texto)]], "isError": .booleano(erro)])
            }
        default:
            return Self.erro(id: id, codigo: -32601, mensagem: "Método desconhecido: \(metodo).")
        }
    }

    static func resultado(id: JSONValor, _ resultado: JSONValor) -> JSONValor {
        ["jsonrpc": "2.0", "id": id, "result": resultado]
    }

    static func erro(id: JSONValor, codigo: Int64, mensagem: String) -> JSONValor {
        ["jsonrpc": "2.0", "id": id, "error": ["code": .inteiro(codigo), "message": .texto(mensagem)]]
    }

    static func texto(_ valor: JSONValor) -> String { EscritorJSON.escrever(valor, indentacao: nil) }
}

/// Um pedido HTTP/1.1 já lido por inteiro (cabeçalhos e o corpo do `Content-Length`).
struct PedidoHTTP: Equatable {
    let metodo: String
    let caminho: String
    let cabecalhos: [String: String]
    let corpo: Data

    enum Leitura: Equatable {
        case incompleto
        case pronto(PedidoHTTP)
        case invalido(status: Int)
    }

    static let limiteDoCorpo = 16 << 20

    /// Lê um pedido do começo do buffer. Corpo sem `Content-Length` vale 0; `Transfer-Encoding: chunked` é recusado (411).
    static func ler(_ buffer: Data) -> Leitura {
        guard let fim = buffer.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return buffer.count > 64 << 10 ? .invalido(status: 431) : .incompleto
        }
        let cabeca = String(decoding: buffer[buffer.startIndex..<fim.lowerBound], as: UTF8.self)
        var linhas = cabeca.components(separatedBy: "\r\n")
        let partes = linhas.removeFirst().split(separator: " ")
        guard partes.count >= 2 else { return .invalido(status: 400) }
        var cabecalhos: [String: String] = [:]
        for linha in linhas {
            guard let dois = linha.firstIndex(of: ":") else { continue }
            cabecalhos[linha[..<dois].trimmingCharacters(in: .whitespaces).lowercased()] = linha[linha.index(after: dois)...].trimmingCharacters(in: .whitespaces)
        }
        if cabecalhos["transfer-encoding"]?.lowercased().contains("chunked") == true { return .invalido(status: 411) }
        let tamanho = Int(cabecalhos["content-length"] ?? "0") ?? -1
        guard tamanho >= 0 else { return .invalido(status: 400) }
        guard tamanho <= limiteDoCorpo else { return .invalido(status: 413) }
        let inicio = fim.upperBound
        guard buffer.count - (inicio - buffer.startIndex) >= tamanho else { return .incompleto }
        let corpo = Data(buffer[inicio..<(inicio + tamanho)])
        let caminho = String(partes[1].split(separator: "?", maxSplits: 1).first ?? "")
        return .pronto(PedidoHTTP(metodo: String(partes[0]).uppercased(), caminho: caminho, cabecalhos: cabecalhos, corpo: corpo))
    }
}

public final class ServidorMCPLocal: @unchecked Sendable {
    public let token: String
    private let processador: ProcessadorMCP
    /// Silêncio máximo numa conexão aceita antes de fechá-la. O cliente local manda o pedido de uma vez,
    /// então conexão parada é abandonada, não lenta para sempre.
    private let tempoLimiteDeLeitura: Duration
    private let fila = DispatchQueue(label: "remix.servidor-mcp")
    private let trava = NSLock()
    private var ouvinte: NWListener?
    private var conexoes: [ObjectIdentifier: NWConnection] = [:]
    private var temporizadores: [ObjectIdentifier: DispatchWorkItem] = [:]

    public init(ferramentas: any FerramentasDoServidorMCP, token: String = ServidorMCPLocal.novoToken(),
                tempoLimiteDeLeitura: Duration = .seconds(5)) {
        self.token = token
        self.processador = ProcessadorMCP(ferramentas: ferramentas)
        self.tempoLimiteDeLeitura = tempoLimiteDeLeitura
    }

    deinit { parar() }

    /// 32 bytes aleatórios em hexadecimal.
    public static func novoToken() -> String {
        var gerador = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &gerador)) }.joined()
    }

    /// Sobe em 127.0.0.1 numa porta livre e devolve a porta. Se a tarefa for cancelada enquanto espera,
    /// o ouvinte é cancelado e a espera sai com `CancellationError`: nada fica escutando por trás.
    public func iniciar() async throws -> UInt16 {
        try Task.checkCancellation()
        let parametros = NWParameters.tcp
        parametros.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let ouvinte: NWListener
        do { ouvinte = try NWListener(using: parametros) } catch { throw ErroDoClaudeCode.servidor(error.localizedDescription) }
        ouvinte.newConnectionHandler = { [weak self] conexao in self?.aceitar(conexao) }
        trava.withLock { self.ouvinte = ouvinte }
        let pronto = AsyncStream<Result<UInt16, ErroDoClaudeCode>>.makeStream()
        ouvinte.stateUpdateHandler = { estado in
            switch estado {
            case .ready:
                if let porta = ouvinte.port?.rawValue { pronto.continuation.yield(.success(porta)) }
                else { pronto.continuation.yield(.failure(.servidor("sem porta"))) }
                pronto.continuation.finish()
            case .failed(let erro):
                pronto.continuation.yield(.failure(.servidor(erro.localizedDescription)))
                pronto.continuation.finish()
            case .cancelled:
                pronto.continuation.finish()
            default:
                break
            }
        }
        ouvinte.start(queue: fila)
        let resultado = await withTaskCancellationHandler {
            var resultado: Result<UInt16, ErroDoClaudeCode>?
            for await r in pronto.stream {
                resultado = r
                break
            }
            return resultado
        } onCancel: {
            ouvinte.cancel()
        }
        if Task.isCancelled {
            ouvinte.cancel()
            trava.withLock { if self.ouvinte === ouvinte { self.ouvinte = nil } }
            throw CancellationError()
        }
        guard let resultado else {
            trava.withLock { if self.ouvinte === ouvinte { self.ouvinte = nil } }
            throw ErroDoClaudeCode.servidor("o servidor foi cancelado antes de subir")
        }
        return try resultado.get()
    }

    public func parar() {
        let (o, cs, itens) = trava.withLock { () -> (NWListener?, [NWConnection], [DispatchWorkItem]) in
            let atuais = (ouvinte, Array(conexoes.values), Array(temporizadores.values))
            ouvinte = nil
            conexoes = [:]
            temporizadores = [:]
            return atuais
        }
        o?.cancel()
        itens.forEach { $0.cancel() }
        for c in cs { c.cancel() }
    }

    private func aceitar(_ conexao: NWConnection) {
        // só conexões do próprio Mac (o ouvinte já está preso a 127.0.0.1; isto é a segunda proteção)
        if case .hostPort(let host, _) = conexao.endpoint, !Self.ehLoopback(host) {
            conexao.cancel()
            return
        }
        trava.withLock { conexoes[ObjectIdentifier(conexao)] = conexao }
        conexao.stateUpdateHandler = { [weak self] estado in
            switch estado {
            case .cancelled, .failed:
                guard let self else { return }
                let id = ObjectIdentifier(conexao)
                self.trava.withLock {
                    _ = self.conexoes.removeValue(forKey: id)
                    self.temporizadores.removeValue(forKey: id)?.cancel()
                }
            default: break
            }
        }
        conexao.start(queue: fila)
        armarTimeoutDeLeitura(conexao)
        ler(conexao, Data())
    }

    /// (Re)arma o timeout de leitura da conexão: sem bytes por `tempoLimiteDeLeitura`, ela é cancelada.
    /// Cada pedaço recebido rearma; o pedido completo desarma (a espera acabou). Roda na `fila`, como as
    /// leituras, então armar e disparar não se atropelam.
    private func armarTimeoutDeLeitura(_ conexao: NWConnection) {
        let id = ObjectIdentifier(conexao)
        let limite = tempoLimiteDeLeitura
        let item = DispatchWorkItem { [weak self] in
            guard let self else { conexao.cancel(); return }
            self.trava.withLock { _ = self.temporizadores.removeValue(forKey: id)?.cancel() }
            conexao.cancel()
        }
        trava.withLock {
            temporizadores[id]?.cancel()
            temporizadores[id] = item
        }
        let nanossegundos = (limite.components.seconds &* 1_000_000_000) + (limite.components.attoseconds / 1_000_000_000)
        let espera = DispatchTimeInterval.nanoseconds(Int(max(0, min(nanossegundos, Int64(Int.max)))))
        fila.asyncAfter(deadline: .now() + espera, execute: item)
    }

    private func desarmarTimeoutDeLeitura(_ conexao: NWConnection) {
        let id = ObjectIdentifier(conexao)
        trava.withLock { temporizadores.removeValue(forKey: id)?.cancel() }
    }

    static func ehLoopback(_ host: NWEndpoint.Host) -> Bool {
        switch host {
        case .ipv4(let a): a == .loopback
        case .ipv6(let a): a == .loopback || a.asIPv4 == .loopback
        case .name(let n, _): n == "localhost" || n == "127.0.0.1"
        @unknown default: false
        }
    }

    private func ler(_ conexao: NWConnection, _ acumulado: Data) {
        conexao.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] dados, _, completo, erro in
            guard let self else { conexao.cancel(); return }
            var buffer = acumulado
            if let dados { buffer.append(dados) }
            switch PedidoHTTP.ler(buffer) {
            case .incompleto:
                if completo || erro != nil { conexao.cancel() } else {
                    self.armarTimeoutDeLeitura(conexao)
                    self.ler(conexao, buffer)
                }
            case .invalido(let status):
                self.desarmarTimeoutDeLeitura(conexao)
                self.enviar(conexao, RespostaHTTPDoMCP(status: status, corpo: nil))
            case .pronto(let pedido):
                self.desarmarTimeoutDeLeitura(conexao)
                Task { self.enviar(conexao, await self.tratar(pedido)) }
            }
        }
    }

    func tratar(_ pedido: PedidoHTTP) async -> RespostaHTTPDoMCP {
        guard pedido.caminho == "/mcp" else { return RespostaHTTPDoMCP(status: 404, corpo: nil) }
        guard pedido.cabecalhos["authorization"] == "Bearer \(token)" else { return RespostaHTTPDoMCP(status: 401, corpo: nil) }
        guard pedido.metodo == "POST" else { return RespostaHTTPDoMCP(status: 405, corpo: nil) }
        return await processador.processar(String(decoding: pedido.corpo, as: UTF8.self))
    }

    private func enviar(_ conexao: NWConnection, _ resposta: RespostaHTTPDoMCP) {
        let corpo = Data((resposta.corpo ?? "").utf8)
        var cabeca = "HTTP/1.1 \(resposta.status) \(Self.razao(resposta.status))\r\n"
        if resposta.status == 405 { cabeca += "Allow: POST\r\n" }
        if resposta.corpo != nil { cabeca += "Content-Type: application/json\r\n" }
        cabeca += "Content-Length: \(corpo.count)\r\nConnection: close\r\n\r\n"
        conexao.send(content: Data(cabeca.utf8) + corpo, completion: .contentProcessed { _ in conexao.cancel() })
    }

    static func razao(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 202: "Accepted"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        case 411: "Length Required"
        case 413: "Payload Too Large"
        case 431: "Request Header Fields Too Large"
        default: "Status"
        }
    }
}
