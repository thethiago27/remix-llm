import Foundation

// Tarefa 11.5 — Planejador Gemini clássico (Algoritmo 5, Função 7, Componente 4 e 5, Reqs 21.3–21.4, 25.1–25.8).
// Usa o `TransporteGemini` (Interactions API por padrão), com os prompts, os nomes, as descrições e as respostas das ferramentas e os
// limites de orçamento de `Recursos/Prompts/`.

/// Eventos estruturados de log emitidos pelo `PlanejadorGemini`, sempre sanitizados para nunca expor a chave.
public enum EventoDoPlanejadorGemini: Sendable, Equatable {
    case chamadaDoModelo(numero: Int, modelo: String, nivel: NivelDeRaciocinio?, guardarNoServidor: Bool)
    case respostaDoModelo(numero: Int, idDaInteracao: String?, chamadas: Int, uso: JSONValor?, motivoDeFim: String?)
    case chamadaMalformada(numero: Int, motivo: String?)
    case chamadaDeFerramenta(numero: Int, nome: String, aceita: Bool, erros: [String], avisos: [String])
    case erroDaAPI(mensagem: String)

    public var descricaoFormatada: String {
        switch self {
        case .chamadaDoModelo(let numero, let modelo, let nivel, let guardar):
            let nivelTxt = nivel.map { " [thinking=\($0.rawValue)]" } ?? ""
            let modo = guardar ? "store=true" : "store=false"
            return "Gemini chamada \(numero): \(modelo)\(nivelTxt) (\(modo))"
        case .respostaDoModelo(let numero, let id, let chamadas, let uso, let motivo):
            var partes = ["Gemini resposta \(numero): \(chamadas) chamada(s) de ferramenta"]
            if let id, !id.isEmpty { partes.append("id=\(id)") }
            if let motivo, !motivo.isEmpty { partes.append("fim=\(motivo)") }
            if let uso { partes.append("tokens=\(EscritorJSON.escrever(uso, indentacao: nil))") }
            return partes.joined(separator: ", ")
        case .chamadaMalformada(let numero, let motivo):
            return "Gemini chamada \(numero): chamada de função malformada (\(motivo ?? "desconhecido")); enviando lembrete."
        case .chamadaDeFerramenta(let numero, let nome, let aceita, let erros, let avisos):
            var texto = "Ferramenta \(numero) (\(nome)): \(aceita ? "OK" : "ERRO")"
            if !erros.isEmpty { texto += " — erros: \(erros.joined(separator: "; "))" }
            if !avisos.isEmpty { texto += " — avisos: \(avisos.joined(separator: "; "))" }
            return texto
        case .erroDaAPI(let mensagem):
            return "Erro na API do Gemini: \(mensagem)"
        }
    }
}

/// Gerencia as entradas da sessão do planejador nos modos `store=false` (histórico no cliente) e `store=true` (estado no servidor).
public struct HistoricoDaSessao: Sendable, Equatable {
    public let guardarNoServidor: Bool
    public private(set) var ultimaInteracao: String?
    /// IDs das interações gravadas no servidor (quando `store=true`), para exclusão posterior via `apagarInteracao`.
    public private(set) var idsDasInteracoes: [String] = []
    /// Com store=true só ficam as entradas pendentes. No modo local preserva também os passos do modelo.
    private var entradas: [JSONValor] = []

    public init(guardarNoServidor: Bool = false) {
        self.guardarNoServidor = guardarNoServidor
    }

    public mutating func anexarEntrada(_ entrada: JSONValor) {
        entradas.append(entrada)
    }

    public func entradasParaEnviar() -> [JSONValor] {
        entradas
    }

    /// Tira os blocos de áudio dos resultados de função guardados (Error Scenario 19, só no planejador v2): o resultado volta só em texto.
    public mutating func removerAudio() {
        entradas = entradas.map { $0.semAudio() }
    }

    /// `previous_interaction_id` para a próxima requisição (apenas com `store=true`).
    public var interacaoAnteriorParaEnviar: String? {
        guardarNoServidor ? ultimaInteracao : nil
    }

