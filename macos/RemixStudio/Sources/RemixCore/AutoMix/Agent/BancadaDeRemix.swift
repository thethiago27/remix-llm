import Foundation

/// O remix aberto dentro de uma sessão do set: o projeto dele, as ferramentas do v2 sobre a música e o estado delas (planos registrados, skills,
/// prévias). O modelo do set escreve o plano por aqui, em vez de delegar a outro planejador. Os limites próprios (skills, prévias, verificações e
/// buscas de sons) valem por remix; as execuções contam no orçamento da sessão do set.
actor BancadaDeRemix {
    /// O prefixo das ferramentas do v2 na sessão do set, para não se confundirem com as de DJ.
    static let prefixo = "remix_"

    nonisolated let projeto: Projeto.ID
    nonisolated let faixa: AutoMixLibraryItem
    nonisolated let pedido: PedidoDeRemixDoSet
    nonisolated let opcoes: OpcoesDoJob
    private let ferramentas: FerramentasV2
    private let contexto: ContextoDaSessaoV2
    private var estado = EstadoDaSessaoV2()
    private var consumo: ConsumoDoOrcamento

    init(projeto: Projeto.ID, faixa: AutoMixLibraryItem, pedido: PedidoDeRemixDoSet, opcoes: OpcoesDoJob, ferramentas: FerramentasV2,
         contexto: ContextoDaSessaoV2) {
        self.projeto = projeto
        self.faixa = faixa
        self.pedido = pedido
        self.opcoes = opcoes
        self.ferramentas = ferramentas
        self.contexto = contexto
        self.consumo = ConsumoDoOrcamento(limites: Self.orcamento(opcoes.orcamentoV2))
    }

    /// O orçamento de um remix aberto: o dos Ajustes, sem teto próprio de execuções e de chamadas (a sessão do set já os conta).
    static func orcamento(_ base: OrcamentoV2) -> OrcamentoV2 {
        var o = base.doSet
        o.execucoesDeFerramenta = .max
        return o
    }

    /// As instruções do planejador v2 e a análise da música, a resposta do `open_remix`.
    func instrucoes(orcamento: OrcamentoV2? = nil) -> String {
        let sistema = Prompts.sistemaV2(orcamento: orcamento ?? opcoes.orcamentoV2.doSet, audio: false, catalogo: ferramentas.skills, comBuscaRAG: ferramentas.rag != nil,
                                        comLetra: ferramentas.letra != nil, comSons: contexto.sonsAtivos)
        let sons = contexto.sonsAtivos ? contexto.retrato.map { ResumoDoCatalogo.texto(retrato: $0, analise: contexto.analise) } : nil
        let musica = Prompts.planejarV2(analise: contexto.analise, pedido: pedido.textoDoPedido, stems: contexto.stems, flags: contexto.flags,
                                        resumoDaLetra: ferramentas.letra.map { Prompts.resumoDaLetra($0, analise: contexto.analise) }, resumoDeSons: sons)
        return """
        Remix aberto. Aqui as ferramentas do planejador de remix têm o prefixo \(Self.prefixo) (registrar_plano é \(Self.prefixo)registrar_plano). \
        Registre um plano válido e chame finish_remix para renderizar, ou discard_remix para desistir. Registrar ou verificar não encerra a sessão do set.

        \(sistema)

        \(musica)
        """
    }

    func executar(_ nome: String, argumentos: JSONValor, id: String) async throws -> ResultadoDeFerramenta {
        // cópias locais: o executor da sessão roda uma chamada por vez, então nada muda o estado no meio
        var (e, c) = (estado, consumo)
        defer { (estado, consumo) = (e, c) }
        return try await ferramentas.executar(ChamadaDeFuncao(id: id, nome: nome, argumentos: argumentos), contexto: contexto, estado: &e, orcamento: &c)
    }

    /// O melhor plano registrado e as skills usadas; `nil` sem nenhum plano válido.
    func melhorPlano() -> (plano: JSONValor, skills: [SkillRegistrada])? {
        estado.melhorPlano().map { ($0.plano, estado.skillsUsadas) }
    }
}

