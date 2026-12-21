import Foundation
import Testing
@testable import RemixCore

// Tarefa 11.1 — Transporte pela Gemini Interactions API (Reqs 24.1–24.7, 53.1–53.2, Error Scenario 5).
// Usa `URLProtocol` simulado isolado por host único para rodar em paralelo e 100% offline.

private struct RequisicaoCapturada: Sendable {
    let metodo: String
    let url: URL
    let cabecalhos: [String: String]
    let timeout: TimeInterval
    let corpo: Data?
}

private enum AcaoSimulada: Sendable {
    case responder(status: Int, cabecalhos: [String: String] = [:], corpo: Data)
    case falhar(URLError.Code, descricao: String? = nil)
    case pendurarAteCancelar(aoIniciar: @Sendable () -> Void, aoParar: @Sendable () -> Void)
}

private final class CentralURLSimulada: @unchecked Sendable {
    static let compartilhada = CentralURLSimulada()
    private let trava = NSLock()
    private var manipuladores: [String: @Sendable (RequisicaoCapturada) -> AcaoSimulada] = [:]

    func registrar(host: String, manipulador: @escaping @Sendable (RequisicaoCapturada) -> AcaoSimulada) {
        trava.lock()
        manipuladores[host] = manipulador
        trava.unlock()
    }

    func remover(host: String) {
        trava.lock()
        manipuladores.removeValue(forKey: host)
        trava.unlock()
    }

    func manipulador(para host: String) -> (@Sendable (RequisicaoCapturada) -> AcaoSimulada)? {
        trava.lock()
        defer { trava.unlock() }
        return manipuladores[host]
    }
}

private final class ProtocoloURLSimulado: URLProtocol, @unchecked Sendable {
    private let trava = NSLock()
    private var aoParar: (@Sendable () -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let manipulador = CentralURLSimulada.compartilhada.manipulador(para: host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let corpo = Self.lerCorpo(request)
        let capturada = RequisicaoCapturada(
            metodo: request.httpMethod ?? "GET",
            url: url,
            cabecalhos: request.allHTTPHeaderFields ?? [:],
            timeout: request.timeoutInterval,
            corpo: corpo
        )

        switch manipulador(capturada) {
        case .responder(let status, let cabecalhos, let dados):
            let resposta = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: cabecalhos)!
            client?.urlProtocol(self, didReceive: resposta, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: dados)
            client?.urlProtocolDidFinishLoading(self)

        case .falhar(let codigo, let descricao):
            if let descricao {
                let err = NSError(
                    domain: NSURLErrorDomain,
                    code: codigo.rawValue,
                    userInfo: [NSLocalizedDescriptionKey: descricao]
                )
                client?.urlProtocol(self, didFailWithError: err)
            } else {
                client?.urlProtocol(self, didFailWithError: URLError(codigo))
            }

        case .pendurarAteCancelar(let aoIniciar, let callback):
            trava.lock()
            aoParar = callback
            trava.unlock()
            aoIniciar()
        }
    }

    override func stopLoading() {
        trava.lock()
        let callback = aoParar
        aoParar = nil
        trava.unlock()
        callback?()
    }

    private static func lerCorpo(_ request: URLRequest) -> Data? {
        if let dados = request.httpBody { return dados }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var resultado = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let lidos = stream.read(&buffer, maxLength: buffer.count)
            if lidos <= 0 { break }
            resultado.append(buffer, count: lidos)
        }
        return resultado
    }
}

private final class CofreDeRegistros<T>: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [T] = []
    func adicionar(_ item: T) {
        trava.lock()
        itens.append(item)
        trava.unlock()
    }
    var todos: [T] {
        trava.lock()
        defer { trava.unlock() }
        return itens
    }
}

private func criarSessaoSimulada() -> (sessao: URLSession, host: String, urlBase: URL) {
    let host = "mock-\(UUID().uuidString.lowercased()).local"
    let cfg = URLSessionConfiguration.ephemeral
    cfg.protocolClasses = [ProtocoloURLSimulado.self]
    let sessao = URLSession(configuration: cfg)
    let urlBase = URL(string: "https://\(host)")!
    return (sessao, host, urlBase)
}

