import Foundation

// Planejador agêntico da Meta Model API (Muse Wonder + Muse Ember) sobre a Responses API em modo stateless com replay
// criptografado de raciocínio (`store: false`, `include: ["reasoning.encrypted_content"]`).
// Reusa a mesma infraestrutura v2 de skills, ferramentas locais, RAG on-device, letra alinhada, orçamento e juiz anti-alucinação.

/// Histórico stateless no formato da Meta Responses API (`input`), preservando itens `reasoning` (criptografados),
/// `message` (incluindo `phase: "commentary"`) e `function_call` / `function_call_output`.
public struct HistoricoMeta: Sendable, Equatable {
    public private(set) var entradas: [JSONValor] = []

    public init() {}

    /// Anexa uma mensagem do usuário garantindo a invariante da Responses API:
    /// um item `reasoning` nunca pode preceder diretamente uma mensagem `user` sem uma `message` ou `function_call` intermediária.
    public mutating func anexarUsuario(_ texto: String) {
        while let ultimo = entradas.last, Self.ehItemDeRaciocinio(ultimo) {
            entradas.removeLast()
        }
        entradas.append(.entradaUsuarioMeta(texto: texto))
    }

    public mutating func anexarResultadoDeFuncao(callId: String, texto: String) {
        entradas.append(.resultadoFuncaoMeta(callId: callId, texto: texto))
    }

    public mutating func registrarTurno(_ turno: TurnoDoModelo) {
        entradas.append(contentsOf: turno.passosBrutos)
    }

    private static func ehItemDeRaciocinio(_ item: JSONValor) -> Bool {
        guard case .objeto(let obj) = item, case .texto(let tipo) = obj["type"] else { return false }
        return tipo == "reasoning"
    }
}

public struct PlanejadorMeta: PlanejadorAgentico {
    public typealias RegistradorDeLog = @Sendable (String) -> Void
    public typealias ObservadorDeProgresso = @Sendable (Double) -> Void

    public static let provedor = "meta"
    public static let transporteNome = "responses"

    public let modeloPrincipal: ModeloMeta
    public let esforcoPrincipal: EsforcoMeta?
    public let modeloRevisao: ModeloMeta
    public let esforcoRevisao: EsforcoMeta?
    public let transporte: any TransporteMeta
    public let cofre: any CofreDeChavesMeta
    public let orcamento: OrcamentoV2
    public let ferramentas: FerramentasV2
    public let construtorDeInstrucoes: ConstrutorDeInstrucoes
    public let juiz: (any JuizDeResposta)?
    public let maxRejeicoesDoJuiz: Int
    private let aoRegistrarLog: RegistradorDeLog?
    private let aoProgredir: ObservadorDeProgresso?

    /// Valida ambos os modelos (principal e revisão) e seus esforços antes de qualquer requisição.
    /// Por padrão: `muse-wonder-1.0` no planejamento principal e `muse-ember-1.1` na revisão pós-verificador.
    public init(
        modeloPrincipal: String? = nil,
        esforcoPrincipal: EsforcoMeta? = .high,
        modeloRevisao: String? = nil,
        esforcoRevisao: EsforcoMeta? = .high,
        transporte: any TransporteMeta = TransporteMetaResponses(),
        cofre: any CofreDeChavesMeta = CofreDeChavesMetaKeychain(),
        orcamento: OrcamentoV2 = .padrao,
        ferramentas: FerramentasV2,
        construtorDeInstrucoes: ConstrutorDeInstrucoes = ConstrutorDeInstrucoes(),
        juiz: (any JuizDeResposta)? = nil,
        maxRejeicoesDoJuiz: Int = 1,
        aoRegistrarLog: RegistradorDeLog? = nil,
        aoProgredir: ObservadorDeProgresso? = nil
    ) throws {
        let principal = try CatalogoMeta.resolver(modeloPrincipal, padrao: CatalogoMeta.modeloPadraoPrincipal)
        let revisao = try CatalogoMeta.resolver(modeloRevisao, padrao: CatalogoMeta.modeloPadraoRevisao)
        self.modeloPrincipal = principal
        self.esforcoPrincipal = try CatalogoMeta.esforcoParaEnviar(solicitado: esforcoPrincipal, para: principal)
        self.modeloRevisao = revisao
        self.esforcoRevisao = try CatalogoMeta.esforcoParaEnviar(solicitado: esforcoRevisao, para: revisao)
        self.transporte = transporte
        self.cofre = cofre
        self.orcamento = orcamento.limitado
        self.ferramentas = ferramentas
        self.construtorDeInstrucoes = construtorDeInstrucoes
        self.juiz = juiz
        self.maxRejeicoesDoJuiz = max(0, maxRejeicoesDoJuiz)
        self.aoRegistrarLog = aoRegistrarLog
        self.aoProgredir = aoProgredir
    }

