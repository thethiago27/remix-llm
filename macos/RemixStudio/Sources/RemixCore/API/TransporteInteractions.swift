import Foundation

// Tarefa 11.1 — Transporte REST direto pela Gemini Interactions API (`v1beta/interactions`).
//
// Conferência na documentação oficial da Interactions API (verificada em 28/11/2026):
// 1. `system_instruction`: string de topo no corpo JSON (`"system_instruction": "..."`), e não o objeto
//    `systemInstruction.parts` do `generateContent`. Assim como `tools` e `generation_config`, tem escopo por
//    interação (não é herdado automaticamente por `previous_interaction_id`) e por isso é reenviado em toda
//    requisição.
//    Fontes:
//    - https://aistudio.google.com/docs/interactions
//    - https://ai.google.dev/api/interactions-api
//    - https://aistudio.google.com/docs/migrate-to-interactions
//
// 2. Equivalente ao modo `AUTO` de function calling: no `generateContent` era `toolConfig.functionCallingConfig.mode = "AUTO"`.
//    Na Interactions API, o modo automático (`"auto"`) já é o padrão quando `tools` é declarado; quando é preciso
//    restringir ou forçar ferramentas, usa-se `tool_choice` (`"auto"`, `"any"`, `"none"`, `"validated"` ou
//    `{"allowed_tools": {"mode": "auto"|"any"|"none", "tools": [...]}}`).
//    Fontes:
//    - https://aistudio.google.com/docs/function-calling
//    - https://ai.google.dev/api/interactions-api
//    - https://aistudio.google.com/docs/migrate-to-interactions
//
// 3. Representação de `MALFORMED_FUNCTION_CALL` (chamada de função malformada): no `generateContent` chegava em
//    `candidates[0].finishReason == "MALFORMED_FUNCTION_CALL"`. Na Interactions API, erros estruturais de geração
//    ou chamadas de função malformadas podem vir em `finish_reason`, `incomplete_details.reason`, `error.code`,
//    `errors[].code` ou no `finish_reason` de um passo com valor `"malformed_function_call"` / `"MALFORMED_FUNCTION_CALL"`,
//    frequentemente com `status` `"incomplete"` ou `"failed"`. O parser reconhece todas essas variantes em
//    `TurnoDoModelo.chamadaMalformada`.
//    Fontes:
//    - https://aistudio.google.com/docs/interactions
//    - https://aistudio.google.com/docs/function-calling
//    - https://aistudio.google.com/docs/migrate-to-interactions
//
// 4. Passos de pensamento e assinaturas (`thought` com `signature`): na Interactions API, os passos de resposta
//    (`steps` ou `outputs` em versões preview) trazem blocos `{"type": "thought", "signature": "...", ...}` que
//    precisam voltar intactos em `input` quando `store=false`.
//    Fonte:
//    - https://aistudio.google.com/docs/thought-signatures
//
// 5. Política de privacidade e exclusão (Reqs 24, 53.1–53.3): apenas HTTPS para `generativelanguage.googleapis.com`
//    (sem Vertex AI), `URLSession` efêmera (uma só para o processo, sem cache, cookies nem credenciais), timeout de 300 s, chave
//    apenas no cabeçalho `x-goog-api-key`, `store=false` por padrão e exclusão via `DELETE /v1beta/interactions/{id}`.
//
// A execução HTTP (novas tentativas, cancelamento, log sem a chave) é a do `ClienteHTTPDeLLM`, comum aos provedores; aqui ficam as rotas,
// o dialeto HTTP do Gemini e o `TradutorInteractions`, que monta o corpo e interpreta a resposta.

public struct TransporteInteractions: TransporteGemini, VerificadorDeChave, ContadorDeTokens, ApagadorDeInteracoes {
    public typealias Espera = ClienteHTTPDeLLM<ProvedorGemini>.Espera
    public typealias RegistradorDeLog = ClienteHTTPDeLLM<ProvedorGemini>.RegistradorDeLog

