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
//
// A execução HTTP é a do `ClienteHTTPDeLLM`, comum aos provedores; aqui ficam as rotas, o dialeto HTTP da Meta e o `TradutorResponses`.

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

/// O envio de turnos à Meta. Testar a chave e contar tokens são `VerificadorDeChave` e `ContadorDeTokens`.
public protocol TransporteMeta: Sendable {
    func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo
}

public struct TransporteMetaResponses: TransporteMeta, VerificadorDeChave, ContadorDeTokens {
    public typealias Espera = ClienteHTTPDeLLM<ProvedorMeta>.Espera
    public typealias RegistradorDeLog = ClienteHTTPDeLLM<ProvedorMeta>.RegistradorDeLog

    public static let urlBasePadrao = URL(string: "https://api.meta.ai/v1")!
    public static let timeoutPadrao: TimeInterval = 300
    public static let sessaoPadrao = URLSession.efemeraSemEstado()

    public let urlBase: URL
    public let rotaDoTesteDaChave = "GET /v1/models"
    public let tradutor = TradutorResponses()
    private let cliente: ClienteHTTPDeLLM<ProvedorMeta>

    public var sessao: URLSession { cliente.sessao }
    public var timeout: TimeInterval { cliente.timeout }
    public var maxNovasTentativas: Int { cliente.politica.maximo }

    public init(
        sessao: URLSession = TransporteMetaResponses.sessaoPadrao,
        urlBase: URL = TransporteMetaResponses.urlBasePadrao,
        timeout: TimeInterval = TransporteMetaResponses.timeoutPadrao,
        maxNovasTentativas: Int = 3,
        esperar: @escaping Espera = { duracao in try await Task.sleep(for: duracao) },
        aoRegistrarLog: RegistradorDeLog? = nil
    ) {
        self.urlBase = urlBase
        self.cliente = ClienteHTTPDeLLM(sessao: sessao, timeout: timeout, politica: PoliticaDeNovasTentativas(maximo: maxNovasTentativas),
                                        esperar: esperar, aoRegistrarLog: aoRegistrarLog)
    }

    // MARK: - Envio principal (`POST /v1/responses`)

    public func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo {
        let chave = try cliente.chaveLimpa(chave)
        let url = urlBase.appendingPathComponent("responses")
        let dados = try await cliente.executar(cliente.requisicao("POST", url, corpo: tradutor.montarCorpo(requisicao), chave: chave), chave: chave)
        return try tradutor.interpretarResposta(dados, chave: chave)
    }

    // MARK: - Helpers (`GET /v1/models` e `POST /v1/responses/input_tokens`)

    /// Valida a chave consultando `GET /v1/models` com `Authorization: Bearer`.
    public func testarChave(_ chave: String) async throws {
        let chave = try cliente.chaveLimpa(chave)
        _ = try await cliente.executar(cliente.requisicao("GET", urlBase.appendingPathComponent("models"), chave: chave), chave: chave)
    }

    /// Conta tokens de entrada via `POST /v1/responses/input_tokens`.
    public func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int {
        let chave = try cliente.chaveLimpa(chave)
        let corpo: JSONValor = .objeto(ObjetoJSON([
            ("model", .texto(modelo)),
            ("input", .texto(texto)),
        ]))
        let url = urlBase.appendingPathComponent("responses/input_tokens")
        let dados = try await cliente.executar(cliente.requisicao("POST", url, corpo: corpo, chave: chave), chave: chave)
        guard case .objeto(let raiz)? = try? LeitorJSON.ler(String(decoding: dados, as: UTF8.self)),
              case .inteiro(let total)? = raiz["input_tokens"] else {
            throw ErroMeta.rede("Resposta sem input_tokens em /responses/input_tokens.")
        }
        return Int(total)
    }

    // MARK: - Tradução (o corpo e a resposta são do `TradutorResponses`)

    public func montarCorpo(_ requisicao: RequisicaoMeta) -> JSONValor { tradutor.montarCorpo(requisicao) }

    public func interpretarResposta(_ dados: Data, chave: String) throws -> TurnoDoModelo { try tradutor.interpretarResposta(dados, chave: chave) }
}

// MARK: - Dialeto HTTP da Meta

extension ProvedorMeta: DialetoHTTP {
    public static func autenticar(_ requisicao: inout URLRequest, chave: String) {
        requisicao.setValue("Bearer \(chave)", forHTTPHeaderField: "Authorization")
    }

    /// `[code] message` quando o erro traz o código em texto. O atraso vem só do `Retry-After`.
    public static func mensagem(doErro erro: ObjetoJSON) -> String? {
        guard case .texto(let msg) = erro["message"], !msg.isEmpty else { return nil }
        if case .texto(let code) = erro["code"], !code.isEmpty { return "[\(code)] \(msg)" }
        return msg
    }
}

// MARK: - Corpo e resposta da Responses API

/// Traduz a `RequisicaoMeta` para o corpo de `POST /v1/responses` e a resposta para o `TurnoDoModelo`. Puro: não faz rede.
public struct TradutorResponses: Sendable {
    public init() {}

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