    // MARK: - PlanejadorAgentico

    public var rotuloDoModelo: String {
        let base = esforcoPrincipal.map { "\(modeloPrincipal.id) [effort=\($0.rawValue)]" } ?? modeloPrincipal.id
        if modeloRevisao.id != modeloPrincipal.id {
            return "\(base) · rev: \(modeloRevisao.id)"
        }
        return base
    }

    public var idDoModelo: String { modeloPrincipal.id }
    public var idDoModeloDaRevisao: String { modeloRevisao.id }
    public var origemDoPlano: OrigemDoPlano { .meta }
    public var transporteGravado: String? { Self.transporteNome }
    public var nomeParaOUsuario: String { "Meta" }

    /// Planejamento principal usando `modeloPrincipal` (padrão: `muse-wonder-1.0`).
    public func planejarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, stems: Set<String>?, flags: Set<FlagDoMotor.ID>,
                           limiares: Limiares) async throws -> ResultadoDoPlanejamentoV2 {
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares)
        let prompt = Prompts.planejarV2(analise: analise, pedido: pedido, stems: stems, flags: flags, resumoDaLetra: resumoDaLetra(analise))
        return try await executarSessaoV2(
            contexto,
            prompt: prompt,
            pedido: pedido,
            portoes: [],
            orcamento: orcamento,
            modelo: modeloPrincipal,
            esforco: esforcoPrincipal,
            papel: "planejamento"
        )
    }

    /// Revisão pós-verificador usando `modeloRevisao` (padrão: `muse-ember-1.1`) com o orçamento restante.
    public func revisarV2(_ analise: Analise, detalhes: DetalhesDaAnalise?, pedido: String, planoAtual: JSONValor, relatorio: RelatorioDoVerificador,
                          stems: Set<String>?, flags: Set<FlagDoMotor.ID>, limiares: Limiares, restante: OrcamentoV2) async throws -> ResultadoDoPlanejamentoV2 {
        let contexto = ContextoDaSessaoV2(analise: analise, detalhes: detalhes, stems: stems, flags: flags, limiares: limiares)
        let prompt = Prompts.revisarV2(analise: analise, pedido: pedido, planoAtual: planoAtual, relatorio: relatorio.paraDict(), stems: stems, flags: flags,
                                       resumoDaLetra: resumoDaLetra(analise))
        return try await executarSessaoV2(
            contexto,
            prompt: prompt,
            pedido: pedido,
            portoes: relatorio.portoes.map(\.id),
            orcamento: restante,
            modelo: modeloRevisao,
            esforco: esforcoRevisao,
            papel: "revisão"
        )
    }

    private func resumoDaLetra(_ analise: Analise) -> String? {
        ferramentas.letra.map { Prompts.resumoDaLetra($0, analise: analise) }
    }

    // MARK: - Loop agêntico v2 (stateless Responses API)

    func executarSessaoV2(
        _ contexto: ContextoDaSessaoV2,
        prompt: String,
        pedido: String,
        portoes: [String],
        orcamento: OrcamentoV2,
        modelo: ModeloMeta,
        esforco: EsforcoMeta?,
        papel: String
    ) async throws -> ResultadoDoPlanejamentoV2 {
        let chave = try cofre.chaveMeta()
        let catalogo = ferramentas.skills
        var historico = HistoricoMeta()
        historico.anexarUsuario(prompt)
        var consumo = ConsumoDoOrcamento(limites: orcamento)
        var estado = EstadoDaSessaoV2()
        let limpar: @Sendable (String) -> String = { SanitizadorDeChave.sanitizar($0, chave: chave) }
        estado.sanitizador = limpar
        if let fluxo = catalogo.skills.first(where: { $0.id == CatalogoDeSkills.nomeDoFluxo }) { estado.anotarSkillDaInstrucao(fluxo) }

        var contextoRAG: String?
        if let rag = ferramentas.rag,
           let recuperado = try? await rag.contextoParaSessao(pedido: pedido, analise: contexto.analise, flags: contexto.flags, portoes: portoes) {
            contextoRAG = recuperado.texto
            log("RAG local: \(recuperado.totalResultados) trecho(s) no contexto (\(recuperado.citacoes.joined(separator: ", ")); \(recuperado.totalIndexado) indexados).", chave)
        }

        var motivo = MotivoDaParadaV2.orcamentoDeModelo
        var rejeicoes = RegistroDeRejeicoes(maximo: maxRejeicoesDoJuiz)

        laco: while consumo.podeChamarModelo {
            try Task.checkCancellation()
            let planoDeInstrucoes = construtorDeInstrucoes.planejar(
                orcamento: consumo.limites, audio: false, catalogo: catalogo,
                comBuscaRAG: ferramentas.rag != nil, comLetra: ferramentas.letra != nil, contextoRAG: contextoRAG
            )
            let declaracoes = ferramentas.declaracoes(flags: contexto.flags, analise: contexto.analise, estado: estado)
                .filter { $0.nome != "ouvir_previa" }
            let requisicao = RequisicaoMeta(
                modelo: modelo.id,
                instrucaoDeSistema: planoDeInstrucoes.textoFinal,
                ferramentas: declaracoes,
                esforco: esforco,
                entradas: historico.entradas
            )
            consumo.contarModelo()
            let numero = consumo.chamadasDeModelo
            log("Meta (\(papel)) chamada \(numero): \(modelo.id)\(esforco.map { " [effort=\($0.rawValue)]" } ?? "") (store=false)", chave)
            let inicio = ContinuousClock.now
            let turno: TurnoDoModelo
            do {
                turno = try await transporte.enviar(requisicao, chave: chave)
            } catch is CancellationError {
                throw CancellationError()
            } catch let erro as ErroMeta {
                let limpo = erro.sanitizado(chave: chave)
                log("Erro na Meta Model API: \(limpo.errorDescription ?? String(describing: limpo))", chave)
                throw limpo
            } catch {
                let mensagem = SanitizadorDeChave.sanitizar(error.localizedDescription, chave: chave)
                log("Erro na Meta Model API: \(mensagem)", chave)
                throw ErroMeta.rede(mensagem)
            }

            historico.registrarTurno(turno)
            estado.anotar(Self.linhaDoModelo(numero: numero, modelo: modelo.id, turno: turno, erro: nil, duracao: inicio.duration(to: .now), limpar: limpar))
            log("Meta (\(papel)) resposta \(numero): \(turno.chamadas.count) chamada(s) de ferramenta\(turno.idDaInteracao.map { ", id=\($0)" } ?? "")", chave)

            if turno.chamadaMalformada {
                historico.anexarUsuario(PlanejadorGemini.lembreteDeChamada)
                continue laco
            }

            if turno.chamadas.isEmpty {
                if turno.texto.isEmpty, turno.passosBrutos.isEmpty || turno.motivoDeBloqueio != nil, estado.melhorPlano() == nil {
                    throw ErroMeta.semCandidato(motivo: (turno.motivoDeBloqueio ?? turno.motivoDeFim).map { SanitizadorDeChave.sanitizar($0, chave: chave) })
                }
                if let juiz, estado.registros.isEmpty, rejeicoes.podeRejeitar, consumo.podeChamarModelo, !turno.texto.isEmpty {
                    if await juiz.alegaTrabalhoConcluido(turno.texto), rejeicoes.registrar(.conclusaoFantasma) {
                        estado.anotar(.objeto(ObjetoJSON([("tipo", "juiz"), ("provedor", .texto(Self.provedor)), ("motivo", "conclusao_fantasma"), ("rejeicao", .inteiro(Int64(rejeicoes.total)))])))
                        log("Juiz anti-alucinação: resposta alegou conclusão sem chamar registrar_plano; solicitando correção.", chave)
                        historico.anexarUsuario("Nenhum plano foi registrado ainda nesta sessão. Chame a ferramenta registrar_plano com o JSON completo do plano válido antes de encerrar.")
                        continue laco
                    }
                    if await juiz.recusaComoNaoSuportado(turno.texto), rejeicoes.registrar(.recusaFalsa) {
                        estado.anotar(.objeto(ObjetoJSON([("tipo", "juiz"), ("provedor", .texto(Self.provedor)), ("motivo", "recusa_falsa"), ("rejeicao", .inteiro(Int64(rejeicoes.total)))])))
                        log("Juiz anti-alucinação: recusa falsa detectada com ferramentas disponíveis; solicitando correção.", chave)
                        historico.anexarUsuario("As ferramentas do estúdio estão disponíveis nesta sessão (obter_schema_plano, inspecionar_analise, carregar_skill e registrar_plano). Monte e registre um plano válido com registrar_plano.")
                        continue laco
                    }
                }
                motivo = .semChamada
                break laco
            }

            for chamada in turno.chamadas {
                let resultado = try await ferramentas.executar(chamada, contexto: contexto, estado: &estado, orcamento: &consumo)
                historico.anexarResultadoDeFuncao(callId: chamada.id, texto: resultado.texto)
                log("Ferramenta \(consumo.execucoesDeFerramenta) (\(chamada.nome)): \(resultado.aceita ? "OK" : "recusada")", chave)
            }
            aoProgredir?(consumo.fracaoDoModelo)
            if estado.ultimoRegistroValidoEVerificado { motivo = .verificado; break laco }
            if estado.semProgresso { motivo = .semProgresso; break laco }
        }

        guard let melhor = estado.melhorPlano() else {
            throw PlanoInvalido(erros: estado.ultimosErros.isEmpty
                ? ["O modelo Meta (\(modelo.id)) encerrou sem registrar um plano válido via registrar_plano."]
                : estado.ultimosErros.map { SanitizadorDeChave.sanitizar($0, chave: chave) })
        }
        log("Meta (\(papel)): sessão encerrada (\(motivo.rawValue)); plano do registro \(melhor.numero) de \(estado.registros.count).", chave)
        return ResultadoDoPlanejamentoV2(
            plano: melhor.plano,
            registro: melhor.numero,
            lint: melhor.lint,
            verificacao: melhor.verificacao,
            skills: estado.skillsUsadas,
            consumo: consumo,
            motivoDaParada: motivo,
            jsonl: SanitizadorDeChave.sanitizar(estado.jsonl, chave: chave),
            idsDasInteracoes: [],
            vereditosDeAudio: [],
            audioDesligado: estado.motivoDoAudioDesligado,
            registros: estado.registros,
            provedor: Self.provedor
        )
    }

    private func log(_ mensagem: String, _ chave: String) {
        aoRegistrarLog?(SanitizadorDeChave.sanitizar(mensagem, chave: chave))
    }

    static func linhaDoModelo(numero: Int, modelo: String, turno: TurnoDoModelo?, erro: String?, duracao: Duration, limpar: (String) -> String) -> JSONValor {
        var o = ObjetoJSON([
            ("tipo", "modelo"),
            ("provedor", .texto(Self.provedor)),
            ("modelo", .texto(modelo)),
            ("numero", .inteiro(Int64(numero))),
        ])
        if let turno {
            o["id_da_interacao"] = turno.idDaInteracao.map { .texto(limpar($0)) } ?? .nulo
            o["chamadas"] = .textos(turno.chamadas.map { limpar($0.nome) })
            o["texto"] = .texto(FerramentasV2.cortar(limpar(turno.texto)))
            o["uso"] = turno.uso ?? .nulo
            o["motivo_de_fim"] = (turno.motivoDeFim ?? turno.motivoDeBloqueio).map { .texto(limpar($0)) } ?? .nulo
            o["malformada"] = .booleano(turno.chamadaMalformada)
        }
        if let erro { o["erro"] = .texto(FerramentasV2.cortar(limpar(erro))) }
        o["tempo_ms"] = .inteiro(Int64(duracao.components.seconds * 1000 + duracao.components.attoseconds / 1_000_000_000_000_000))
        return .objeto(o)
    }
}
