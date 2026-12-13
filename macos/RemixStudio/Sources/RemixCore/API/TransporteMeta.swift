import Foundation

// Transporte REST direto para a Meta Model API via Responses API (`POST /v1/responses`).
//
// Conferência na documentação oficial da Meta Model API (https://dev.meta.ai/docs/protocols/responses):
// 1. Modo stateless com replay criptografado de raciocínio: `store: false` + `include: ["reasoning.encrypted_content"]`.
//    Não guarda conversas no servidor e preserva o chain-of-thought entre turnos de ferramentas.
//    (Nunca combina `include: ["reasoning.encrypted_content"]` com `previous_response_id`, que retorna HTTP 400.)
// 2. `instructions`, `tools` e `reasoning.effort` são reenviados em toda requisição.
// 3. Ferramentas usam formato plano (`{"type": "function", "name": ..., "description": ..., "parameters": ...}`).
// 4. Autenticação via `Authorization: Bearer <MODEL_API_KEY>`, apenas HTTPS para `api.meta.ai`, `URLSession` efêmera
//    sem cache/cookies/credenciais e sanitização da chave em todos os logs e erros.

public struct RequisicaoMeta: Sendable, Equatable {
    public var modelo: String
    public var instrucaoDeSistema: String
    public var ferramentas: [DeclaracaoDeFerramenta]
    public var esforco: EsforcoMeta?
    public var entradas: [JSONValor]

    public init(
        modelo: String,
        instrucaoDeSistema: String,
        ferramentas: [DeclaracaoDeFerramenta],
        esforco: EsforcoMeta? = nil,
        entradas: [JSONValor]
    ) {
        self.modelo = modelo
        self.instrucaoDeSistema = instrucaoDeSistema
        self.ferramentas = ferramentas
        self.esforco = esforco
        self.entradas = entradas
    }
}

public protocol TransporteMeta: Sendable {
    func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo
    func testarChave(_ chave: String) async throws
    func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int
}

public enum ErroMeta: Error, Sendable, Equatable, LocalizedError {
    case semChave
    /// Erro HTTP retornado pela Meta Model API (mensagem sanitizada, nunca contendo a chave).
    case http(status: Int, mensagem: String)
    /// Resposta sem conteúdo útil ou bloqueada/falha no servidor.
    case semCandidato(motivo: String?)
    case rede(String)

    public static let mensagemSemChave =
        "Configure a chave da Meta em Ajustes ▸ Meta (crie em https://dev.meta.ai)"

    public static let mensagemAutenticacaoInvalida =
        "Chave da Meta inválida ou sem permissão."

    public var errorDescription: String? {
        switch self {
        case .semChave:
            return Self.mensagemSemChave
        case .http(let status, let mensagem):
            if status == 401 || status == 403 {
                return Self.mensagemAutenticacaoInvalida
            }
            if mensagem.isEmpty {
                return "Erro HTTP \(status) na Meta Model API."
            }
            return "Erro HTTP \(status) na Meta Model API: \(mensagem)"
        case .semCandidato(let motivo):
            if let motivo, !motivo.isEmpty {
                return "A Meta não retornou conteúdo (\(motivo))."
            }
            return "A Meta não retornou conteúdo."
        case .rede(let mensagem):
            return "Falha de rede ao falar com a Meta: \(mensagem)"
        }
    }