    public static let urlBasePadrao = URL(string: "https://generativelanguage.googleapis.com")!
    public static let timeoutPadrao: TimeInterval = 300
    /// A sessão de todos os transportes criados sem `sessao`. Os planejadores e Ajustes criam um transporte por job ou por ação, e uma
    /// sessão nova em cada um ficava viva até o fim do processo. Esta nunca é invalidada. Sem cache, `testarChave` não pode receber o
    /// `GET /v1beta/models` de uma chave anterior.
    public static let sessaoPadrao = URLSession.efemeraSemEstado()

    public let tipo: TipoDeTransporte = .interactions
    public let urlBase: URL
    public let rotaDoTesteDaChave = "GET /v1beta/models"
    public let tradutor = TradutorInteractions()
    private let cliente: ClienteHTTPDeLLM<ProvedorGemini>

    public var sessao: URLSession { cliente.sessao }
    public var timeout: TimeInterval { cliente.timeout }
    public var maxNovasTentativas: Int { cliente.politica.maximo }

    public init(
        sessao: URLSession = TransporteInteractions.sessaoPadrao,
        urlBase: URL = TransporteInteractions.urlBasePadrao,
        timeout: TimeInterval = TransporteInteractions.timeoutPadrao,
        maxNovasTentativas: Int = 3,
        esperar: @escaping Espera = { duracao in try await Task.sleep(for: duracao) },
        aoRegistrarLog: RegistradorDeLog? = nil
    ) {
        self.urlBase = urlBase
        self.cliente = ClienteHTTPDeLLM(sessao: sessao, timeout: timeout, politica: PoliticaDeNovasTentativas(maximo: maxNovasTentativas),
                                        esperar: esperar, aoRegistrarLog: aoRegistrarLog)
    }

    // MARK: - Envio principal (`POST /v1beta/interactions`)

    public func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo {
        let chave = try cliente.chaveLimpa(chave)
        let url = urlBase.appendingPathComponent("v1beta/interactions")
        let dados = try await cliente.executar(cliente.requisicao("POST", url, corpo: tradutor.montarCorpo(requisicao), chave: chave), chave: chave)
        return try tradutor.interpretarResposta(dados, chave: chave)
    }

    // MARK: - Helpers auxiliares (`GET /v1beta/models`, `countTokens` e `DELETE /v1beta/interactions/{id}`)

    /// Valida a chave consultando `GET /v1beta/models` com `x-goog-api-key`.
    public func testarChave(_ chave: String) async throws {
        let chave = try cliente.chaveLimpa(chave)
        _ = try await cliente.executar(cliente.requisicao("GET", urlBase.appendingPathComponent("v1beta/models"), chave: chave), chave: chave)
    }

    /// Conta os tokens de um texto no modelo (`POST /v1beta/models/{modelo}:countTokens`): o teste opcional do catálogo de skills (tarefa 40.5,
    /// atrás de `REMIX_TESTE_GEMINI=1`) mede com a API o que os testes offline estimam por caracteres.
    public func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int {
        let chave = try cliente.chaveLimpa(chave)
        guard !modelo.isEmpty, modelo.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-._".unicodeScalars.contains($0) }),
              let url = URL(string: urlBase.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1beta/models/\(modelo):countTokens") else {
            throw ErroGemini.http(status: 400, mensagem: "Identificador de modelo inválido.")
        }
        let corpo: JSONValor = ["contents": [["parts": [["text": .texto(texto)]]]]]
        let dados = try await cliente.executar(cliente.requisicao("POST", url, corpo: corpo, chave: chave), chave: chave)
        guard case .objeto(let raiz)? = try? LeitorJSON.ler(String(decoding: dados, as: UTF8.self)), case .inteiro(let total)? = raiz["totalTokens"] else {
            throw ErroGemini.rede("Resposta sem totalTokens no countTokens.")
        }
        return Int(total)
    }