@Suite("Transporte Gemini Interactions API")
struct TransporteGeminiTests {
    @Test("payload de store=false e store=true, chave só no cabeçalho x-goog-api-key, timeout 300 s e passos brutos intactos")
    func payloadEPassosBrutos() async throws {
        let (sessao, host, urlBase) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host) }

        let capturadas = CofreDeRegistros<RequisicaoCapturada>()
        let chave = "segredo-super-confidencial-123"

        let passoPensamento: JSONValor = [
            "type": "thought",
            "signature": "sig_cripto_abc987",
            "summary": [["type": "text", "text": "Planejando drops"]],
        ]
        let passoChamada: JSONValor = [
            "type": "function_call",
            "id": "call_42",
            "name": "obter_schema_plano",
            "arguments": [:],
        ]
        let respostaJSON: JSONValor = [
            "id": "interacao_001",
            "status": "requires_action",
            "steps": [passoPensamento, passoChamada],
            "usage": ["total_input_tokens": 120, "total_output_tokens": 35],
        ]
        let dadosResposta = Data(EscritorJSON.escrever(respostaJSON, indentacao: nil).utf8)

        CentralURLSimulada.compartilhada.registrar(host: host) { req in
            capturadas.adicionar(req)
            return .responder(status: 200, corpo: dadosResposta)
        }

        let transporte = TransporteInteractions(sessao: sessao, urlBase: urlBase, esperar: { _ in })

        // 1. store=false (padrão), mesmo se interacaoAnterior for passado não envia previous_interaction_id
        let req1 = RequisicaoAoModelo(
            modelo: "gemini-4-hydrogen",
            instrucaoDeSistema: "Instrução de sistema exata",
            ferramentas: PlanejadorGemini.ferramentasClassicas,
            nivel: .high,
            entradas: [.entradaDoUsuario(texto: "Crie um remix house")],
            guardarNoServidor: false,
            interacaoAnterior: "ignorado-no-store-false"
        )
        let turno1 = try await transporte.enviar(req1, chave: chave)
        #expect(turno1.idDaInteracao == "interacao_001")
        #expect(turno1.passosBrutos == [passoPensamento, passoChamada])
        #expect(turno1.chamadas == [ChamadaDeFuncao(id: "call_42", nome: "obter_schema_plano", argumentos: [:])])
        #expect(turno1.texto.isEmpty)
        #expect(turno1.uso == ["total_input_tokens": 120, "total_output_tokens": 35])
        #expect(!turno1.chamadaMalformada)

        // 2. store=true envia previous_interaction_id e reenvia system_instruction, tools e generation_config
        let req2 = RequisicaoAoModelo(
            modelo: "gemini-4-hydrogen",
            instrucaoDeSistema: "Instrução de sistema exata",
            ferramentas: PlanejadorGemini.ferramentasClassicas,
            nivel: .high,
            entradas: [.resultadoDeFuncao(id: "call_42", nome: "obter_schema_plano", texto: "{}")],
            guardarNoServidor: true,
            interacaoAnterior: "interacao_001"
        )
        _ = try await transporte.enviar(req2, chave: chave)

        let lista = capturadas.todos
        #expect(lista.count == 2)

        for req in lista {
            #expect(req.metodo == "POST")
            #expect(req.url.path == "/v1beta/interactions")
            #expect(req.url.query == nil)
            #expect(req.timeout == 300)
            #expect(req.cabecalhos["x-goog-api-key"] == chave)
            #expect(req.cabecalhos["Content-Type"] == "application/json")
            let textoCorpo = String(decoding: req.corpo ?? Data(), as: UTF8.self)
            #expect(!textoCorpo.contains(chave))
        }

        let corpo1 = try LeitorJSON.ler(String(decoding: try #require(lista[0].corpo), as: UTF8.self))
        #expect(corpo1["model"] == .texto("gemini-4-hydrogen"))
        #expect(corpo1["store"] == .booleano(false))
        #expect(corpo1["previous_interaction_id"] == nil)
        #expect(corpo1["system_instruction"] == .texto("Instrução de sistema exata"))
        #expect(corpo1["generation_config"] == ["thinking_level": "high"])
        #expect(corpo1["tools"]?.lista?.compactMap { $0["name"]?.texto } == ["obter_schema_plano", "sugerir_variacoes", "registrar_plano"])

        let corpo2 = try LeitorJSON.ler(String(decoding: try #require(lista[1].corpo), as: UTF8.self))
        #expect(corpo2["store"] == .booleano(true))
        #expect(corpo2["previous_interaction_id"] == .texto("interacao_001"))
        #expect(corpo2["system_instruction"] == .texto("Instrução de sistema exata"))
        #expect(corpo2["generation_config"] == ["thinking_level": "high"])
        #expect(corpo2["tools"]?.lista?.compactMap { $0["name"]?.texto } == ["obter_schema_plano", "sugerir_variacoes", "registrar_plano"])
    }

    @Test("interpretação de outputs, model_output, MALFORMED_FUNCTION_CALL e bloqueio de segurança")
    func interpretacaoDeVariantesDeResposta() throws {
        let transporte = TransporteInteractions()

        // Formato model_output com vários blocos de texto e thought ignorado no texto final
        let modelOutput: JSONValor = [
            "id": "i_text",
            "status": "completed",
            "steps": [
                ["type": "thought", "signature": "sig1", "summary": [["type": "text", "text": "segredo interno"]]],
                ["type": "model_output", "content": [["type": "text", "text": "Olá "], ["type": "text", "text": "mundo"]]],
            ],
        ]
        let t1 = try transporte.interpretarResposta(Data(EscritorJSON.escrever(modelOutput, indentacao: nil).utf8), chave: "k")
        #expect(t1.texto == "Olá mundo")
        #expect(t1.passosBrutos.count == 2)

        // Formato outputs (preview)
        let outputsPreview: JSONValor = [
            "id": "i_prev",
            "status": "completed",
            "outputs": [["type": "text", "text": "Plano pronto"]],
        ]
        let t2 = try transporte.interpretarResposta(Data(EscritorJSON.escrever(outputsPreview, indentacao: nil).utf8), chave: "k")
        #expect(t2.texto == "Plano pronto")
        #expect(t2.passosBrutos.count == 1)

        // Chamada malformada via incomplete_details.reason e finish_reason
        let malformado1: JSONValor = [
            "id": "i_m1",
            "status": "incomplete",
            "incomplete_details": ["reason": "malformed_function_call"],
            "steps": [],
        ]
        let tm1 = try transporte.interpretarResposta(Data(EscritorJSON.escrever(malformado1, indentacao: nil).utf8), chave: "k")
        #expect(tm1.chamadaMalformada)
        #expect(tm1.motivoDeFim == "malformed_function_call")

        let malformado2: JSONValor = [
            "id": "i_m2",
            "finish_reason": "MALFORMED_FUNCTION_CALL",
            "steps": [],
        ]
        let tm2 = try transporte.interpretarResposta(Data(EscritorJSON.escrever(malformado2, indentacao: nil).utf8), chave: "k")
        #expect(tm2.chamadaMalformada)

        // Bloqueio por segurança sem passos
        let bloqueado: JSONValor = [
            "id": "i_blk",
            "status": "failed",
            "error": ["code": "safety", "message": "Input blocked"],
            "steps": [],
        ]
        let tb = try transporte.interpretarResposta(Data(EscritorJSON.escrever(bloqueado, indentacao: nil).utf8), chave: "k")
        #expect(tb.passosBrutos.isEmpty)
        #expect(tb.motivoDeBloqueio == "safety")
        #expect(!tb.chamadaMalformada)
    }

    @Test("retries em 429, 500, 503, 504 (1 s, 2 s, 4 s) e respeito a retryDelay da API")
    func retriesEBackoff() async throws {
        // 1. Esgota 3 novas tentativas (4 chamadas no total) em 503 com atrasos 1s, 2s, 4s
        for codigo in [429, 500, 503, 504] {
            let (sessao, host, urlBase) = criarSessaoSimulada()
            defer { CentralURLSimulada.compartilhada.remover(host: host) }

            let tentativas = CofreDeRegistros<Int>()
            let atrasos = CofreDeRegistros<Duration>()
            CentralURLSimulada.compartilhada.registrar(host: host) { _ in
                let n = tentativas.todos.count + 1
                tentativas.adicionar(n)
                return .responder(status: codigo, corpo: Data(#"{"error": {"message": "temporario"}}"#.utf8))
            }

            let transporte = TransporteInteractions(
                sessao: sessao,
                urlBase: urlBase,
                esperar: { atrasos.adicionar($0) }
            )
            let req = RequisicaoAoModelo(modelo: "gemini-4-hydrogen", instrucaoDeSistema: "s", ferramentas: [], entradas: [.entradaDoUsuario(texto: "oi")])

            do {
                _ = try await transporte.enviar(req, chave: "chave-x")
                Issue.record("esperava erro HTTP \(codigo)")
            } catch let erro as ErroGemini {
                #expect(erro == .http(status: codigo, mensagem: "temporario"))
            }
            #expect(tentativas.todos.count == 4)
            #expect(atrasos.todos == [.seconds(1), .seconds(2), .seconds(4)])
        }

        // 2. retryDelay no corpo JSON e Retry-After no cabeçalho são respeitados e recuperam no 3º envio
        let (sessao2, host2, urlBase2) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host2) }

        let chamadas2 = CofreDeRegistros<Int>()
        let atrasos2 = CofreDeRegistros<Duration>()
        CentralURLSimulada.compartilhada.registrar(host: host2) { _ in
            let n = chamadas2.todos.count + 1
            chamadas2.adicionar(n)
            if n == 1 {
                let corpo = #"{"error":{"code":429,"message":"cota","details":[{"@type":"type.googleapis.com/google.rpc.RetryInfo","retryDelay":"2.5s"}]}}"#
                return .responder(status: 429, corpo: Data(corpo.utf8))
            }
            if n == 2 {
                return .responder(status: 503, cabecalhos: ["Retry-After": "3"], corpo: Data(#"{"error":{"message":"sobrecarga"}}"#.utf8))
            }
            return .responder(status: 200, corpo: Data(#"{"id":"ok_3","status":"completed","steps":[{"type":"model_output","content":[{"type":"text","text":"recuperou"}]}]}"#.utf8))
        }

        let transporte2 = TransporteInteractions(sessao: sessao2, urlBase: urlBase2, esperar: { atrasos2.adicionar($0) })
        let req2 = RequisicaoAoModelo(modelo: "gemini-4-hydrogen", instrucaoDeSistema: "s", ferramentas: [], entradas: [.entradaDoUsuario(texto: "oi")])
        let turno = try await transporte2.enviar(req2, chave: "chave-y")
        #expect(turno.texto == "recuperou")
        #expect(chamadas2.todos.count == 3)
        #expect(atrasos2.todos == [.seconds(2.5), .seconds(3.0)])
    }

    @Test("falha de rede transitória faz até 3 retries; 400 não repete e vai para o log; 401/403 devolve mensagem fixa")
    func rede400E401403() async throws {
        // 1. Falha de rede transitória
        let (sessaoRede, hostRede, urlBaseRede) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: hostRede) }
        let chamadasRede = CofreDeRegistros<Int>()
        let atrasosRede = CofreDeRegistros<Duration>()
        CentralURLSimulada.compartilhada.registrar(host: hostRede) { _ in
            chamadasRede.adicionar(1)
            return .falhar(.networkConnectionLost)
        }
        let tRede = TransporteInteractions(sessao: sessaoRede, urlBase: urlBaseRede, esperar: { atrasosRede.adicionar($0) })
        let req = RequisicaoAoModelo(modelo: "gemini-4-hydrogen", instrucaoDeSistema: "s", ferramentas: [], entradas: [.entradaDoUsuario(texto: "oi")])
        do {
            _ = try await tRede.enviar(req, chave: "k")
            Issue.record("esperava ErroGemini.rede")
        } catch ErroGemini.rede {
            // ok
        }
        #expect(chamadasRede.todos.count == 4)
        #expect(atrasosRede.todos == [.seconds(1), .seconds(2), .seconds(4)])

        // 2. HTTP 400 não repete e registra a mensagem da API no log (sanitizada)
        let (sessao400, host400, urlBase400) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host400) }
        let chamadas400 = CofreDeRegistros<Int>()
        let logs400 = CofreDeRegistros<String>()
        let chaveSecreta = "AIza-CHAVE-MUITO-SECRETA-999"
        CentralURLSimulada.compartilhada.registrar(host: host400) { _ in
            chamadas400.adicionar(1)
            let corpo = #"{"error":{"message":"thinking_level minimal inválido para chave \#(chaveSecreta)"}}"#
            return .responder(status: 400, corpo: Data(corpo.utf8))
        }
        let t400 = TransporteInteractions(
            sessao: sessao400,
            urlBase: urlBase400,
            esperar: { _ in Issue.record("400 não deve esperar para retry") },
            aoRegistrarLog: { logs400.adicionar($0) }
        )
        do {
            _ = try await t400.enviar(req, chave: chaveSecreta)
            Issue.record("esperava HTTP 400")
        } catch let erro as ErroGemini {
            guard case .http(let status, let msg) = erro else {
                Issue.record("esperava .http(400), veio \(erro)")
                return
            }
            #expect(status == 400)
            #expect(msg.contains("thinking_level minimal inválido"))
            #expect(!msg.contains(chaveSecreta))
            #expect(!(erro.errorDescription ?? "").contains(chaveSecreta))
        }
        #expect(chamadas400.todos.count == 1)
        #expect(logs400.todos.count == 1)
        #expect(logs400.todos[0].contains("thinking_level minimal inválido"))
        #expect(!logs400.todos[0].contains(chaveSecreta))

        // 3. HTTP 401 e 403 sem retry e com a mensagem exata
        for status in [401, 403] {
            let (sessaoAuth, hostAuth, urlBaseAuth) = criarSessaoSimulada()
            defer { CentralURLSimulada.compartilhada.remover(host: hostAuth) }
            let chamadasAuth = CofreDeRegistros<Int>()
            CentralURLSimulada.compartilhada.registrar(host: hostAuth) { _ in
                chamadasAuth.adicionar(1)
                return .responder(status: status, corpo: Data(#"{"error":{"message":"API key \#(chaveSecreta) invalid"}}"#.utf8))
            }
            let tAuth = TransporteInteractions(sessao: sessaoAuth, urlBase: urlBaseAuth, esperar: { _ in Issue.record("401/403 não repete") })
            do {
                _ = try await tAuth.enviar(req, chave: chaveSecreta)
                Issue.record("esperava HTTP \(status)")
            } catch let erro as ErroGemini {
                #expect(erro == .http(status: status, mensagem: "Chave do Gemini inválida ou sem permissão."))
                #expect(erro.errorDescription == "Chave do Gemini inválida ou sem permissão.")
                #expect(!(erro.errorDescription ?? "").contains(chaveSecreta))
            }
            #expect(chamadasAuth.todos.count == 1)
        }
    }

    @Test("sanitização remove a chave bruta e codificada em URL de erros de rede e textos")
    func sanitizacaoDaChave() async throws {
        let segredo = "chave+com/simbolos=42"
        let codificada = segredo.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        let texto = "Falha com \(segredo) e url \(codificada)"
        let limpo = SanitizadorDeChave.sanitizar(texto, chave: segredo)
        #expect(!limpo.contains(segredo))
        #expect(!limpo.contains(codificada))
        #expect(limpo.contains(SanitizadorDeChave.mascara))

        let (sessao, host, urlBase) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host) }
        CentralURLSimulada.compartilhada.registrar(host: host) { _ in
            .falhar(.cannotConnectToHost, descricao: "Erro de conexão citando \(segredo)")
        }
        let transporte = TransporteInteractions(sessao: sessao, urlBase: urlBase, maxNovasTentativas: 0, esperar: { _ in })
        let req = RequisicaoAoModelo(modelo: "gemini-4-hydrogen", instrucaoDeSistema: "s", ferramentas: [], entradas: [.entradaDoUsuario(texto: "oi")])
        do {
            _ = try await transporte.enviar(req, chave: segredo)
            Issue.record("esperava ErroGemini.rede")
        } catch let erro as ErroGemini {
            #expect(!(erro.errorDescription ?? "").contains(segredo))
        }
    }

    @Test("cancelamento da Task cancela a requisição URLSession e lança CancellationError")
    func cancelamentoDaTask() async throws {
        let (sessao, host, urlBase) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host) }

        let iniciou = AsyncStream<Void>.makeStream()
        let parou = AsyncStream<Bool>.makeStream()

        CentralURLSimulada.compartilhada.registrar(host: host) { _ in
            .pendurarAteCancelar(
                aoIniciar: {
                    iniciou.continuation.yield(())
                },
                aoParar: {
                    parou.continuation.yield(true)
                    parou.continuation.finish()
                }
            )
        }

        let transporte = TransporteInteractions(sessao: sessao, urlBase: urlBase, esperar: { _ in })
        let req = RequisicaoAoModelo(modelo: "gemini-4-hydrogen", instrucaoDeSistema: "s", ferramentas: [], entradas: [.entradaDoUsuario(texto: "oi")])

        let tarefa = Task {
            try await transporte.enviar(req, chave: "chave-cancel")
        }

        var iterInicio = iniciou.stream.makeAsyncIterator()
        _ = await iterInicio.next()
        tarefa.cancel()

        do {
            _ = try await tarefa.value
            Issue.record("esperava CancellationError")
        } catch is CancellationError {
            // ok
        }

        var iterParada = parou.stream.makeAsyncIterator()
        let cancelouNoURLProtocol = await iterParada.next()
        #expect(cancelouNoURLProtocol == true)

        // Também testa cancelamento imediato/em corrida (múltiplas iterações sem travar nem vazar continuação)
        for _ in 0..<20 {
            let tarefaRapida = Task {
                try await transporte.enviar(req, chave: "chave-cancel")
            }
            tarefaRapida.cancel()
            do {
                _ = try await tarefaRapida.value
                Issue.record("esperava CancellationError em cancelamento imediato")
            } catch is CancellationError {
                // ok
            }
        }
    }

    @Test("uma sessão só para os transportes criados sem sessão: efêmera, sem cache, cookies nem credenciais, e separada da dos pesos")
    func sessaoCompartilhada() {
        let padrao = TransporteInteractions.sessaoPadrao
        #expect(TransporteInteractions().sessao === padrao)
        #expect(TransporteInteractions().sessao === TransporteInteractions(timeout: 10, maxNovasTentativas: 0).sessao)
        #expect(padrao !== GerenciadorDePesos.sessaoPadrao)
        let injetada = URLSession(configuration: .ephemeral)
        defer { injetada.invalidateAndCancel() }
        #expect(TransporteInteractions(sessao: injetada).sessao === injetada)

        let configuracao = padrao.configuration
        #expect(configuracao.urlCache == nil, "sem cache, testarChave nunca recebe a resposta de uma chave anterior")
        #expect(configuracao.requestCachePolicy == .reloadIgnoringLocalCacheData)
        #expect(configuracao.httpCookieStorage == nil)
        #expect(!configuracao.httpShouldSetCookies && configuracao.httpCookieAcceptPolicy == .never)
        #expect(configuracao.urlCredentialStorage == nil)
    }

    @Test("helpers testarChave (GET /v1beta/models) e apagarInteracao (DELETE /v1beta/interactions/{id})")
    func testarChaveEApagarInteracao() async throws {
        let (sessao, host, urlBase) = criarSessaoSimulada()
        defer { CentralURLSimulada.compartilhada.remover(host: host) }

        let capturadas = CofreDeRegistros<RequisicaoCapturada>()
        let chave = "chave-helpers-77"
        CentralURLSimulada.compartilhada.registrar(host: host) { req in
            capturadas.adicionar(req)
            return .responder(status: 200, corpo: Data("{}".utf8))
        }

        let transporte = TransporteInteractions(sessao: sessao, urlBase: urlBase, esperar: { _ in })
        try await transporte.testarChave(chave)
        try await transporte.apagarInteracao(id: "interacao_abc_123", chave: chave)

        let lista = capturadas.todos
        #expect(lista.count == 2)
        #expect(lista[0].metodo == "GET" && lista[0].url.path == "/v1beta/models" && lista[0].cabecalhos["x-goog-api-key"] == chave)
        #expect(lista[1].metodo == "DELETE" && lista[1].url.path == "/v1beta/interactions/interacao_abc_123" && lista[1].cabecalhos["x-goog-api-key"] == chave)

        // ID com path traversal ou barra é rejeitado localmente
        await #expect(throws: ErroGemini.self) {
            try await transporte.apagarInteracao(id: "../models", chave: chave)
        }
    }
}