    public func sanitizado(chave: String) -> ErroMeta {
        switch self {
        case .semChave:
            return .semChave
        case .http(let status, let mensagem):
            return .http(status: status, mensagem: SanitizadorDeChave.sanitizar(mensagem, chave: chave))
        case .semCandidato(let motivo):
            return .semCandidato(motivo: motivo.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        case .rede(let mensagem):
            return .rede(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
        }
    }
}

public struct TransporteMetaResponses: TransporteMeta {
    public typealias Espera = @Sendable (Duration) async throws -> Void
    public typealias RegistradorDeLog = @Sendable (String) -> Void

    public static let urlBasePadrao = URL(string: "https://api.meta.ai/v1")!
    public static let timeoutPadrao: TimeInterval = 300
    public static let atrasosPadraoSegundos: [Double] = [1.0, 2.0, 4.0]
    public static let statusComNovaTentativa: Set<Int> = [429, 500, 503, 504]
    public static let sessaoPadrao = URLSession.efemeraSemEstado()

    public let sessao: URLSession
    public let urlBase: URL
    public let timeout: TimeInterval
    public let maxNovasTentativas: Int
    private let esperar: Espera
    private let aoRegistrarLog: RegistradorDeLog?

    public init(
        sessao: URLSession = TransporteMetaResponses.sessaoPadrao,
        urlBase: URL = TransporteMetaResponses.urlBasePadrao,
        timeout: TimeInterval = TransporteMetaResponses.timeoutPadrao,
        maxNovasTentativas: Int = 3,
        esperar: @escaping Espera = { duracao in try await Task.sleep(for: duracao) },
        aoRegistrarLog: RegistradorDeLog? = nil
    ) {
        self.sessao = sessao
        self.urlBase = urlBase
        self.timeout = timeout
        self.maxNovasTentativas = max(0, maxNovasTentativas)
        self.esperar = esperar
        self.aoRegistrarLog = aoRegistrarLog
    }

    // MARK: - Envio principal (`POST /v1/responses`)

    public func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo {
        let chaveLimpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chaveLimpa.isEmpty else { throw ErroMeta.semChave }

        let url = urlBase.appendingPathComponent("responses")
        let corpoJSON = montarCorpo(requisicao)
        let corpoDados = Data(EscritorJSON.escrever(corpoJSON, indentacao: nil).utf8)

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(chaveLimpa)", forHTTPHeaderField: "Authorization")
        req.httpBody = corpoDados

        let dados = try await executarComNovasTentativas(req, chave: chaveLimpa)
        return try interpretarResposta(dados, chave: chaveLimpa)
    }

    // MARK: - Helpers (`GET /v1/models` e `POST /v1/responses/input_tokens`)

    /// Valida a chave consultando `GET /v1/models` com `Authorization: Bearer`.
    public func testarChave(_ chave: String) async throws {
        let chaveLimpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chaveLimpa.isEmpty else { throw ErroMeta.semChave }

        let url = urlBase.appendingPathComponent("models")
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "GET"
        req.setValue("Bearer \(chaveLimpa)", forHTTPHeaderField: "Authorization")

        _ = try await executarComNovasTentativas(req, chave: chaveLimpa)
    }

    /// Conta tokens de entrada via `POST /v1/responses/input_tokens`.
    public func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int {
        let chaveLimpa = chave.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !chaveLimpa.isEmpty else { throw ErroMeta.semChave }

        let url = urlBase.appendingPathComponent("responses/input_tokens")
        let corpo: JSONValor = .objeto(ObjetoJSON([
            ("model", .texto(modelo)),
            ("input", .texto(texto)),
        ]))
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(chaveLimpa)", forHTTPHeaderField: "Authorization")
        req.httpBody = Data(EscritorJSON.escrever(corpo, indentacao: nil).utf8)

        let dados = try await executarComNovasTentativas(req, chave: chaveLimpa)
        guard case .objeto(let raiz)? = try? LeitorJSON.ler(String(decoding: dados, as: UTF8.self)),
              case .inteiro(let total)? = raiz["input_tokens"] else {
            throw ErroMeta.rede("Resposta sem input_tokens em /responses/input_tokens.")
        }
        return Int(total)
    }

    // MARK: - Serialização da requisição

    public func montarCorpo(_ requisicao: RequisicaoMeta) -> JSONValor {
        var corpo = ObjetoJSON()
        corpo["model"] = .texto(requisicao.modelo)
        corpo["instructions"] = .texto(requisicao.instrucaoDeSistema)
        corpo["store"] = .booleano(false)
        corpo["include"] = .lista([.texto("reasoning.encrypted_content")])

        if let esforco = requisicao.esforco {
            corpo["reasoning"] = .objeto(ObjetoJSON([
                ("effort", .texto(esforco.rawValue)),
            ]))
        }

        if !requisicao.ferramentas.isEmpty {
            corpo["tools"] = .lista(requisicao.ferramentas.map(serializarFerramenta))
        }

        corpo["input"] = .lista(requisicao.entradas)
        return .objeto(corpo)
    }

    private func serializarFerramenta(_ ferramenta: DeclaracaoDeFerramenta) -> JSONValor {
        let parametros = ferramenta.parametros ?? .objeto(ObjetoJSON([
            ("type", .texto("object")),
            ("properties", .objeto(ObjetoJSON())),
        ]))
        return .objeto(ObjetoJSON([
            ("type", .texto("function")),
            ("name", .texto(ferramenta.nome)),
            ("description", .texto(ferramenta.descricao)),
            ("parameters", parametros),
        ]))
    }

    // MARK: - Execução HTTP e política de novas tentativas

    private func executarComNovasTentativas(_ request: URLRequest, chave: String) async throws -> Data {
        var tentativa = 0
        while true {
            try Task.checkCancellation()
            do {
                let (dados, resposta) = try await dadosComCancelamento(for: request)
                try Task.checkCancellation()

                guard let http = resposta as? HTTPURLResponse else {
                    throw ErroMeta.rede("Resposta HTTP inválida.")
                }

                if (200...299).contains(http.statusCode) {
                    return dados
                }

                let status = http.statusCode
                if status == 401 || status == 403 {
                    let msg = ErroMeta.mensagemAutenticacaoInvalida
                    registrarLog("Meta HTTP \(status): \(msg)", chave: chave)
                    throw ErroMeta.http(status: status, mensagem: msg)
                }

                let detalhes = extrairErroHTTP(dados: dados, resposta: http, chave: chave)

                if status == 400 || status == 404 || status == 413 {
                    registrarLog("Meta HTTP \(status): \(detalhes.mensagem)", chave: chave)
                    throw ErroMeta.http(status: status, mensagem: detalhes.mensagem)
                }

                if Self.statusComNovaTentativa.contains(status), tentativa < maxNovasTentativas {
                    let atraso = detalhes.retryAfter ?? atrasoPadrao(tentativa: tentativa)
                    registrarLog(
                        "Meta HTTP \(status) (tentativa \(tentativa + 1)/\(maxNovasTentativas + 1)); aguardando \(String(format: "%.2f", atraso)) s.",
                        chave: chave
                    )
                    tentativa += 1
                    try await esperar(.seconds(atraso))
                    continue
                }

                registrarLog("Meta HTTP \(status): \(detalhes.mensagem)", chave: chave)
                throw ErroMeta.http(status: status, mensagem: detalhes.mensagem)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as ErroMeta {
                throw erro.sanitizado(chave: chave)
            } catch let urlError as URLError {
                if urlError.code == .cancelled || Task.isCancelled {
                    throw CancellationError()
                }
                let mensagem = SanitizadorDeChave.sanitizar(urlError.localizedDescription, chave: chave)
                if ehErroDeRedeTransitorio(urlError), tentativa < maxNovasTentativas {
                    let atraso = atrasoPadrao(tentativa: tentativa)
                    registrarLog(
                        "Falha de rede transitória na Meta (tentativa \(tentativa + 1)/\(maxNovasTentativas + 1)): \(mensagem); aguardando \(String(format: "%.2f", atraso)) s.",
                        chave: chave
                    )
                    tentativa += 1
                    try await esperar(.seconds(atraso))
                    continue
                }
                registrarLog("Falha de rede na Meta: \(mensagem)", chave: chave)
                throw ErroMeta.rede(mensagem)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    throw CancellationError()
                }
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                registrarLog("Falha inesperada no transporte Meta: \(mensagem)", chave: chave)
                throw ErroMeta.rede(mensagem)
            }
        }
    }

    private func dadosComCancelamento(for request: URLRequest) async throws -> (Data, URLResponse) {
        try Task.checkCancellation()
        let caixa = CaixaDeTarefaURLMeta()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuacao in
                let task = sessao.dataTask(with: request) { dados, resposta, erro in
                    if let erro {
                        if let urlErr = erro as? URLError, urlErr.code == .cancelled {
                            caixa.concluir(com: .failure(CancellationError()))
                        } else if (erro as NSError).domain == NSURLErrorDomain,
                                  (erro as NSError).code == NSURLErrorCancelled {
                            caixa.concluir(com: .failure(CancellationError()))
                        } else {
                            caixa.concluir(com: .failure(erro))
                        }
                        return
                    }
                    guard let dados, let resposta else {
                        caixa.concluir(com: .failure(ErroMeta.rede("Resposta vazia da sessão HTTP.")))
                        return
                    }
                    caixa.concluir(com: .success((dados, resposta)))
                }
                if caixa.iniciar(continuacao: continuacao, tarefa: task) {
                    task.resume()
                }
            }
        } onCancel: {
            caixa.cancelar()
        }
    }