    /// Apaga uma interação armazenada no servidor (`DELETE /v1beta/interactions/{id}`).
    public func apagarInteracao(id: String, chave: String) async throws {
        let chave = try cliente.chaveLimpa(chave)
        let idLimpo = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idLimpo.isEmpty, !idLimpo.contains("/"), !idLimpo.contains("..") else {
            throw ErroGemini.http(status: 400, mensagem: "Identificador de interação inválido.")
        }
        let url = urlBase.appendingPathComponent("v1beta/interactions").appendingPathComponent(idLimpo)
        _ = try await cliente.executar(cliente.requisicao("DELETE", url, chave: chave), chave: chave)
    }

    // MARK: - Tradução (o corpo e a resposta são do `TradutorInteractions`)

    public func montarCorpo(_ requisicao: RequisicaoAoModelo) -> JSONValor { tradutor.montarCorpo(requisicao) }

    public func interpretarResposta(_ dados: Data, chave: String) throws -> TurnoDoModelo { try tradutor.interpretarResposta(dados, chave: chave) }
}

// MARK: - Dialeto HTTP do Gemini

extension ProvedorGemini: DialetoHTTP {
    public static func autenticar(_ requisicao: inout URLRequest, chave: String) {
        requisicao.setValue(chave, forHTTPHeaderField: "x-goog-api-key")
    }

    public static func mensagem(doErro erro: ObjetoJSON) -> String? {
        if case .texto(let msg) = erro["message"], !msg.isEmpty { msg } else { nil }
    }

    /// `details[].retryDelay` (o `RetryInfo` do Google), depois `retryDelay` no próprio erro.
    public static func atrasoPedido(noErro erro: ObjetoJSON) -> Double? {
        if case .lista(let detalhes) = erro["details"] {
            for item in detalhes {
                guard case .objeto(let det) = item else { continue }
                if let valorDelay = det["retryDelay"], let segs = interpretarDuracao(valorDelay) {
                    return segs
                }
            }
        }
        return erro["retryDelay"].flatMap(interpretarDuracao)
    }

    /// Interpreta `retryDelay` no formato Protobuf Duration (`"3s"`, `"1.5s"`, `"500ms"` ou `{"seconds": 3, "nanos": 500000000}`).
    static func interpretarDuracao(_ valor: JSONValor) -> Double? {
        switch valor {
        case .inteiro(let i) where i >= 0:
            return Double(i)
        case .real(let x) where x.isFinite && x >= 0:
            return x
        case .texto(let s):
            let limpo = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if limpo.hasSuffix("ms"), let ms = Double(limpo.dropLast(2)), ms.isFinite, ms >= 0 {
                return ms / 1000.0
            }
            if limpo.hasSuffix("s"), let seg = Double(limpo.dropLast()), seg.isFinite, seg >= 0 {
                return seg
            }
            if let seg = Double(limpo), seg.isFinite, seg >= 0 {
                return seg
            }
            return nil
        case .objeto(let obj):
            var total = 0.0
            var encontrou = false
            if let s = obj["seconds"] {
                switch s {
                case .inteiro(let i): total += Double(i); encontrou = true
                case .real(let x): total += x; encontrou = true
                case .texto(let t): if let v = Double(t) { total += v; encontrou = true }
                default: break
                }
            }
            if let n = obj["nanos"] {
                switch n {
                case .inteiro(let i): total += Double(i) / 1_000_000_000.0; encontrou = true
                case .real(let x): total += x / 1_000_000_000.0; encontrou = true
                default: break
                }
            }
            return encontrou && total.isFinite && total >= 0 ? total : nil
        default:
            return nil
        }
    }
}

// MARK: - Corpo e resposta da Interactions API

/// Traduz a `RequisicaoAoModelo` para o corpo de `POST /v1beta/interactions` e a resposta para o `TurnoDoModelo`. Puro: não faz rede.
public struct TradutorInteractions: Sendable {
    public init() {}

