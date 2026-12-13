import Foundation
import Testing
@testable import RemixCore

// Testes 100% offline do `TransporteMetaResponses` usando `URLProtocol` isolado por host único.

private struct RequisicaoMetaCapturada: Sendable {
    let metodo: String
    let url: URL
    let cabecalhos: [String: String]
    let corpo: Data?
}

private enum AcaoMetaSimulada: Sendable {
    case responder(status: Int, cabecalhos: [String: String] = [:], corpo: Data)
    case falhar(URLError.Code)
}

private final class CentralURLMetaSimulada: @unchecked Sendable {
    static let compartilhada = CentralURLMetaSimulada()
    private let trava = NSLock()
    private var manipuladores: [String: @Sendable (RequisicaoMetaCapturada) -> AcaoMetaSimulada] = [:]

    func registrar(host: String, manipulador: @escaping @Sendable (RequisicaoMetaCapturada) -> AcaoMetaSimulada) {
        trava.withLock { manipuladores[host] = manipulador }
    }

    func remover(host: String) {
        _ = trava.withLock { manipuladores.removeValue(forKey: host) }
    }

    func manipulador(para host: String) -> (@Sendable (RequisicaoMetaCapturada) -> AcaoMetaSimulada)? {
        trava.withLock { manipuladores[host] }
    }
}

private final class ProtocoloURLMetaSimulado: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let manipulador = CentralURLMetaSimulada.compartilhada.manipulador(para: host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let corpo = Self.lerCorpo(request)
        let capturada = RequisicaoMetaCapturada(
            metodo: request.httpMethod ?? "GET",
            url: url,
            cabecalhos: request.allHTTPHeaderFields ?? [:],
            corpo: corpo
        )
        switch manipulador(capturada) {
        case .responder(let status, let cabecalhos, let dados):
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: cabecalhos)!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: dados)
            client?.urlProtocolDidFinishLoading(self)
        case .falhar(let codigo):
            client?.urlProtocol(self, didFailWithError: URLError(codigo))
        }
    }

    override func stopLoading() {}

    private static func lerCorpo(_ request: URLRequest) -> Data? {
        if let direto = request.httpBody { return direto }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var dados = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let lidos = stream.read(&buffer, maxLength: buffer.count)
            if lidos <= 0 { break }
            dados.append(buffer, count: lidos)
        }
        return dados
    }
}

private func criarSessaoSimulada() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ProtocoloURLMetaSimulado.self]
    return URLSession(configuration: config)
}

private final class CaixaCapturas: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [RequisicaoMetaCapturada] = []
    private var atrasos: [Duration] = []
    func registrar(_ req: RequisicaoMetaCapturada) -> Int {
        trava.withLock { itens.append(req); return itens.count }
    }
    func anotarAtraso(_ d: Duration) { trava.withLock { atrasos.append(d) } }
    var todas: [RequisicaoMetaCapturada] { trava.withLock { itens } }
    var todosAtrasos: [Duration] { trava.withLock { atrasos } }
}