extension Pipeline {
    /// Abre a bancada de um projeto já analisado: os stems e a análise saem dos caches, e as ferramentas são as do planejador v2.
    func abrirBancada(projeto id: Projeto.ID, faixa: AutoMixLibraryItem, pedido: PedidoDeRemixDoSet, opcoes: OpcoesDoJob,
                      aoInformar: @escaping @Sendable (String) -> Void) async throws -> BancadaDeRemix {
        let (fluxo, eventos) = AsyncStream<EventoDoJob>.makeStream()
        let leitura = Task { for await e in fluxo { if case .etapa(let t, _) = e { aoInformar(t) } } }
        defer {
            eventos.finish()
            leitura.cancel()
        }
        let projeto = try await repositorio.carregar(id)
        // a bancada não chama planejador nenhum: `.analisar` dispensa a conferência do Claude, que a sessão do set já fez
        let contexto = try await contextoDoJob(.analisar, id: id, projeto: projeto, opcoes: opcoes, eventos: eventos)
        let stems = try await stemsDoJob(contexto)
        let analise = try await analisar(contexto, stems: stems)
        let sons = try await carregarSessaoDeSons(preferencia: opcoes.timbres, trava: nil, flagAtiva: opcoes.flags.contains(LimitesDoPlano.flagDosSons),
                                                  exibirLog: false, eventos: eventos)
        let preparo = try await prepararFerramentasV2(analise: analise, musica: contexto.musica, stems: stems,
                                                      opcoes: opcoes, audioExperimental: false, projetoID: id,
                                                      idiomaDaLetra: projeto.opcoes.idiomaDaLetra, sessaoDeSons: sons, leitor: contexto.leitor, eventos)
        let sessao = ContextoDaSessaoV2(analise: analise, detalhes: preparo.detalhes, stems: stems.disponiveis, flags: opcoes.flags,
                                        limiares: preparo.limiares, retrato: preparo.ferramentas.retratoDeSons, indiceDeCatalogo: sons.indiceDeCatalogo)
        return BancadaDeRemix(projeto: id, faixa: faixa, pedido: pedido, opcoes: opcoes, ferramentas: preparo.ferramentas, contexto: sessao)
    }
}

/// As declarações do v2 para a sessão do set, feitas antes de haver uma música aberta: os enums que saem da análise ficam de fora (o `open_remix`
/// devolve os ids das seções, e as ferramentas conferem os argumentos contra a música aberta).
enum DeclaracoesDoRemixNoSet {
    private struct SemMotor: MotorDasFerramentasV2 {
        func previa(_ plano: Plano, id: String, guardarAudio: Bool) async throws -> (metricas: MetricasV2, masterEstudio: RelatorioMasterEstudio?) {
            throw CancellationError()
        }
        func renderInteiro(_ plano: Plano) async throws -> (metricas: MetricasV2, master: SinalDoMaster, masterEstudio: RelatorioMasterEstudio?) {
            throw CancellationError()
        }
        func trecho(daPrevia id: String, inicioS: Double, fimS: Double) async throws -> TrechoParaLLM { throw CancellationError() }
    }

    static func montar(flags: Set<FlagDoMotor.ID>, comLetra: Bool, comSons: Bool) throws -> [DeclaracaoDeFerramenta] {
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 0, modo: .menor), iniciosCompasso: [0, 2], secoes: [], duracao: 2)
        let letra = comLetra ? LetraAlinhada(origem: .transcrita, transcritor: "", idioma: "", comoEscolhido: .unico, semTempos: true,
                                             alinhamentoFraco: false, numeroDePalavras: 0, linhas: [], ganchos: []) : nil
        let ferramentas = FerramentasV2(motor: SemMotor(), skills: try CatalogoDeSkills.carregarDoBundle(), rag: try ServicoRAGLocal(bancoURL: nil),
                                        letra: letra)
        var lista = ferramentas.declaracoes(flags: flags, analise: analise)
        if comSons { lista.append(FerramentasV2.declaracaoDeBuscarSons(analise: analise)) }
        return lista.map { d in
            DeclaracaoDeFerramenta(nome: BancadaDeRemix.prefixo + d.nome, descricao: "No remix aberto por open_remix. " + d.descricao,
                                   parametros: d.parametros.map(semEnumsVazios))
        }
    }

    static func semEnumsVazios(_ valor: JSONValor) -> JSONValor {
        switch valor {
        case .objeto(let o):
            return .objeto(ObjetoJSON(o.pares.compactMap { chave, v in
                if chave == "enum", case .lista(let itens) = v, itens.isEmpty { return nil }
                return (chave, semEnumsVazios(v))
            }))
        case .lista(let itens): return .lista(itens.map(semEnumsVazios))
        default: return valor
        }
    }
}