    public func montarCorpo(_ requisicao: RequisicaoAoModelo) -> JSONValor {
        var corpo = ObjetoJSON()
        corpo["model"] = .texto(requisicao.modelo)
        corpo["store"] = .booleano(requisicao.guardarNoServidor)

        if requisicao.guardarNoServidor,
           let anterior = requisicao.interacaoAnterior,
           !anterior.isEmpty {
            corpo["previous_interaction_id"] = .texto(anterior)
        }

        // `system_instruction`, `generation_config` e `tools` são reenviados em toda requisição (escopo por interação).
        corpo["system_instruction"] = .texto(requisicao.instrucaoDeSistema)

        var geracao = ObjetoJSON()
        if let nivel = requisicao.nivel {
            geracao["thinking_level"] = .texto(nivel.rawValue)
        }
        corpo["generation_config"] = .objeto(geracao)

        if !requisicao.ferramentas.isEmpty {
            corpo["tools"] = .lista(requisicao.ferramentas.map(serializarFerramenta))
        }

        corpo["input"] = .lista(requisicao.entradas)
        return .objeto(corpo)
    }

    private func serializarFerramenta(_ ferramenta: DeclaracaoDeFerramenta) -> JSONValor {
        var obj = ObjetoJSON([
            ("type", .texto("function")),
            ("name", .texto(ferramenta.nome)),
            ("description", .texto(ferramenta.descricao)),
        ])
        if let parametros = ferramenta.parametros {
            obj["parameters"] = parametros
        }
        return .objeto(obj)
    }

    // MARK: - Interpretação da resposta da Interactions API