    private func ehErroDeRedeTransitorio(_ erro: URLError) -> Bool {
        switch erro.code {
        case .cancelled, .badURL, .unsupportedURL:
            return false
        default:
            return true
        }
    }

    private func atrasoPadrao(tentativa: Int) -> Double {
        let tabela = Self.atrasosPadraoSegundos
        guard !tabela.isEmpty else { return 1.0 }
        return tabela[min(tentativa, tabela.count - 1)]
    }

    private func registrarLog(_ mensagem: String, chave: String) {
        aoRegistrarLog?(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
    }

    // MARK: - Interpretação de erro HTTP e `Retry-After`

    private struct DetalhesErroHTTP {
        let mensagem: String
        let retryAfter: Double?
    }

    private func extrairErroHTTP(dados: Data, resposta: HTTPURLResponse, chave: String) -> DetalhesErroHTTP {
        let textoBruto = String(decoding: dados, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var mensagem = textoBruto

        if !textoBruto.isEmpty,
           let json = try? LeitorJSON.ler(textoBruto),
           case .objeto(let raiz) = json {
            let alvo: ObjetoJSON
            if case .objeto(let err) = raiz["error"] {
                alvo = err
            } else {
                alvo = raiz
            }
            if case .texto(let msg) = alvo["message"], !msg.isEmpty {
                if case .texto(let code) = alvo["code"], !code.isEmpty {
                    mensagem = "[\(code)] \(msg)"
                } else {
                    mensagem = msg
                }
            }
        }

        var retryAfter: Double?
        if let cabecalho = resposta.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespacesAndNewlines),
           let segs = Double(cabecalho), segs.isFinite, segs >= 0 {
            retryAfter = segs
        }

        return DetalhesErroHTTP(
            mensagem: SanitizadorDeChave.sanitizar(mensagem, chave: chave),
            retryAfter: retryAfter
        )
    }

    // MARK: - Interpretação da resposta da Meta Responses API

    public func interpretarResposta(_ dados: Data, chave: String) throws -> TurnoDoModelo {
        let textoBruto = String(decoding: dados, as: UTF8.self)
        let json: JSONValor
        do {
            json = try LeitorJSON.ler(textoBruto)
        } catch {
            let msg = SanitizadorDeChave.sanitizar("JSON inválido na resposta da Meta Responses API: \(error)", chave: chave)
            throw ErroMeta.rede(msg)
        }

        guard case .objeto(let raiz) = json else {
            throw ErroMeta.rede("Resposta inesperada da Meta Responses API (não é um objeto JSON).")
        }

        let idDaResposta: String? = if case .texto(let id) = raiz["id"], !id.isEmpty { id } else { nil }
        let itensSaida: [JSONValor] = if case .lista(let output) = raiz["output"] { output } else { [] }

        var passosBrutos: [JSONValor] = []
        var chamadas: [ChamadaDeFuncao] = []
        var trechosDeTexto: [String] = []
        var chamadaMalformada = false

        for (indice, item) in itensSaida.enumerated() {
            guard case .objeto(var obj) = item else { continue }
            let tipoItem: String = if case .texto(let t) = obj["type"] { t } else { "" }

            switch tipoItem {
            case "reasoning":
                // Só preservamos itens de raciocínio que carregam `encrypted_content` (a API retorna HTTP 400 se um `rs_` for reenviado sem ele).
                if case .texto(let enc) = obj["encrypted_content"], !enc.isEmpty {
                    if obj["summary"] == nil {
                        obj["summary"] = .lista([])
                    }
                    passosBrutos.append(.objeto(obj))
                }

            case "message":
                passosBrutos.append(.objeto(obj))
                var partes: [String] = []
                if case .lista(let blocos) = obj["content"] {
                    for bloco in blocos {
                        if case .objeto(let b) = bloco,
                           case .texto(let tipoBloco) = b["type"],
                           (tipoBloco == "output_text" || tipoBloco == "text"),
                           case .texto(let t) = b["text"] {
                            partes.append(t)
                        }
                    }
                } else if case .texto(let t) = obj["text"] {
                    partes.append(t)
                }
                if !partes.isEmpty {
                    trechosDeTexto.append(partes.joined())
                }

            case "function_call":
                passosBrutos.append(.objeto(obj))
                let callId: String
                if case .texto(let cid) = obj["call_id"], !cid.isEmpty {
                    callId = cid
                } else if case .texto(let id) = obj["id"], !id.isEmpty {
                    callId = id
                } else {
                    callId = "call_\(indice + 1)"
                }
                let nome: String = if case .texto(let n) = obj["name"] { n } else { "" }
                let argumentosBrutos = obj["arguments"] ?? .objeto(ObjetoJSON())
                let argumentos: JSONValor
                if case .texto(let argsTexto) = argumentosBrutos {
                    let aparado = argsTexto.trimmingCharacters(in: .whitespacesAndNewlines)
                    if aparado.isEmpty {
                        argumentos = .objeto(ObjetoJSON())
                    } else if let argsJSON = try? LeitorJSON.ler(aparado), case .objeto = argsJSON {
                        argumentos = argsJSON
                    } else {
                        chamadaMalformada = true
                        argumentos = .objeto(ObjetoJSON())
                    }
                } else {
                    argumentos = argumentosBrutos
                }
                chamadas.append(ChamadaDeFuncao(id: callId, nome: nome, argumentos: argumentos))

            default:
                passosBrutos.append(.objeto(obj))
            }
        }

        if trechosDeTexto.isEmpty, case .texto(let outputText) = raiz["output_text"], !outputText.isEmpty {
            trechosDeTexto.append(outputText)
        }

        let status: String? = if case .texto(let s) = raiz["status"], !s.isEmpty { s } else { nil }
        let incompleteReason: String? = {
            if case .objeto(let det) = raiz["incomplete_details"], case .texto(let r) = det["reason"], !r.isEmpty {
                return r
            }
            return nil
        }()
        let motivoErro: String? = Self.extrairMotivoDeErro(raiz, chave: chave)

        let motivoDeBloqueio: String? = {
            if status == "failed", let motivoErro { return motivoErro }
            if let motivoErro { return motivoErro }
            return nil
        }()

        let motivoDeFim: String? = {
            if let r = incompleteReason { return SanitizadorDeChave.sanitizar(r, chave: chave) }
            if let r = motivoErro { return r }
            if let s = status, s != "completed", s != "requires_action" { return s }
            return nil
        }()

        if TurnoDoModelo.ehMotivoMalformado(motivoDeFim) || TurnoDoModelo.ehMotivoMalformado(motivoDeBloqueio) {
            chamadaMalformada = true
        }

        return TurnoDoModelo(
            idDaInteracao: idDaResposta,
            passosBrutos: passosBrutos,
            chamadas: chamadas,
            texto: trechosDeTexto.joined(separator: "\n"),
            motivoDeFim: motivoDeFim,
            motivoDeBloqueio: motivoDeBloqueio,
            uso: raiz["usage"],
            chamadaMalformada: chamadaMalformada
        )
    }

    private static func extrairMotivoDeErro(_ raiz: ObjetoJSON, chave: String) -> String? {
        guard case .objeto(let err) = raiz["error"] else { return nil }
        if case .texto(let code) = err["code"], !code.isEmpty {
            return SanitizadorDeChave.sanitizar(code, chave: chave)
        }
        if case .texto(let msg) = err["message"], !msg.isEmpty {
            return SanitizadorDeChave.sanitizar(msg, chave: chave)
        }
        return nil
    }
}

/// Construtores de itens de entrada da Meta Responses API (`input`).
public extension JSONValor {
    /// Mensagem do usuário no formato da Responses API.
    static func entradaUsuarioMeta(texto: String) -> JSONValor {
        .objeto(ObjetoJSON([
            ("role", .texto("user")),
            ("content", .lista([
                .objeto(ObjetoJSON([
                    ("type", .texto("input_text")),
                    ("text", .texto(texto)),
                ])),
            ])),
        ]))
    }

