import Foundation

/// O que o modelo do set pede num remix: o estilo, o BPM, o pedido escrito por ele, as flags do motor a desligar e sons do Catálogo.
public struct PedidoDeRemixDoSet: Sendable, Equatable {
    public var estilo: String
    public var bpm: Double
    public var pedido: String
    public var flagsDesligadas: Set<FlagDoMotor.ID>
    public var sons: [String]

    public init(estilo: String, bpm: Double, pedido: String, flagsDesligadas: Set<FlagDoMotor.ID> = [], sons: [String] = []) {
        self.estilo = estilo
        self.bpm = bpm
        self.pedido = pedido
        self.flagsDesligadas = flagsDesligadas
        self.sons = sons
    }

    /// O pedido que chega ao planejador do remix, com o estilo, o BPM e os sons à frente das palavras do modelo do set.
    var textoDoPedido: String {
        var linhas = ["Remix \(estilo.replacingOccurrences(of: "_", with: " ")) a \(String(format: "%g", bpm)) BPM, para entrar num set de DJ.", pedido]
        if !sons.isEmpty { linhas.append("Use estes sons do Catálogo, se couberem: \(sons.joined(separator: ", ")).") }
        return linhas.joined(separator: "\n")
    }
}

/// Um remix pronto, já na biblioteca do set e analisado.
public struct RemixDoSet: Sendable {
    public let item: AutoMixLibraryItem
    public let analise: AutoMixTrackAnalysis
    public let projeto: Projeto.ID
    /// O veredito do verificador do render; `nil` se ele não rodou.
    public let aprovado: Bool?
    public let problemas: [String]
    public let avisos: [String]
}

public enum ErroDoRemixadorDoSet: Error, LocalizedError, Equatable {
    case flagDesconhecida([String])
    case estilo(String)
    case bpm(Double)
    case semPlano
    case semRender

    public var errorDescription: String? {
        switch self {
        case .flagDesconhecida(let ids): "Flags fora do catálogo: \(ids.joined(separator: ", ")). Veja remix_options."
        case .estilo(let nome): "Estilo '\(nome)' inválido; use um de \(PlanejadorPorRegras.estilos.joined(separator: ", "))."
        case .bpm(let bpm): "BPM \(String(format: "%g", bpm)) inválido para um remix."
        case .semPlano: "Nenhum plano válido foi registrado no remix aberto: use remix_registrar_plano antes de finish_remix."
        case .semRender: "O remix terminou sem áudio."
        }
    }
}

/// Os remixes que o modelo do set cria no meio da sessão. Cada um é um projeto de remix normal, com a faixa do set como música; o resultado é
/// copiado para a pasta do set, analisado e entregue a `registrar`, que o põe na biblioteca. A faixa de origem nunca muda.
public struct RemixadorDoSet: Sendable {
    /// Quem roda um job: no app, a fila do estúdio; nos testes, o pipeline direto. Cancelar a tarefa cancela o job.
    public typealias ExecutorDeJob = @Sendable (AcaoDoJob, Projeto.ID, OpcoesDoJob, _ aoInformar: @escaping @Sendable (String) -> Void) async throws -> ResultadoDoJob

    let pipeline: Pipeline
    let sets: RepositorioDeSetsEmDisco
    let setID: UUID
    /// As opções de todo remix do set: o planejador (o mesmo do set), o separador, as flags fixas e os Ajustes.
    let opcoes: OpcoesDoJob
    let separarNaAnalise: Bool
    let executarJob: ExecutorDeJob
    /// O projeto acabou de ser criado para a faixa (o app guarda o vínculo com o set).
    let aoCriarProjeto: @Sendable (Projeto.ID, AutoMixLibraryItem) async -> Void
    /// O projeto vazio saiu do disco. O app remove o vínculo com o set e atualiza a lista de projetos.
    let aoApagarProjeto: @Sendable (Projeto.ID) async -> Void
    let registrar: @Sendable (AutoMixLibraryItem, AutoMixTrackAnalysis) async throws -> Void