    public func interpretarResposta(_ dados: Data, chave: String) throws -> TurnoDoModelo {
        let textoBruto = String(decoding: dados, as: UTF8.self)
        let json: JSONValor
        do {
            json = try LeitorJSON.ler(textoBruto)
        } catch {
            let msg = SanitizadorDeChave.sanitizar("JSON inválido na resposta da Interactions API: \(error)", chave: chave)
            throw ErroGemini.rede(msg)
        }

        guard case .objeto(let raiz) = json else {
            throw ErroGemini.rede("Resposta inesperada da Interactions API (não é um objeto JSON).")
        }

        let idDaInteracao: String? = if case .texto(let id) = raiz["id"], !id.isEmpty { id } else { nil }

        // Passos brutos: aceita `steps` (formato GA) e `outputs` (preview / compatibilidade), preservando intactos.
        let passosBrutos: [JSONValor]
        if case .lista(let steps) = raiz["steps"] {
            passosBrutos = steps
        } else if case .lista(let outputs) = raiz["outputs"] {
            passosBrutos = outputs
        } else {
            passosBrutos = []
        }

        var chamadas: [ChamadaDeFuncao] = []
        var trechosDeTexto: [String] = []
        var motivoDeFimDoPasso: String? = nil
        var chamadaMalformada = false

        for (indice, passo) in passosBrutos.enumerated() {
            guard case .objeto(let obj) = passo else { continue }
            if case .texto(let fr) = obj["finish_reason"], !fr.isEmpty {
                motivoDeFimDoPasso = fr
                if TurnoDoModelo.ehMotivoMalformado(fr) {
                    chamadaMalformada = true
                }
            }
            let tipoPasso: String
            if case .texto(let t) = obj["type"] {
                tipoPasso = t
            } else {
                tipoPasso = ""
            }

            switch tipoPasso {
            case "function_call":
                let idChamada: String
                if case .texto(let id) = obj["id"], !id.isEmpty {
                    idChamada = id
                } else if case .texto(let cid) = obj["call_id"], !cid.isEmpty {
                    idChamada = cid
                } else {
                    idChamada = "call_\(indice + 1)"
                }
                let nome = (obj["name"]).flatMap { if case .texto(let n) = $0 { n } else { nil } } ?? ""
                let argumentosBrutos = obj["arguments"] ?? obj["args"] ?? .objeto(ObjetoJSON())
                let argumentos: JSONValor
                if case .texto(let argsTexto) = argumentosBrutos,
                   let argsJSON = try? LeitorJSON.ler(argsTexto),
                   case .objeto = argsJSON {
                    argumentos = argsJSON
                } else {
                    argumentos = argumentosBrutos
                }
                chamadas.append(ChamadaDeFuncao(id: idChamada, nome: nome, argumentos: argumentos))

            case "model_output":
                var partes: [String] = []
                if case .lista(let blocos) = obj["content"] {
                    for bloco in blocos {
                        if case .objeto(let b) = bloco,
                           case .texto(let tipoBloco) = b["type"], tipoBloco == "text",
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

            case "text":
                if case .texto(let t) = obj["text"] {
                    trechosDeTexto.append(t)
                }

            case "thought":
                // Passos de pensamento permanecem em `passosBrutos` (com `signature`), mas não compõem o texto final.
                break

            default:
                break
            }
        }

        if trechosDeTexto.isEmpty, case .texto(let outputText) = raiz["output_text"], !outputText.isEmpty {
            trechosDeTexto.append(outputText)
        }

        let status: String? = if case .texto(let s) = raiz["status"], !s.isEmpty { s } else { nil }
        let finishReasonTopo: String? = if case .texto(let fr) = raiz["finish_reason"], !fr.isEmpty { fr } else { nil }
        let incompleteReason: String? = {
            if case .objeto(let det) = raiz["incomplete_details"], case .texto(let r) = det["reason"], !r.isEmpty {
                return r
            }
            return nil
        }()

        let motivoErro: String? = Self.extrairMotivoDeErro(raiz, chave: chave)
        let motivoDeBloqueio: String? = {
            if case .texto(let br) = raiz["block_reason"], !br.isEmpty {
                return SanitizadorDeChave.sanitizar(br, chave: chave)
            }
            if case .objeto(let pf) = raiz["prompt_feedback"], case .texto(let br) = pf["block_reason"], !br.isEmpty {
                return SanitizadorDeChave.sanitizar(br, chave: chave)
            }
            if status == "failed", let motivoErro {
                return motivoErro
            }
            if let motivoErro, Self.ehMotivoDeBloqueio(motivoErro) {
                return motivoErro
            }
            return nil
        }()

        let motivoDeFim: String? = {
            if let r = finishReasonTopo { return SanitizadorDeChave.sanitizar(r, chave: chave) }
            if let r = incompleteReason { return SanitizadorDeChave.sanitizar(r, chave: chave) }
            if let r = motivoDeFimDoPasso { return SanitizadorDeChave.sanitizar(r, chave: chave) }
            if let r = motivoErro { return r }
            if let s = status, s != "completed", s != "requires_action" { return s }
            return nil
        }()

        if TurnoDoModelo.ehMotivoMalformado(motivoDeFim)
            || TurnoDoModelo.ehMotivoMalformado(motivoDeBloqueio)
            || TurnoDoModelo.ehMotivoMalformado(motivoErro) {
            chamadaMalformada = true
        }

        return TurnoDoModelo(
            idDaInteracao: idDaInteracao,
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
        if case .objeto(let err) = raiz["error"] {
            if case .texto(let code) = err["code"], !code.isEmpty {
                return SanitizadorDeChave.sanitizar(code, chave: chave)
            }
            if case .texto(let msg) = err["message"], !msg.isEmpty {
                return SanitizadorDeChave.sanitizar(msg, chave: chave)
            }
        }
        if case .lista(let lista) = raiz["errors"], let primeiro = lista.first, case .objeto(let err) = primeiro {
            if case .texto(let code) = err["code"], !code.isEmpty {
                return SanitizadorDeChave.sanitizar(code, chave: chave)
            }
            if case .texto(let msg) = err["message"], !msg.isEmpty {
                return SanitizadorDeChave.sanitizar(msg, chave: chave)
            }
        }
        return nil
    }

    private static func ehMotivoDeBloqueio(_ codigo: String) -> Bool {
        let lower = codigo.lowercased()
        return lower == "safety" || lower == "jailbreak" || lower == "prohibited_content" || lower == "blocklist"
    }
}