    public mutating func registrarTurno(_ turno: TurnoDoModelo) {
        if let id = turno.idDaInteracao, !id.isEmpty {
            ultimaInteracao = id
            if guardarNoServidor {
                idsDasInteracoes.append(id)
            }
        }
        if guardarNoServidor {
            entradas.removeAll()
        } else {
            // Passos brutos preservados sem alteração: `thought` (com `signature`), `function_call`, `model_output`, etc.
            entradas.append(contentsOf: turno.passosBrutos)
        }
    }
}

/// Resultado detalhado de uma sessão do planejador clássico (inclui os IDs armazenados quando `store=true`).
public struct ResultadoDaSessaoGemini: Sendable, Equatable {
    public let plano: JSONValor
    public let idsDasInteracoes: [String]
    public let chamadasDoModelo: Int
    public let chamadasDeFerramenta: Int
}

public struct PlanejadorGemini: PlanejadorRevisor {
    public typealias ObservadorDeEventos = @Sendable (EventoDoPlanejadorGemini) -> Void
    public typealias RegistradorDeLog = @Sendable (String) -> Void

    public static let limiteDeModeloPadrao = 8
    public static let limiteDeFerramentasPadrao = 12

    public static let lembreteDeChamada =
        "A chamada de função anterior veio malformada. Chame `registrar_plano(plano_json=...)` passando o plano completo como uma string JSON válida."

    /// O planejador clássico compartilha as sugestões de arranjo com o v2.
    public static let ferramentasClassicas: [DeclaracaoDeFerramenta] = [
        DeclaracaoDeFerramenta(
            nome: "obter_schema_plano",
            descricao: Prompts.descricaoDeObterSchemaPlano,
            parametros: nil
        ),
        FerramentasV2.declaracaoDeVariacoes,
        DeclaracaoDeFerramenta(
            nome: "registrar_plano",
            descricao: Prompts.descricaoDeRegistrarPlano,
            parametros: .objeto(ObjetoJSON([
                ("type", .texto("object")),
                ("properties", .objeto(ObjetoJSON([
                    ("plano_json", .objeto(ObjetoJSON([
                        ("type", .texto("string")),
                        ("description", .texto("String JSON representando o objeto completo do plano de remix.")),
                    ]))),
                ]))),
                ("required", .lista([.texto("plano_json")])),
            ]))
        ),
    ]

    public let modelo: ModeloGemini
    public let nivel: NivelDeRaciocinio?
    public let transporte: any TransporteGemini
    public let cofre: any CofreDeChaves
    public let guardarNoServidor: Bool
    public let limiteDeModelo: Int
    public let limiteDeFerramentas: Int
    private let aoRegistrarEvento: ObservadorDeEventos?
    private let aoRegistrarLog: RegistradorDeLog?

    /// Cria um planejador clássico validando o modelo e o nível de raciocínio antes de enviar qualquer requisição.
    /// Quando `modelo` é `nil`, usa `gemini-4-hydrogen`; quando `nivel` é `nil` ("Padrão do modelo"), envia `modelo.nivelPadrao`.
    public init(
        modelo: String? = nil,
        nivel: NivelDeRaciocinio? = nil,
        transporte: any TransporteGemini = TransporteInteractions(),
        cofre: any CofreDeChaves = CofreDeChavesKeychain(),
        guardarNoServidor: Bool = false,
        limiteDeModelo: Int = PlanejadorGemini.limiteDeModeloPadrao,
        limiteDeFerramentas: Int = PlanejadorGemini.limiteDeFerramentasPadrao,
        aoRegistrarEvento: ObservadorDeEventos? = nil,
        aoRegistrarLog: RegistradorDeLog? = nil
    ) throws {
        let resolvido = try CatalogoGemini.resolver(modelo)
        let nivelEfetivo = try CatalogoGemini.nivelParaEnviar(solicitado: nivel, para: resolvido)
        self.modelo = resolvido
        self.nivel = nivelEfetivo
        self.transporte = transporte
        self.cofre = cofre
        self.guardarNoServidor = guardarNoServidor
        self.limiteDeModelo = max(1, limiteDeModelo)
        self.limiteDeFerramentas = max(0, limiteDeFerramentas)
        self.aoRegistrarEvento = aoRegistrarEvento
        self.aoRegistrarLog = aoRegistrarLog
    }