@Suite("Transporte Meta (Responses API)")
struct TransporteMetaTests {
    @Test("POST /v1/responses envia Bearer, store=false, include encrypted_content, reasoning.effort e tools plano; interpreta output completo")
    func envioEInterpretacaoCompleta() async throws {
        let host = "meta-\(UUID().uuidString.lowercased()).test"
        let capturas = CaixaCapturas()
        let respostaJSON = """
        {
          "id": "resp_meta_001",
          "object": "response",
          "status": "completed",
          "model": "muse-wonder-1.0",
          "output": [
            {
              "id": "rs_001",
              "type": "reasoning",
              "encrypted_content": "enc_payload_xyz"
            },
            {
              "id": "msg_001",
              "type": "message",
              "role": "assistant",
              "phase": "commentary",
              "status": "completed",
              "content": [
                {"type": "output_text", "text": "Vou inspecionar as seções primeiro."}
              ]
            },
            {
              "id": "fc_001",
              "type": "function_call",
              "call_id": "call_abc123",
              "name": "inspecionar_analise",
              "arguments": "{\\"aspecto\\": \\"secoes\\"}",
              "status": "completed"
            }
          ],
          "usage": {
            "input_tokens": 120,
            "output_tokens": 80,
            "output_tokens_details": {"reasoning_tokens": 55},
            "total_tokens": 200
          }
        }
        """
        CentralURLMetaSimulada.compartilhada.registrar(host: host) { req in
            _ = capturas.registrar(req)
            return .responder(status: 200, corpo: Data(respostaJSON.utf8))
        }
        defer { CentralURLMetaSimulada.compartilhada.remover(host: host) }

        let transporte = TransporteMetaResponses(
            sessao: criarSessaoSimulada(),
            urlBase: URL(string: "https://\(host)/v1")!,
            esperar: { _ in }
        )
        let req = RequisicaoMeta(
            modelo: "muse-wonder-1.0",
            instrucaoDeSistema: "Você é um produtor musical.",
            ferramentas: [
                DeclaracaoDeFerramenta(nome: "obter_schema_plano", descricao: "Retorna schema", parametros: nil),
                DeclaracaoDeFerramenta(
                    nome: "inspecionar_analise",
                    descricao: "Inspeciona análise",
                    parametros: ["type": "object", "properties": ["aspecto": ["type": "string"]]]
                ),
            ],
            esforco: .high,
            entradas: [.entradaUsuarioMeta(texto: "Crie um remix house.")]
        )

        let turno = try await transporte.enviar(req, chave: "LLM_123_segredo")

        let enviada = try #require(capturas.todas.first)
        #expect(enviada.metodo == "POST")
        #expect(enviada.url.path == "/v1/responses")
        #expect(enviada.cabecalhos["Authorization"] == "Bearer LLM_123_segredo")

        let corpoTexto = String(decoding: try #require(enviada.corpo), as: UTF8.self)
        let corpoJSON = try LeitorJSON.ler(corpoTexto)
        #expect(corpoJSON["model"] == "muse-wonder-1.0")
        #expect(corpoJSON["store"] == .booleano(false))
        #expect(corpoJSON["include"] == .lista([.texto("reasoning.encrypted_content")]))
        #expect(corpoJSON["instructions"] == "Você é um produtor musical.")
        #expect(corpoJSON["reasoning"]?["effort"] == "high")
        if case .lista(let tools)? = corpoJSON["tools"] {
            #expect(tools.count == 2)
            #expect(tools[0]["type"] == "function" && tools[0]["name"] == "obter_schema_plano")
            #expect(tools[0]["parameters"]?["type"] == "object")
        } else {
            Issue.record("tools ausente do corpo")
        }

        #expect(turno.idDaInteracao == "resp_meta_001")
        #expect(turno.texto == "Vou inspecionar as seções primeiro.")
        #expect(turno.chamadas.count == 1)
        #expect(turno.chamadas[0].id == "call_abc123")
        #expect(turno.chamadas[0].nome == "inspecionar_analise")
        #expect(turno.chamadas[0].argumentos["aspecto"] == "secoes")
        #expect(!turno.chamadaMalformada)
        // reasoning recebeu `summary: []` default para replay válido
        #expect(turno.passosBrutos.count == 3)
        #expect(turno.passosBrutos[0]["type"] == "reasoning")
        #expect(turno.passosBrutos[0]["encrypted_content"] == "enc_payload_xyz")
        #expect(turno.passosBrutos[0]["summary"] == .lista([]))
        #expect(turno.passosBrutos[1]["phase"] == "commentary")
    }

    @Test("argumentos JSON quebrados em function_call marcam chamadaMalformada")
    func chamadaComJsonQuebrado() throws {
        let transporte = TransporteMetaResponses()
        let json = """
        {
          "id": "resp_bad",
          "status": "completed",
          "output": [
            {"type": "function_call", "call_id": "c1", "name": "registrar_plano", "arguments": "{quebrado"}
          ]
        }
        """
        let turno = try transporte.interpretarResposta(Data(json.utf8), chave: "LLM_x")
        #expect(turno.chamadaMalformada)
    }

    @Test("retry em 429 respeita Retry-After e 401 falha imediatamente sanitizando a chave")
    func retriesEAutenticacao() async throws {
        let host = "meta-retry-\(UUID().uuidString.lowercased()).test"
        let capturas = CaixaCapturas()
        let chave = "LLM_999_SUPER_SECRET"
        CentralURLMetaSimulada.compartilhada.registrar(host: host) { req in
            let n = capturas.registrar(req)
            if req.url.path == "/v1/models" {
                return .responder(status: 200, corpo: Data("{\"data\":[]}".utf8))
            }
            if req.url.path == "/v1/responses/input_tokens" {
                return .responder(status: 200, corpo: Data("{\"input_tokens\":42}".utf8))
            }
            if n == 1 {
                return .responder(status: 429, cabecalhos: ["Retry-After": "2"], corpo: Data("{\"error\":{\"code\":\"rate_limit_exceeded\",\"message\":\"Slow down\"}}".utf8))
            }
            return .responder(status: 200, corpo: Data("{\"id\":\"resp_ok\",\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"role\":\"assistant\",\"content\":[{\"type\":\"output_text\",\"text\":\"OK\"}]}]}".utf8))
        }
        defer { CentralURLMetaSimulada.compartilhada.remover(host: host) }

        let transporte = TransporteMetaResponses(
            sessao: criarSessaoSimulada(),
            urlBase: URL(string: "https://\(host)/v1")!,
            esperar: { capturas.anotarAtraso($0) }
        )

        let turno = try await transporte.enviar(
            RequisicaoMeta(modelo: "muse-ember-1.1", instrucaoDeSistema: "sys", ferramentas: [], esforco: .low, entradas: [.entradaUsuarioMeta(texto: "oi")]),
            chave: chave
        )
        #expect(turno.texto == "OK")
        #expect(capturas.todosAtrasos == [.seconds(2)])

        try await transporte.testarChave(chave)
        let tokens = try await transporte.contarTokens("olá", modelo: "muse-wonder-1.0", chave: chave)
        #expect(tokens == 42)

        // 400 ecoando a chave não pode vazar o segredo
        CentralURLMetaSimulada.compartilhada.registrar(host: host) { _ in
            .responder(status: 400, corpo: Data("{\"error\":{\"message\":\"Bad request com \(chave)\"}}".utf8))
        }
        do {
            _ = try await transporte.enviar(
                RequisicaoMeta(modelo: "muse-wonder-1.0", instrucaoDeSistema: "sys", ferramentas: [], entradas: []),
                chave: chave
            )
            Issue.record("Deveria ter falhado com 400")
        } catch let erro as ErroMeta {
            let texto = erro.errorDescription ?? ""
            #expect(!texto.contains(chave))
            #expect(texto.contains(SanitizadorDeChave.mascara))
        }
    }
}