    /// Resultado de ferramenta pareado pelo `call_id` correspondente na Responses API.
    static func resultadoFuncaoMeta(callId: String, texto: String) -> JSONValor {
        .objeto(ObjetoJSON([
            ("type", .texto("function_call_output")),
            ("call_id", .texto(callId)),
            ("output", .texto(texto)),
        ]))
    }
}

private final class CaixaDeTarefaURLMeta: @unchecked Sendable {
    private let trava = NSLock()
    private var tarefa: URLSessionDataTask?
    private var continuacao: CheckedContinuation<(Data, URLResponse), Error>?
    private var cancelada = false

    func iniciar(
        continuacao novaContinuacao: CheckedContinuation<(Data, URLResponse), Error>,
        tarefa novaTarefa: URLSessionDataTask
    ) -> Bool {
        trava.lock()
        if cancelada {
            trava.unlock()
            novaContinuacao.resume(throwing: CancellationError())
            return false
        }
        continuacao = novaContinuacao
        tarefa = novaTarefa
        trava.unlock()
        return true
    }

    func concluir(com resultado: Result<(Data, URLResponse), Error>) {
        trava.lock()
        let cont = continuacao
        continuacao = nil
        tarefa = nil
        trava.unlock()
        cont?.resume(with: resultado)
    }

    func cancelar() {
        trava.lock()
        cancelada = true
        let atualTarefa = tarefa
        let cont = continuacao
        tarefa = nil
        continuacao = nil
        trava.unlock()

        atualTarefa?.cancel()
        cont?.resume(throwing: CancellationError())
    }
}