    public var rotuloDoModelo: String {
        if let nivel { return "\(modelo.id) [thinking=\(nivel.rawValue)]" }
        return modelo.id
    }

    // MARK: - PlanejadorRevisor (Função 7)

    public func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor {
        let prompt = Prompts.planejar(analise: analise, pedido: pedido, stems: stems)
        return try await executarSessaoDetalhada(analise: analise, prompt: prompt, stems: stems).plano
    }

    public func revisar(
        _ analise: Analise,
        pedido: String,
        planoAtual: JSONValor,
        relatorio: JSONValor,
        stems: Set<String>?
    ) async throws -> JSONValor {
        let prompt = Prompts.revisar(analise: analise, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio, stems: stems)
        return try await executarSessaoDetalhada(analise: analise, prompt: prompt, stems: stems).plano
    }

    // MARK: - Algoritmo 5: loop de ferramentas do planejador clássico

    public func executarSessaoDetalhada(
        analise: Analise,
        prompt: String,
        stems: Set<String>?
    ) async throws -> ResultadoDaSessaoGemini {
        let chave = try cofre.chaveGemini()
        let schema = schemaParaAnalise(analise, stems: stems)
        var historico = HistoricoDaSessao(guardarNoServidor: guardarNoServidor)
        historico.anexarEntrada(.entradaDoUsuario(texto: prompt))

        var estado = EstadoDaSessao()
        var chamadasDoModelo = 0
        var chamadasDeFerramenta = 0
        var textoFinal = ""

        laco: while chamadasDoModelo < limiteDeModelo {
            try Task.checkCancellation()
            let numeroDaChamada = chamadasDoModelo + 1
            emitir(
                .chamadaDoModelo(
                    numero: numeroDaChamada,
                    modelo: modelo.id,
                    nivel: nivel,
                    guardarNoServidor: historico.guardarNoServidor
                ),
                chave: chave
            )

            let requisicao = RequisicaoAoModelo(
                modelo: modelo.id,
                instrucaoDeSistema: Prompts.instrucoesDoAgente,
                ferramentas: Self.ferramentasClassicas,
                nivel: nivel,
                entradas: historico.entradasParaEnviar(),
                guardarNoServidor: historico.guardarNoServidor,
                interacaoAnterior: historico.interacaoAnteriorParaEnviar
            )

            let turno: TurnoDoModelo
            do {
                turno = try await transporte.enviar(requisicao, chave: chave)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as ErroGemini {
                let limpo = erro.sanitizado(chave: chave)
                emitir(.erroDaAPI(mensagem: limpo.errorDescription ?? String(describing: limpo)), chave: chave)
                throw limpo
            } catch {
                let msg = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                emitir(.erroDaAPI(mensagem: msg), chave: chave)
                throw ErroGemini.rede(msg)
            }

            chamadasDoModelo += 1
            historico.registrarTurno(turno)

            emitir(
                .respostaDoModelo(
                    numero: chamadasDoModelo,
                    idDaInteracao: turno.idDaInteracao,
                    chamadas: turno.chamadas.count,
                    uso: turno.uso,
                    motivoDeFim: turno.motivoDeFim ?? turno.motivoDeBloqueio
                ),
                chave: chave
            )

            if turno.chamadaMalformada {
                emitir(.chamadaMalformada(numero: chamadasDoModelo, motivo: turno.motivoDeFim ?? turno.motivoDeBloqueio), chave: chave)
                historico.anexarEntrada(.entradaDoUsuario(texto: Self.lembreteDeChamada))
                continue laco
            }

            if (turno.passosBrutos.isEmpty && turno.chamadas.isEmpty && turno.texto.isEmpty)
                || (turno.motivoDeBloqueio != nil && turno.chamadas.isEmpty && turno.texto.isEmpty) {
                let motivo = (turno.motivoDeBloqueio ?? turno.motivoDeFim).map {
                    SanitizadorDeChave.sanitizar($0, chave: chave)
                }
                throw ErroGemini.semCandidato(motivo: motivo)
            }

            if turno.chamadas.isEmpty {
                textoFinal = turno.texto
                break laco
            }

            for chamada in turno.chamadas {
                guard chamadasDeFerramenta < limiteDeFerramentas else { break laco }
                chamadasDeFerramenta += 1
                let exec = executarFerramenta(
                    chamada,
                    schema: schema,
                    analise: analise,
                    stems: stems,
                    estado: &estado
                )
                emitir(
                    .chamadaDeFerramenta(
                        numero: chamadasDeFerramenta,
                        nome: chamada.nome,
                        aceita: exec.aceita,
                        erros: exec.erros,
                        avisos: exec.avisos
                    ),
                    chave: chave
                )
                historico.anexarEntrada(.resultadoDeFuncao(id: chamada.id, nome: chamada.nome, texto: exec.texto))
            }
        }

        if let plano = estado.planoValido {
            return ResultadoDaSessaoGemini(
                plano: plano,
                idsDasInteracoes: historico.idsDasInteracoes,
                chamadasDoModelo: chamadasDoModelo,
                chamadasDeFerramenta: chamadasDeFerramenta
            )
        }

        if let candidato = Self.extrairJSONDoTexto(textoFinal) {
            let resultado = validarPlano(candidato, analise: analise, stems: stems)
            if resultado.ok {
                return ResultadoDaSessaoGemini(
                    plano: candidato,
                    idsDasInteracoes: historico.idsDasInteracoes,
                    chamadasDoModelo: chamadasDoModelo,
                    chamadasDeFerramenta: chamadasDeFerramenta
                )
            }
            estado.ultimosErros = resultado.erros
        }

        let errosFinais = estado.ultimosErros.isEmpty
            ? ["O Gemini encerrou sem registrar um plano válido via registrar_plano."]
            : estado.ultimosErros.map { SanitizadorDeChave.sanitizar($0, chave: chave) }
        throw PlanoInvalido(erros: errosFinais)
    }

    // MARK: - Execução das ferramentas clássicas

    private struct EstadoDaSessao {
        var planoValido: JSONValor? = nil
        var ultimosErros: [String] = []
    }

    private struct ResultadoDeFerramenta {
        let texto: String
        let aceita: Bool
        let erros: [String]
        let avisos: [String]
    }

    private func executarFerramenta(
        _ chamada: ChamadaDeFuncao,
        schema: JSONValor,
        analise: Analise,
        stems: Set<String>?,
        estado: inout EstadoDaSessao
    ) -> ResultadoDeFerramenta {
        switch chamada.nome {
        case "obter_schema_plano":
            return ResultadoDeFerramenta(
                texto: EscritorJSON.escrever(schema),
                aceita: true,
                erros: [],
                avisos: []
            )

        case "sugerir_variacoes":
            let resultado = FerramentasV2.sugerirVariacoes(chamada.argumentos, analise: analise, stems: stems)
            return ResultadoDeFerramenta(texto: resultado.texto, aceita: resultado.aceita,
                                         erros: resultado.aceita ? [] : [resultado.texto], avisos: [])

        case "registrar_plano":
            let valorBruto: JSONValor
            if case .objeto(let args) = chamada.argumentos, let encontrado = args["plano_json"] {
                valorBruto = encontrado
            } else {
                valorBruto = .nulo
            }

            let dados: JSONValor
            if case .texto(let jsonTexto) = valorBruto {
                do {
                    dados = try LeitorJSON.ler(jsonTexto)
                } catch {
                    let msg = "JSON inválido: \(error.motivo) (linha \(error.linha), coluna \(error.coluna))."
                    estado.ultimosErros = [msg]
                    return ResultadoDeFerramenta(
                        texto: "ERRO: JSON malformado — \(msg)",
                        aceita: false,
                        erros: [msg],
                        avisos: []
                    )
                }
            } else {
                // `plano_json` enviado como objeto (ou outro valor JSON) é aceito direto.
                dados = valorBruto
            }

            let resultado = validarPlano(dados, analise: analise, stems: stems)
            if !resultado.ok {
                estado.ultimosErros = resultado.erros
                let texto = "ERROS DE VALIDAÇÃO (corrija todos e chame registrar_plano novamente):\n- "
                    + resultado.erros.joined(separator: "\n- ")
                return ResultadoDeFerramenta(texto: texto, aceita: false, erros: resultado.erros, avisos: resultado.avisos)
            }

            estado.planoValido = dados
            estado.ultimosErros = []
            let avisosTxt = resultado.avisos.isEmpty
                ? ""
                : "\nAvisos (opcionais):\n- " + resultado.avisos.joined(separator: "\n- ")
            return ResultadoDeFerramenta(
                texto: "OK: plano válido registrado com sucesso.\(avisosTxt)",
                aceita: true,
                erros: [],
                avisos: resultado.avisos
            )

        default:
            let msg = "ERRO: ferramenta desconhecida."
            return ResultadoDeFerramenta(texto: msg, aceita: false, erros: [msg], avisos: [])
        }
    }

    // MARK: - Extração de JSON do texto final

    /// Procura blocos ```` ```(?:json)?\s*(\{.*?\})\s*``` ```` (case-sensitive, dot-all, não-guloso) e depois `texto.strip()`,
    /// retornando o primeiro candidato que decodifica como objeto JSON (`dict`).
    public static func extrairJSONDoTexto(_ texto: String) -> JSONValor? {
        guard !texto.isEmpty else { return nil }

        var candidatos: [String] = []
        let ns = texto as NSString
        let intervaloTotal = NSRange(location: 0, length: ns.length)
        for casamento in regexBlocoJSON.matches(in: texto, options: [], range: intervaloTotal) {
            if casamento.numberOfRanges > 1 {
                let intervaloGrupo = casamento.range(at: 1)
                if intervaloGrupo.location != NSNotFound {
                    candidatos.append(ns.substring(with: intervaloGrupo))
                }
            }
        }
        candidatos.append(texto.trimmingCharacters(in: .whitespacesAndNewlines))

        for candidato in candidatos {
            guard let valor = try? LeitorJSON.ler(candidato), case .objeto = valor else {
                continue
            }
            return valor
        }
        return nil
    }

    private static let regexBlocoJSON: NSRegularExpression = {
        do {
            return try NSRegularExpression(
                pattern: #"```(?:json)?\s*(\{.*?\})\s*```"#,
                options: [.dotMatchesLineSeparators]
            )
        } catch {
            preconditionFailure("Regex inválida para extração de JSON: \(error)")
        }
    }()

    // MARK: - Emissão sanitizada de logs e eventos

    private func emitir(_ evento: EventoDoPlanejadorGemini, chave: String) {
        let sanitizado: EventoDoPlanejadorGemini
        switch evento {
        case .chamadaDoModelo:
            sanitizado = evento
        case .respostaDoModelo(let numero, let id, let chamadas, let uso, let motivo):
            sanitizado = .respostaDoModelo(
                numero: numero,
                idDaInteracao: id.map { SanitizadorDeChave.sanitizar($0, chave: chave) },
                chamadas: chamadas,
                uso: uso,
                motivoDeFim: motivo.map { SanitizadorDeChave.sanitizar($0, chave: chave) }
            )
        case .chamadaMalformada(let numero, let motivo):
            sanitizado = .chamadaMalformada(numero: numero, motivo: motivo.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        case .chamadaDeFerramenta(let numero, let nome, let aceita, let erros, let avisos):
            sanitizado = .chamadaDeFerramenta(
                numero: numero,
                nome: SanitizadorDeChave.sanitizar(nome, chave: chave),
                aceita: aceita,
                erros: erros.map { SanitizadorDeChave.sanitizar($0, chave: chave) },
                avisos: avisos.map { SanitizadorDeChave.sanitizar($0, chave: chave) }
            )
        case .erroDaAPI(let mensagem):
            sanitizado = .erroDaAPI(mensagem: SanitizadorDeChave.sanitizar(mensagem, chave: chave))
        }
        aoRegistrarEvento?(sanitizado)
        if let aoRegistrarLog {
            aoRegistrarLog(SanitizadorDeChave.sanitizar(sanitizado.descricaoFormatada, chave: chave))
        }
    }
}