    public init(pipeline: Pipeline, sets: RepositorioDeSetsEmDisco, setID: UUID, opcoes: OpcoesDoJob, separarNaAnalise: Bool = false,
                executarJob: ExecutorDeJob? = nil, aoCriarProjeto: @escaping @Sendable (Projeto.ID, AutoMixLibraryItem) async -> Void = { _, _ in },
                aoApagarProjeto: @escaping @Sendable (Projeto.ID) async -> Void = { _ in },
                registrar: (@Sendable (AutoMixLibraryItem, AutoMixTrackAnalysis) async throws -> Void)? = nil) {
        self.pipeline = pipeline
        self.sets = sets
        self.setID = setID
        self.opcoes = opcoes
        self.separarNaAnalise = separarNaAnalise
        self.executarJob = executarJob ?? { acao, projeto, opcoes, informar in
            let (fluxo, eventos) = AsyncStream<EventoDoJob>.makeStream()
            let leitura = Task { for await e in fluxo { if case .etapa(let t, _) = e { informar(t) } } }
            defer {
                eventos.finish()
                leitura.cancel()
            }
            return try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: eventos)
        }
        self.aoCriarProjeto = aoCriarProjeto
        self.aoApagarProjeto = aoApagarProjeto
        self.registrar = registrar ?? { item, _ in _ = try await sets.acrescentar(item, em: setID) }
    }

    /// As opções do job de um pedido: as do set, com o estilo, o BPM e as flags do modelo. Recusa o que está fora do catálogo.
    func opcoes(para pedido: PedidoDeRemixDoSet) throws -> OpcoesDoJob {
        guard PlanejadorPorRegras.estilos.contains(pedido.estilo) else { throw ErroDoRemixadorDoSet.estilo(pedido.estilo) }
        guard pedido.bpm.isFinite, (40...250).contains(pedido.bpm) else { throw ErroDoRemixadorDoSet.bpm(pedido.bpm) }
        let fora = pedido.flagsDesligadas.subtracting(opcoes.flags)
        guard fora.isEmpty else { throw ErroDoRemixadorDoSet.flagDesconhecida(fora.sorted()) }
        var o = opcoes
        o.estilo = pedido.estilo
        o.bpmAlvo = pedido.bpm
        o.pedido = pedido.textoDoPedido
        o.promptExtra = ""
        o.secoes = ""
        o.planoManual = nil
        o.versaoDoPlano = nil
        o.separarDeNovo = false
        o.permitirDownloadDosPesos = false
        o.flags.subtract(pedido.flagsDesligadas)
        o.verificar = true
        return o
    }

    /// Delega o remix ao planejador do v2 e devolve a faixa pronta.
    func criar(_ faixa: AutoMixLibraryItem, _ pedido: PedidoDeRemixDoSet, aoInformar: @escaping @Sendable (String) -> Void) async throws -> RemixDoSet {
        let o = try opcoes(para: pedido)
        let projeto = try await novoProjeto(faixa, o)
        return try await limpandoNaFalha(projeto) {
            let resultado = try await executarJob(.completo, projeto, o, aoInformar)
            return try await publicar(resultado, projeto: projeto, faixa: faixa, pedido: pedido, aoInformar: aoInformar)
        }
    }

    /// Abre um remix para o próprio modelo do set escrever o plano. A separação e a análise passam pela fila; a bancada as lê do cache.
    func abrir(_ faixa: AutoMixLibraryItem, _ pedido: PedidoDeRemixDoSet, aoInformar: @escaping @Sendable (String) -> Void) async throws -> BancadaDeRemix {
        let o = try opcoes(para: pedido)
        let projeto = try await novoProjeto(faixa, o)
        return try await limpandoNaFalha(projeto) {
            _ = try await executarJob(.analisar, projeto, o, aoInformar)
            return try await pipeline.abrirBancada(projeto: projeto, faixa: faixa, pedido: pedido, opcoes: o, aoInformar: aoInformar)
        }
    }

    /// Renderiza o melhor plano da bancada e devolve a faixa pronta. Uma falha deixa a bancada aberta, para o modelo corrigir o plano.
    func terminar(_ bancada: BancadaDeRemix, aoInformar: @escaping @Sendable (String) -> Void) async throws -> RemixDoSet {
        guard let (plano, skills) = await bancada.melhorPlano() else { throw ErroDoRemixadorDoSet.semPlano }
        var o = bancada.opcoes
        o.planoManual = plano
        o.skillsDoPlanoManual = skills
        o.origemDoPlanoManual = switch o.planejador {
        case .claudeCode: .claudeCode
        case .codex: .codex
        case .meta: .meta
        default: .geminiV2
        }
        let resultado = try await executarJob(.renderizar, bancada.projeto, o, aoInformar)
        return try await publicar(resultado, projeto: bancada.projeto, faixa: bancada.faixa, pedido: bancada.pedido, aoInformar: aoInformar)
    }

    func descartar(_ bancada: BancadaDeRemix) async { await apagarSeVazio(bancada.projeto) }

    /// As ferramentas do v2 para esta sessão, com o prefixo `remix_`.
    func declaracoesDoRemix() throws -> [DeclaracaoDeFerramenta] {
        try DeclaracoesDoRemixNoSet.montar(flags: opcoes.flags, comLetra: opcoes.letraParaOPlanejador,
                                           comSons: opcoes.flags.contains(LimitesDoPlano.flagDosSons))
    }

    // MARK: Passos

    private func novoProjeto(_ faixa: AutoMixLibraryItem, _ o: OpcoesDoJob) async throws -> Projeto.ID {
        let nome = (faixa.filename as NSString).deletingPathExtension.replacingOccurrences(of: "_", with: " ")
        let criado = try await pipeline.repositorio.criar(nome: "\(nome) (remix do set)")
        return try await limpandoNaFalha(criado.id) {
            let doProjeto = o.paraProjeto
            _ = try await pipeline.repositorio.atualizar(criado.id) { $0.opcoes = doProjeto }
            _ = try await pipeline.repositorio.importarMusica(sets.pasta(de: setID).appending(path: faixa.relativePath), em: criado.id)
            await aoCriarProjeto(criado.id, faixa)
            return criado.id
        }
    }

    private func limpandoNaFalha<T: Sendable>(_ projeto: Projeto.ID, _ corpo: () async throws -> T) async throws -> T {
        do { return try await corpo() } catch {
            await apagarSeVazio(projeto)
            throw error
        }
    }

    /// Um projeto que esta sessão criou e que ficou sem plano nem render não serve para nada; com um dos dois, ele fica para o usuário.
    private func apagarSeVazio(_ id: Projeto.ID) async {
        if (try? await pipeline.repositorio.apagarRemixVazio(id)) == true {
            await aoApagarProjeto(id)
        }
    }

    private func publicar(_ resultado: ResultadoDoJob, projeto: Projeto.ID, faixa: AutoMixLibraryItem, pedido: PedidoDeRemixDoSet,
                          aoInformar: @escaping @Sendable (String) -> Void) async throws -> RemixDoSet {
        guard let render = resultado.render else { throw ErroDoRemixadorDoSet.semRender }
        let wav = try pipeline.repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: projeto).appendingPathComponent("remix.wav")
        let nome = (faixa.filename as NSString).deletingPathExtension
        let copia = try await sets.copiarAudio(wav, nome: "\(nome) (remix \(pedido.estilo) \(String(format: "%g", pedido.bpm)))", em: setID)
        do {
            aoInformar("analisando o remix")
            var item = AutoMixLibraryItem(filename: copia.lastPathComponent, relativePath: "audio/\(copia.lastPathComponent)",
                                          sourceRemixID: projeto.uuidString, remixOf: faixa.family, remixBrief: pedido.pedido)
            let relativo = "analises/\(item.id).analysis.json"
            let analise = try await analisar(copia, cache: sets.pasta(de: setID).appending(path: relativo), aoInformar: aoInformar)
            item.bpm = (analise.bpm * 100).rounded() / 100
            item.key = analise.key.camelot
            item.lufs = (analise.lufs * 100).rounded() / 100
            item.durationS = analise.duration
            item.analysisRelativePath = relativo
            try Task.checkCancellation()
            try await registrar(item, analise)
            let relatorio = resultado.relatorioDoVerificador
            return RemixDoSet(item: item, analise: analise, projeto: projeto, aprovado: relatorio?.aprovado,
                              problemas: (relatorio?.portoes ?? []).filter(\.reprova).map(\.id), avisos: resultado.avisos)
        } catch {
            try? FileManager.default.removeItem(at: copia)
            throw error
        }
    }

    private func analisar(_ audio: URL, cache: URL, aoInformar: @escaping @Sendable (String) -> Void) async throws -> AutoMixTrackAnalysis {
        let faixa = FaixaParaAnalisar(indice: 0, nome: audio.lastPathComponent, audio: audio, cache: cache)
        for await evento in AnaliseDaBibliotecaDoSet.analisar([faixa], pastaDoSet: sets.pasta(de: setID), pipeline: pipeline, separador: opcoes.separador,
                                                              separar: separarNaAnalise, taxa: 44100, motor: pipeline.motor) {
            switch evento {
            case .status(let texto): aoInformar(texto)
            case .pronta(_, let analise): return analise
            case .falhou(_, _, let motivo): throw AutoMixDomainError.invalidValue("a análise do remix falhou: \(motivo)")
            }
        }
        throw CancellationError()
    }
}

private extension RepositorioDeProjetosEmDisco {
    /// Confere e apaga sem suspender, para não perder uma versão gravada enquanto a sessão termina.
    func apagarRemixVazio(_ id: Projeto.ID) throws -> Bool {
        let projeto = try carregar(id)
        guard projeto.versoesDoPlano.isEmpty, projeto.renders.isEmpty else { return false }
        try apagar(id)
        return true
    }
}

extension Pipeline {
    /// Se o separador pode rodar já, sem baixar nada.
    public func separadorInstalado(_ separador: TipoDeSeparador) async -> Bool {
        switch separador {
        case .demucsNativo: await pesos.situacao() == .verificado
        case .stemsProntos: false
        case .demucsCoreML: ((try? await separadorCoreML()) ?? nil) != nil
        case .demucsCoreMLPro:
            if ((try? await separadorCoreML()) ?? nil) != nil { ((try? await refinadorVocalCoreML()) ?? nil) != nil } else { false }
        }
    }
}
