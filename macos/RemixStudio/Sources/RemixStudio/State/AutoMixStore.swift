import Foundation
import Observation
import RemixCore

public enum AutoMixTab: String, CaseIterable, Identifiable, Sendable {
    case library = "Faixas"
    case mix = "Mix"
    case camelot = "Harmonia"
    case console = "Decks"
    case fxLab = "FX"

    public var id: String { rawValue }
    public var systemImage: String {
        switch self {
        case .library: return "music.note.list"
        case .mix: return "point.3.connected.trianglepath.dotted"
        case .camelot: return "dial.medium"
        case .console: return "dot.radiowaves.left.and.right"
        case .fxLab: return "waveform.path"
        }
    }
}

/// Estado central `@Observable @MainActor` dos projetos `.set` (AutoMix multi-faixa), 100% in-process (zero HTTP/Python).
@MainActor
@Observable
final class AutoMixStore {
    let motor: MotorNativo
    /// O estúdio dos remixes: os Ajustes (Meta, Claude Code, orçamento, o aviso do Claude) e a verificação do `claude` vêm da mesma instância,
    /// que grava os Ajustes inteiros a cada mudança.
    let estudio: EstudioStore
    /// O pipeline do estúdio: stems, análise e grade neural das faixas, com os caches compartilhados com os remixes.
    let pipeline: Pipeline
    let repositorio: RepositorioDeSetsEmDisco
    let console = DJConsoleEngine()
    let player = StudioAudioEngine()
    private let cofreGemini: any CofreDeChaves
    private let cofreMeta: any CofreDeChavesMeta

    var sets: [AutoMixSetProject] = []
    var setAtivo: AutoMixSetProject?
    var analyses: [String: AutoMixTrackAnalysis] = [:]
    var audit: MixAudit?
    var pendingReview: PendingReview?
    var pendingMarkdown: String = ""
    var reviewHistory: [ReviewHistoryEntry] = []
    var activeTab: AutoMixTab = .library
    var selectedTransitionIndex: Int = 0
    var selectedTrackIndex: Int = 0
    var roteiroJSON: String = ""
    /// Separar os stems na análise (sem isso, só os que já estão no cache, de um remix da mesma música).
    var separarStems = false { didSet { guardarEscolha() } }
    var separador: TipoDeSeparador = .demucsNativo { didSet { guardarEscolha() } }
    /// A escolha da folha de criação, guardada no set ativo a cada mudança: quem monta o set, o modelo e o nível do Gemini v2 (`nil` é o
    /// padrão do catálogo), a Direção e as opções do planejador.
    var planejador: PlanejadorDoSet = .automatico { didSet { guardarEscolha() } }
    var modeloGemini: String? { didSet { guardarEscolha() } }
    var nivelGemini: NivelDeRaciocinio? { didSet { guardarEscolha() } }
    var direcao = "" { didSet { guardarEscolha() } }
    var opcoesDoSet = OpcoesDoSet() { didSet { guardarEscolha() } }
    /// Os ajudantes da última montagem, na tela até a próxima.
    private(set) var ajudantes: EstadoDosAjudantes?
    @ObservationIgnored private var equipe: EquipeDeAjudantes?
    @ObservationIgnored private var doSetDosAjudantes: UUID?
    private var carregandoEscolha = false

    var undoStack = UndoStack<MixPlan>()
    /// Um trabalho de mais de 20 s que termina com o app em segundo plano vira aviso no Dock (item 3.5 do mapeamento de 22/12).
    var isBusy: Bool = false {
        didSet {
            if isBusy, !oldValue { inicioDoTrabalho = .now }
            if !isBusy, oldValue, let inicio = inicioDoTrabalho, ContinuousClock.now - inicio > .seconds(20) {
                AvisoDeFimDeJob.avisar(titulo: setAtivo?.nome ?? "Set", corpo: statusText.isEmpty ? "Trabalho do set concluído." : statusText)
            }
        }
    }
    @ObservationIgnored private var inicioDoTrabalho: ContinuousClock.Instant?
    var statusText: String = ""
    var progress: Double = 0.0
    var mensagem: String?
    var lastWaveformRGB: WaveformRGB?
    var fxPreviewURL: URL?

    private var activeTask: Task<Void, Never>?
    @ObservationIgnored private var analisandoBiblioteca = false
    /// Conta as tarefas: uma cancelada ainda espera o job dela parar, e o fim dela não pode apagar o estado da seguinte.
    @ObservationIgnored private var geracao = 0
    /// Um remix criado pelo modelo ganhou um projeto: o app guarda o vínculo dele com a faixa do set.
    @ObservationIgnored var aoCriarRemix: (Projeto.ID, UUID, AutoMixLibraryItem) -> Void = { _, _, _ in }

    init(
        motor: MotorNativo,
        estudio: EstudioStore,
        raizSets: URL = RepositorioDeSetsEmDisco.raizPadrao,
        cofreGemini: any CofreDeChaves = CofreDeChavesKeychain(),
        cofreMeta: any CofreDeChavesMeta = CofreDeChavesMetaKeychain()
    ) {
        self.motor = motor
        self.estudio = estudio
        self.pipeline = estudio.pipeline
        self.repositorio = RepositorioDeSetsEmDisco(raiz: raizSets)
        self.cofreGemini = cofreGemini
        self.cofreMeta = cofreMeta
    }

    // MARK: - Projetos .set

    func recarregarSets() async {
        do {
            sets = try await repositorio.listar()
        } catch {
            mensagem = "Falha ao listar sets: \(error.localizedDescription)"
        }
    }

    func novoSet(nome: String = "Novo Set") async {
        do {
            let clean = nome.trimmingCharacters(in: .whitespacesAndNewlines)
            let created = try await repositorio.criar(nome: clean.isEmpty ? "Novo Set" : clean)
            sets.insert(created, at: 0)
            await abrirSet(created.id)
        } catch {
            mensagem = "Não foi possível criar o set: \(error.localizedDescription)"
        }
    }

    func abrirSet(_ id: UUID?) async {
        if analisandoBiblioteca, setAtivo?.id != id { cancelarTarefa() }
        guard let id else {
            setAtivo = nil; analyses = [:]; audit = nil; roteiroJSON = ""; return
        }
        do {
            let proj = try await repositorio.carregar(id)
            if setAtivo?.id != id { // o áudio e a onda no transporte são do set anterior
                player.unload()
                lastWaveformRGB = nil
            }
            setAtivo = proj
            carregarEscolha(de: proj)
            undoStack.clear()
            pendingReview = nil
            pendingMarkdown = ""
            carregarAnalises(de: proj)
            atualizarDerivados(do: proj)
            let storage = ReviewStorage(directory: repositorio.pastaDeRevisoes(id))
            reviewHistory = storage.loadHistory()
            if let rel = proj.lastRenderRelativePath {
                let url = repositorio.pasta(de: id).appending(path: rel)
                if FileManager.default.fileExists(atPath: url.path) {
                    player.load(url: url)
                }
            }
        } catch {
            mensagem = "Falha ao abrir set: \(error.localizedDescription)"
        }
    }

    func renomearSet(_ id: UUID, para novoNome: String) async {
        let clean = novoNome.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        do {
            try await repositorio.atualizar(id) { $0.nome = clean }
        } catch {
            mensagem = "Falha ao renomear set: \(error.localizedDescription)"
            return
        }
        if setAtivo?.id == id { setAtivo?.nome = clean }
        await recarregarSets()
    }

    /// A pasta do set vai para o Lixo do Finder; devolve onde ela foi parar, para o Desfazer (item 4.6 do mapeamento de 22/12).
    @discardableResult
    func apagarSet(_ id: UUID) async -> URL? {
        if analisandoBiblioteca, setAtivo?.id == id { cancelarTarefa() }
        let noLixo: URL?
        do { noLixo = try await repositorio.moverParaOLixo(id) } catch {
            mensagem = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
            return nil
        }
        if setAtivo?.id == id {
            setAtivo = nil; analyses = [:]; audit = nil; roteiroJSON = ""
        }
        await recarregarSets()
        return noLixo
    }

    /// O Desfazer de `apagarSet`: a pasta volta do Lixo e o set reaparece na lista.
    func restaurarSet(_ id: UUID, de noLixo: URL) async {
        do {
            try await repositorio.restaurarDoLixo(noLixo, id: id)
        } catch {
            mensagem = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        }
        await recarregarSets()
    }

    // MARK: - Ponte .remix -> .set

    /// `origem` é o UUID do projeto de remix (guardado em `sourceRemixID`, para sobreviver a renomear); `titulo` só aparece no status.
    func importarRemixNoSet(remixWAV: URL, titulo: String, origem: String? = nil, bpm: Double?, key: String?, setID: UUID) async {
        do {
            let proj = try await repositorio.importarAudio(remixWAV, em: setID, sourceRemixID: origem ?? titulo, bpm: bpm, key: key)
            registrarImportacao(proj)
            await recarregarSets()
            statusText = "Remix “\(titulo)” enviado para o set “\(proj.nome)”."
        } catch {
            mensagem = "Erro ao enviar remix para o set: \(error.localizedDescription)"
        }
    }

    // MARK: - Biblioteca e Análise Nativa

    /// importarAudio acrescenta a faixa no fim. A cópia devolvida pode ser anterior a uma edição ou análise do set aberto.
    private func registrarImportacao(_ projeto: AutoMixSetProject) {
        guard setAtivo?.id == projeto.id, let nova = projeto.library.last,
              setAtivo?.library.contains(where: { $0.id == nova.id }) == false else { return }
        setAtivo?.library.append(nova)
    }

    func importarAudios(_ urls: [URL]) async {
        guard let id = setAtivo?.id else { return }
        do {
            for url in urls where url.isFileURL {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                registrarImportacao(try await repositorio.importarAudio(url, em: id))
            }
        } catch {
            mensagem = "Falha ao importar faixas: \(error.localizedDescription)"
        }
        await recarregarSets()
    }

    /// Tira faixas do set aberto: da biblioteca e, se estavam lá, do set montado. O áudio e a análise vão para o Lixo; o que volta daqui serve
    /// ao Desfazer (`devolverFaixas`).
    func removerFaixas(_ ids: Set<AutoMixLibraryItem.ID>) async -> FaixasRemovidas? {
        guard !isBusy, var proj = setAtivo, proj.library.contains(where: { ids.contains($0.id) }) else { return nil }
        // um trabalho começado no meio gravaria um plano com a faixa que saiu
        isBusy = true
        defer { isBusy = false }
        let base = repositorio.pasta(de: proj.id)
        let removidas: FaixasRemovidas
        do {
            let analises = proj.plan?.analisesPorFaixa(analyses, baseDir: base) ?? [:]
            removidas = try await repositorio.removerFaixas(try proj.removerFaixas(ids, analises: analises), em: proj.id)
        } catch {
            mensagem = "Falha ao remover do set: \(error.localizedDescription)"
            return nil
        }
        if setAtivo?.id == proj.id {
            if let url = player.currentURL, removidas.itens.contains(where: { base.appending(path: $0.faixa.relativePath).path == url.path }) {
                player.unload()
            }
            setAtivo?.aplicar(removidas)
            for item in removidas.itens {
                for chave in chavesDaAnalise(item.faixa, base) { analyses[chave] = nil }
            }
            // desfazer uma edição do Mix ou aplicar uma revisão antiga traria de volta uma faixa sem áudio
            if undoStack.contains(where: removidas.aparecem) { undoStack.clear() }
            if let pendente = pendingReview, removidas.mudouOPlano || removidas.aparecem(em: pendente.proposedPlan) { descartarRevisaoPendente() }
            if removidas.mudouOPlano { planoTrocado() }
            let quais = removidas.itens.count == 1 ? "“\(removidas.itens[0].faixa.filename)” removida" : "\(removidas.itens.count) faixas removidas"
            statusText = "\(quais) do set. Editar ▸ Desfazer (⌘Z) traz de volta."
        }
        await recarregarSets()
        return removidas
    }

    /// O Desfazer de `removerFaixas`, também com outro set aberto.
    func devolverFaixas(_ removidas: FaixasRemovidas, em id: UUID) async {
        do {
            try await repositorio.devolverFaixas(removidas, em: id)
        } catch {
            mensagem = "As faixas não voltaram para o set: \(error.localizedDescription)"
            return
        }
        if setAtivo?.id == id {
            setAtivo?.devolver(removidas)
            for item in removidas.itens { carregarAnalise(de: item.faixa, base: repositorio.pasta(de: id)) }
            if removidas.mudouOPlano { planoTrocado() }
            statusText = removidas.itens.count == 1 ? "A faixa voltou para o set." : "As faixas voltaram para o set."
        }
        await recarregarSets()
    }

    /// O auditor, o roteiro e a seleção do Mix acompanham um plano que ganhou ou perdeu faixas.
    private func planoTrocado() {
        guard let proj = setAtivo else { return }
        selectedTrackIndex = min(selectedTrackIndex, max(0, (proj.plan?.tracks.count ?? 0) - 1))
        selectedTransitionIndex = min(selectedTransitionIndex, max(0, (proj.plan?.transitions.count ?? 0) - 1))
        atualizarDerivados(do: proj)
    }

    func analisarBiblioteca() {
        guard let proj = setAtivo else { return }
        cancelarTarefa()
        analisandoBiblioteca = true
        isBusy = true
        let minha = geracao
        progress = 0.0
        statusText = "Analisando faixas…"
        let setID = proj.id
        let baseDir = repositorio.pasta(de: setID)
        let anaDir = repositorio.pastaDeAnalises(setID)
        let (pipeline, separador, separar) = (self.pipeline, self.separador, self.separarStems)
        let taxa = Double(proj.plan?.master.sampleRate ?? 44100)

        // item 1.4 do mapeamento de 22/12: a análise mora no RemixCore, que separa a faixa seguinte enquanto analisa a atual
        let faixas = proj.library.enumerated().map { i, item in
            FaixaParaAnalisar(indice: i, nome: item.filename, audio: baseDir.appending(path: item.relativePath),
                              cache: anaDir.appending(path: "\(item.id).analysis.json"))
        }
        let eventos = AnaliseDaBibliotecaDoSet.analisar(faixas, pastaDoSet: baseDir, pipeline: pipeline, separador: separador, separar: separar,
                                                        taxa: taxa, motor: motor)
        activeTask = Task {
            defer { encerrar(minha) }
            let total = Double(max(1, proj.library.count))
            var feitas = 0
            var resultados: [String: AutoMixTrackAnalysis] = [:]
            for await evento in eventos {
                guard minha == geracao, setAtivo?.id == setID, !Task.isCancelled else { return }
                switch evento {
                case .status(let texto):
                    statusText = texto
                case .pronta(let i, let ana):
                    let item = proj.library[i]
                    resultados[item.id] = ana
                    analyses[item.id] = ana
                    analyses[item.relativePath] = ana
                    analyses[baseDir.appending(path: item.relativePath).path] = ana
                    feitas += 1
                    progress = Double(feitas) / total
                case .falhou(_, let nome, let motivo):
                    mensagem = "Erro ao analisar \(nome): \(motivo)"
                    feitas += 1
                    progress = Double(feitas) / total
                }
            }
            guard minha == geracao, setAtivo?.id == setID, !Task.isCancelled else { return }
            do {
                if !resultados.isEmpty {
                    try await repositorio.atualizar(setID) { [resultados] atual in
                        try Task.checkCancellation()
                        atual.aplicarAnalises(resultados)
                    }
                }
                guard minha == geracao, setAtivo?.id == setID, !Task.isCancelled else { return }
                setAtivo?.aplicarAnalises(resultados)
                statusText = "Análise concluída (\(resultados.count) de \(proj.library.count) faixas)."
            } catch {
                guard minha == geracao, setAtivo?.id == setID, !Task.isCancelled else { return }
                statusText = "Falha ao salvar a análise."
                mensagem = "Falha ao salvar a análise das faixas: \(error.localizedDescription)"
            }
        }
    }

    private func carregarAnalises(de proj: AutoMixSetProject) {
        analyses.removeAll()
        let base = repositorio.pasta(de: proj.id)
        for item in proj.library { carregarAnalise(de: item, base: base) }
    }

    private func carregarAnalise(de item: AutoMixLibraryItem, base: URL) {
        guard let rel = item.analysisRelativePath, let data = try? Data(contentsOf: base.appending(path: rel)),
              let ana = try? JSONDecoder().decode(AutoMixTrackAnalysis.self, from: data) else { return }
        for chave in chavesDaAnalise(item, base) { analyses[chave] = ana }
    }

    /// As chaves de uma faixa em `analyses`: o id, o caminho relativo e o absoluto.
    private func chavesDaAnalise(_ item: AutoMixLibraryItem, _ base: URL) -> [String] {
        [item.id, item.relativePath, base.appending(path: item.relativePath).path]
    }

    // MARK: - Planejador v2, Edição e Undo/Redo

    /// Monta o set: as regras fazem o set base e, com um planejador de modelo (o escolhido, ou o do Automático), o modelo refaz o set em cima
    /// dele. Se o modelo falhar, fica o set das regras; cancelar não aplica nada. Com `opcoes`, guarda antes as opções da folha.
    func planejarSet(opcoes: OpcoesDoSet? = nil) {
        guard let proj = setAtivo else { return }
        if let opcoes { opcoesDoSet = opcoes }
        let anaList: [AutoMixTrackAnalysis] = proj.faixasDoSetBase.compactMap { analyses[$0.id] }
        guard !anaList.isEmpty else {
            mensagem = "Analise pelo menos uma faixa antes de planejar o set."
            return
        }
        let provedor: ProvedorDJ?
        do {
            provedor = try provedorDJ()
        } catch {
            mensagem = error.localizedDescription
            return
        }
        cancelarTarefa()
        isBusy = true
        let minha = geracao
        progress = 0.1
        statusText = "Montando o set base pelas regras…"
        (ajudantes, equipe) = (nil, nil)
        let opts = opcoesDoSet.planOptions(baseDir: repositorio.pasta(de: proj.id))
        let (analises, direcao, orcamento) = (analyses, self.direcao, estudio.ajustesDaQualidade.orcamentoV2.limitado.doSet)
        let comAjudantes = opcoesDoSet.allowHelpers

        activeTask = Task {
            defer { encerrar(minha) }
            do {
                var plano = try await AutoMixPlannerV2().planSet(analyses: anaList, options: opts).plan
                var resumo = provedor == nil && planejador == .automatico
                    ? "Set montado pelas regras, sem chave de modelo (\(plano.tracks.count) faixas)."
                    : "Set montado pelas regras (\(plano.tracks.count) faixas)."
                if let provedor {
                    progress = 0.3
                    let rotulo = provedor.rotulo
                    statusText = "\(rotulo) montando o set…"
                    var (recursos, semRemix) = await recursosDoDJ(proj.id)
                    if comAjudantes { recursos.equipe = novaEquipe(provedor, set: proj.id, direcao: direcao, geracao: minha) }
                    do {
                        let report = try await AutoMixReviewerService(provedor: provedor, orcamento: orcamento)
                            .montar(base: plano, analyses: analises, opcoes: opts, direcao: direcao, recursos: recursos) { info in
                                Task { @MainActor [weak self] in
                                    guard let self, self.geracao == minha else { return }
                                    self.statusText = "\(rotulo) montando o set: \(info)"
                                }
                            }
                        try report.pendingReview.proposedPlan.validate()
                        plano = report.pendingReview.proposedPlan
                        let storage = ReviewStorage(directory: repositorio.pastaDeRevisoes(proj.id))
                        _ = try? storage.record(review: report.pendingReview, accepted: true, markdown: report.markdown)
                        reviewHistory = storage.loadHistory()
                        resumo = "Set montado por \(rotulo) (\(plano.tracks.count) faixas): \(report.summary)" + (semRemix.map { " \($0)" } ?? "")
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // um pedido cancelado pode chegar como erro de rede (URLError.cancelled), não como CancellationError
                        if Task.isCancelled { throw CancellationError() }
                        mensagem = "\(rotulo) não montou o set (\(error.localizedDescription)); ficou o set das regras."
                    }
                }
                try Task.checkCancellation()
                guard setAtivo?.id == proj.id else { return }
                // só o plano: uma faixa importada durante a gravação continua no set
                try await repositorio.atualizar(proj.id) { [plano] in $0.plan = plano }
                guard var atual = setAtivo, atual.id == proj.id else { return }
                if let old = atual.plan { undoStack.record(previous: old) }
                atual.plan = plano
                setAtivo = atual
                atualizarDerivados(do: atual)
                activeTab = .mix
                progress = 1.0
                statusText = resumo
            } catch is CancellationError {
                statusText = "Montagem do set cancelada."
            } catch {
                mensagem = "Falha ao planejar set: \(error.localizedDescription)"
            }
        }
    }

    func atualizarPlano(_ newPlan: MixPlan) async {
        guard var proj = setAtivo else { return }
        if let old = proj.plan { undoStack.record(previous: old) }
        proj.plan = newPlan
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.atualizar(proj.id) { $0.plan = newPlan }
    }

    func undo() async {
        guard var proj = setAtivo, let cur = proj.plan, let prev = undoStack.undo(current: cur) else { return }
        proj.plan = prev
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.atualizar(proj.id) { $0.plan = prev }
    }

    func redo() async {
        guard var proj = setAtivo, let cur = proj.plan, let next = undoStack.redo(current: cur) else { return }
        proj.plan = next
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.atualizar(proj.id) { $0.plan = next }
    }

    func aplicarRoteiro(_ texto: String) async {
        do {
            let plano = try JSONDecoder().decode(MixPlan.self, from: Data(texto.utf8))
            try plano.validate()
            await atualizarPlano(plano)
            statusText = "Roteiro aplicado."
        } catch {
            mensagem = "Roteiro inválido: \(error.localizedDescription)"
        }
    }

    private func carregarEscolha(de proj: AutoMixSetProject) {
        carregandoEscolha = true
        defer { carregandoEscolha = false }
        planejador = proj.planejador ?? .automatico
        modeloGemini = proj.modeloGemini
        nivelGemini = proj.nivelGemini
        direcao = proj.direcao ?? ""
        if doSetDosAjudantes != proj.id { ajudantes = nil }
        opcoesDoSet = proj.opcoesEfetivas
        separarStems = proj.separarStems ?? false
        separador = proj.separadorDeStems ?? .demucsNativo
    }

    private func guardarEscolha() {
        guard !carregandoEscolha, var proj = setAtivo else { return }
        let aplicar: @Sendable (inout AutoMixSetProject) -> Void = { [planejador, modeloGemini, nivelGemini, direcao, opcoesDoSet, separarStems, separador] projeto in
            projeto.planejador = planejador
            projeto.modeloGemini = modeloGemini
            projeto.nivelGemini = nivelGemini
            projeto.direcao = direcao
            projeto.opcoesDoPlanejador = opcoesDoSet
            projeto.separarStems = separarStems
            projeto.separadorDeStems = separador
        }
        aplicar(&proj)
        guard proj != setAtivo else { return }
        setAtivo = proj
        let repositorio = self.repositorio
        Task { try? await repositorio.atualizar(proj.id, aplicar) }
    }

    private func atualizarDerivados(do proj: AutoMixSetProject) {
        if let plan = proj.plan {
            audit = MixAuditor.audit(plan: plan, analyses: plan.analisesPorFaixa(analyses, baseDir: repositorio.pasta(de: proj.id)))
            roteiroJSON = Self.roteiro(de: plan)
        } else {
            audit = nil
            roteiroJSON = ""
        }
    }

    private static func roteiro(de plano: MixPlan) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(plano)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    // MARK: - Render & Export

    func renderizarSet() {
        guard let proj = setAtivo, let plan = proj.plan else { return }
        cancelarTarefa()
        isBusy = true
        let minha = geracao
        progress = 0.0
        statusText = "Renderizando set v2…"
        let base = repositorio.pasta(de: proj.id)
        let rendersDir = repositorio.pastaDeRenders(proj.id)

        activeTask = Task {
            defer { encerrar(minha) }
            do {
                let storeRef = self
                let resultado = try await renderizador(proj.id).renderizar(plan, analyses: analyses) { pct, msg in
                    Task { @MainActor in storeRef.progress = pct; storeRef.statusText = msg }
                }
                let res = resultado.render
                try Task.checkCancellation()
                guard setAtivo?.id == proj.id, setAtivo?.plan == plan else { throw CancellationError() }
                let outURL = rendersDir.appending(path: "set_latest.wav")
                try await AutoMixExporter.export(audio: res.audio, to: outURL, format: .wav24, motor: motor)
                try Task.checkCancellation()
                guard setAtivo?.id == proj.id, setAtivo?.plan == plan else { throw CancellationError() }
                // só o render: uma faixa importada durante a gravação continua no set
                let aplicar: @Sendable (inout AutoMixSetProject) -> Void = { [offsets = res.trackOffsetsS, lufs = res.lufs, pico = res.truePeakDB, achados = resultado.medicao == nil ? nil : resultado.achados] projeto in
                    projeto.lastRenderRelativePath = "renders/set_latest.wav"
                    projeto.lastRenderTrackOffsetsS = offsets
                    projeto.lastRenderLUFS = lufs
                    projeto.lastRenderTruePeakDB = pico
                    projeto.lastRenderAudit = achados
                }
                try await repositorio.atualizar(proj.id) { projeto in
                    projeto.plan = plan  // o plano da tela pode ainda estar a caminho do disco
                    aplicar(&projeto)
                }
                guard var atual = setAtivo, atual.id == proj.id, atual.plan == plan else { return }
                aplicar(&atual)
                setAtivo = atual
                lastWaveformRGB = res.waveformRGB
                player.load(url: outURL, autoPlay: false)
                statusText = String(format: "Render pronto · %.1f LUFS · %.2f dBTP", res.lufs, res.truePeakDB)
                    + (resultado.achados.isEmpty ? "" : " · \(resultado.achados.count) \(resultado.achados.count == 1 ? "achado" : "achados") na conferência do áudio")
                if !resultado.avisos.isEmpty { mensagem = resultado.avisos.joined(separator: "\n") }
            } catch is CancellationError {
                statusText = "Render cancelado"
            } catch {
                mensagem = "Erro no render: \(error.localizedDescription)"
            }
        }
    }

    private func renderizador(_ setID: UUID) -> RenderizadorDoSet {
        let (pipeline, timbres) = (self.pipeline, estudio.ajustesDaQualidade.timbres)
        return RenderizadorDoSet(motor: motor, caches: pipeline.caches, pasta: repositorio.pasta(de: setID), separador: separador) {
            try await pipeline.sonsDoSet(timbres)
        }
    }

    func exportarSet(para url: URL, formato: AutoMixExportFormat) async {
        guard let proj = setAtivo, let rel = proj.lastRenderRelativePath else {
            mensagem = "Renderize o set antes de exportar."
            return
        }
        do {
            let srcURL = repositorio.pasta(de: proj.id).appending(path: rel)
            let audio = try await motor.decodificar(srcURL)
            try await AutoMixExporter.export(audio: audio, to: url, format: formato, motor: motor)
            // item 3.1 do mapeamento de 22/12: ao lado do set, o XML do Rekordbox com um hot cue no começo de cada faixa
            let faixas = proj.tracklistDoRender
            if !faixas.isEmpty {
                let faixa = FaixaParaDJ(titulo: proj.nome, arquivo: url, duracao: audio.duracao, bpm: nil, tom: nil, primeiraBatida: nil,
                                        marcos: faixas.map { MarcoParaDJ(nome: "\($0.index). \($0.title)", inicio: $0.startTimeS) })
                let xml = url.deletingLastPathComponent().appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) (rekordbox).xml")
                try Data(XMLDoRekordbox.gerar([faixa], playlist: proj.nome).utf8).write(to: xml, options: .atomic)
                statusText = "Exportado para \(url.lastPathComponent), com o XML do Rekordbox ao lado."
            } else {
                statusText = "Exportado para \(url.lastPathComponent)."
            }
        } catch {
            mensagem = "Falha na exportação: \(error.localizedDescription)"
        }
    }

    func gerarPreviaFX(item: AutoMixLibraryItem, kind: EffectKind, durationBeats: Double) {
        guard let proj = setAtivo else { return }
        cancelarTarefa()
        isBusy = true
        let minha = geracao
        statusText = "Gerando prévia de \(kind.rawValue)…"
        let audioURL = repositorio.pasta(de: proj.id).appending(path: item.relativePath)
        let outURL = repositorio.pastaDeRenders(proj.id).appending(path: "fx_preview.wav")
        let bpm = item.bpm ?? 124.0

        activeTask = Task {
            defer { encerrar(minha) }
            do {
                let src = try await motor.decodificar(audioURL)
                let clip = try src.recorte(inicio: 0, fim: min(src.duracao, 10.0))
                let spec = try EffectSpec(kind: kind, atBeat: 0.0, durationBeats: durationBeats)
                let processed = try await motor.aplicarEfeitoDJ(clip, bpm: bpm, spec: spec)
                try await AutoMixExporter.export(audio: processed, to: outURL, format: .wav16, motor: motor)
                fxPreviewURL = outURL
                player.load(url: outURL, autoPlay: true)
                statusText = "Prévia pronta: \(kind.rawValue)"
            } catch {
                mensagem = "Erro ao aplicar efeito: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Revisor / Compositor LLM Unificado

    /// O aviso da primeira sessão do Claude no set: o do remix, o que o set manda e os remixes que ele cria.
    static let avisoDoClaude = AjustesDaQualidade.avisoDoClaude
        + " No AutoMix, vão a análise das faixas do set (sem áudio), os nomes dos arquivos, a Direção, o set e os nomes dos sons do Catálogo. Com "
        + "“Deixar o modelo criar remixes” ligado, a sessão do set pode abrir outras sessões do Claude, uma por remix, sem limite de quantidade: isso "
        + "gasta bem mais da sua cota."

    /// O "sim" ao aviso do Claude Code, no seletor do planejador do set; vale também para o remix (o sim dado no remix não vale para o set).
    func confirmarAvisoDoClaude() {
        estudio.ajustesDaQualidade.confirmarClaudeNoSet()
    }

    /// Por que o planejador escolhido não pode rodar.
    private struct PlanejadorIndisponivel: LocalizedError {
        let errorDescription: String?
    }

    /// O provedor das sessões de DJ para o planejador escolhido no set (o Automático resolvido pelas chaves no Keychain); `nil` é só as regras.
    /// A Meta usa o modelo e o esforço dos Ajustes, como no remix.
    private func provedorDJ() throws -> ProvedorDJ? {
        // o Keychain só é lido para o provedor escolhido (no Automático, a Meta só sem chave do Gemini)
        let temGemini = { !((try? self.cofreGemini.chave()) ?? "").isEmpty }
        let temMeta = { !((try? self.cofreMeta.chave()) ?? "").isEmpty }
        let escolhido: PlanejadorDoSet
        // no Automático, a chave do resolvido já foi conferida
        var conferida = false
        if planejador == .automatico {
            let gemini = temGemini()
            guard let resolvido = planejador.resolvido(temChaveGemini: gemini, temChaveMeta: !gemini && temMeta()) else { return nil }
            escolhido = resolvido
            conferida = true
        } else {
            escolhido = planejador
        }
        let ajustes = estudio.ajustesDaQualidade
        switch escolhido {
        case .geminiV2:
            guard conferida || temGemini() else { throw PlanejadorIndisponivel(errorDescription: "Configure a chave do Gemini em Ajustes ▸ Gemini para montar o set com o Gemini v2.") }
            return try .gemini(modelo: modeloGemini, nivel: nivelGemini, cofre: cofreGemini)
        case .meta:
            guard conferida || temMeta() else { throw PlanejadorIndisponivel(errorDescription: "Configure a chave da Meta em Ajustes ▸ Meta para montar o set com a Meta.") }
            return try .meta(modelo: ajustes.modeloMeta, esforco: ajustes.esforcoMeta, cofre: cofreMeta)
        case .claudeCode:
            guard ajustes.claudeNoSetConfirmado else {
                throw PlanejadorIndisponivel(errorDescription: "Confirme o aviso do Claude Code em Opções… (Planejador) antes de usá-lo no set.")
            }
            let caminho = ajustes.caminhoDoClaude.trimmingCharacters(in: .whitespacesAndNewlines)
            let localizador = LocalizadorDoClaudeCode(configurado: caminho.isEmpty ? nil : caminho)
            let executavel = try localizador.localizarOuFalhar()
            return .claudeCode(modelo: ajustes.modeloClaude, esforco: ajustes.esforcoClaude, executavel: executavel,
                               conferirAntes: { _ = try await localizador.conferir(executavel) })
        case .automatico:
            return nil
        }
    }

    /// O que a sessão do modelo recebe além do plano: a biblioteca e, com os remixes permitidos, quem os cria. Sem o separador instalado, a sessão
    /// segue sem remixes e a frase diz o que falta: nada é baixado sem o sim do usuário.
    private func recursosDoDJ(_ setID: UUID) async -> (RecursosDoDJ, String?) {
        let doSet = setAtivo?.id == setID ? setAtivo : nil
        var recursos = RecursosDoDJ(biblioteca: doSet?.library ?? [], renderizador: renderizador(setID), achadosDoRender: doSet?.lastRenderAudit ?? [])
        // sem o Catálogo, a sessão segue sem as camadas de loop
        if opcoesDoSet.allowLoops, let sons = try? await pipeline.sonsDoSet(estudio.ajustesDaQualidade.timbres) {
            recursos.sons = sons.vazio ? nil : sons
        }
        guard opcoesDoSet.allowRemixes else { return (recursos, nil) }
        guard await pipeline.separadorInstalado(separador) else {
            return (recursos, "Sem remixes: o separador escolhido não está instalado. Baixe-o em Ajustes ▸ Modelos ou escolha outro em Opções….")
        }
        var opcoes = estudio.opcoesParaOSet(separador: separador)
        opcoes.planejador = switch planejador {
        case .claudeCode: .claudeCode
        case .meta: .meta
        case .geminiV2: .geminiV2
        // o Automático usa a Meta só sem a chave do Gemini, como em `provedorDJ`
        case .automatico: ((try? cofreGemini.chave()) ?? "").isEmpty ? .meta : .geminiV2
        }
        opcoes.modelo = modeloGemini
        opcoes.nivel = nivelGemini
        let estudio = self.estudio
        recursos.remixador = RemixadorDoSet(
            pipeline: pipeline, sets: repositorio, setID: setID, opcoes: opcoes, separarNaAnalise: separarStems,
            executarJob: { acao, projeto, opcoes, informar in
                try await estudio.executarParaOSet(acao, projeto: projeto, opcoes: opcoes, aoInformar: informar)
            },
            aoCriarProjeto: { [weak self] projeto, faixa in await self?.vincular(projeto, setID, faixa) },
            aoApagarProjeto: { [weak self] projeto in await self?.desvincular(projeto) },
            registrar: { [weak self] item, analise in try await self?.registrarRemix(item, analise, em: setID) })
        return (recursos, nil)
    }

    private func novaEquipe(_ provedor: ProvedorDJ, set: UUID, direcao: String, geracao minha: Int) -> EquipeDeAjudantes {
        let ajustes = estudio.ajustesDaQualidade
        let nova = EquipeDeAjudantes(provedor: provedor, limites: ajustes.ajudantes, orcamentoDoRemix: ajustes.orcamentoV2, direcao: direcao) { [weak self] estado in
            Task { @MainActor in
                guard let self, self.geracao == minha, self.setAtivo?.id == set else { return }
                self.ajudantes = estado
            }
        }
        equipe = nova
        doSetDosAjudantes = set
        return nova
    }

    func cancelarAjudante(_ id: RetratoDoAjudante.ID) {
        guard let equipe else { return }
        Task { await equipe.cancelar(id) }
    }

    private func vincular(_ projeto: Projeto.ID, _ setID: UUID, _ faixa: AutoMixLibraryItem) async {
        aoCriarRemix(projeto, setID, faixa)
        await estudio.recarregar()
    }

    @ObservationIgnored var aoApagarRemix: (Projeto.ID) -> Void = { _ in }

    private func desvincular(_ projeto: Projeto.ID) async {
        aoApagarRemix(projeto)
        await estudio.esquecerProjetoRemovido(projeto)
    }

    /// O remix pronto entra na biblioteca. Primeiro na memória, para nenhuma gravação do set aberto o apagar do disco; depois no disco.
    private func registrarRemix(_ item: AutoMixLibraryItem, _ analise: AutoMixTrackAnalysis, em setID: UUID) async throws {
        if setAtivo?.id == setID {
            setAtivo?.library.append(item)
            for chave in [item.id, item.relativePath, repositorio.pasta(de: setID).appending(path: item.relativePath).path] { analyses[chave] = analise }
        }
        do {
            _ = try await repositorio.acrescentar(item, em: setID)
        } catch {
            if setAtivo?.id == setID { setAtivo?.library.removeAll { $0.id == item.id } }
            throw error
        }
        await recarregarSets()
    }

    func revisarComIA(direcao: String? = nil) {
        guard let proj = setAtivo, let plan = proj.plan else { return }
        let provedor: ProvedorDJ
        do {
            guard let p = try provedorDJ() else {
                mensagem = "Configure uma chave do Gemini ou da Meta em Ajustes para usar o Revisor/Compositor IA."
                return
            }
            provedor = p
        } catch {
            mensagem = error.localizedDescription
            return
        }
        cancelarTarefa()
        isBusy = true
        let minha = geracao
        let rotulo = provedor.rotulo
        let acao = direcao == nil ? "Revisor IA analisando o set" : "Compositor IA reestruturando o set"
        statusText = "\(acao) (\(rotulo))…"
        let opts = opcoesDoSet.planOptions(baseDir: repositorio.pasta(de: proj.id))
        let orcamento = estudio.ajustesDaQualidade.orcamentoV2.limitado.doSet
        let informar: @Sendable (String) -> Void = { info in
            Task { @MainActor [weak self] in
                guard let self, self.geracao == minha else { return }
                self.statusText = "\(acao) (\(rotulo)): \(info)"
            }
        }

        activeTask = Task {
            defer { encerrar(minha) }
            do {
                let service = AutoMixReviewerService(provedor: provedor, orcamento: orcamento)
                let (recursos, semRemix) = await recursosDoDJ(proj.id)
                let report: ReviewReport
                if let direcao, !direcao.trimmingCharacters(in: .whitespaces).isEmpty {
                    report = try await service.compose(plan: plan, analyses: analyses, direction: direcao, opcoes: opts, recursos: recursos, aoInformar: informar)
                } else {
                    report = try await service.review(plan: plan, analyses: analyses, opcoes: opts, recursos: recursos, aoInformar: informar)
                }
                try Task.checkCancellation()
                guard setAtivo?.id == proj.id else { return }
                pendingReview = report.pendingReview
                pendingMarkdown = report.markdown
                statusText = "Revisão IA pronta para conferência." + (semRemix.map { " \($0)" } ?? "")
            } catch is CancellationError {
                statusText = "Revisão IA cancelada."
            } catch {
                mensagem = "Falha na revisão IA: \(error.localizedDescription)"
            }
        }
    }

    func aplicarRevisaoPendente() async {
        guard let proj = setAtivo, let curPlan = proj.plan, let pending = pendingReview else { return }
        do {
            let applied = try AutoMixReviewerService.applyPendingReview(pending, currentPlan: curPlan)
            let storage = ReviewStorage(directory: repositorio.pastaDeRevisoes(proj.id))
            _ = try? storage.record(review: pending, accepted: true, markdown: pendingMarkdown)
            reviewHistory = storage.loadHistory()
            pendingReview = nil
            await atualizarPlano(applied)
            statusText = "Revisão IA aplicada."
        } catch {
            mensagem = error.localizedDescription
        }
    }

    func descartarRevisaoPendente() {
        if let proj = setAtivo, let pending = pendingReview {
            let storage = ReviewStorage(directory: repositorio.pastaDeRevisoes(proj.id))
            _ = try? storage.record(review: pending, accepted: false, markdown: pendingMarkdown)
            reviewHistory = storage.loadHistory()
        }
        pendingReview = nil
    }

    private func encerrar(_ tarefa: Int) {
        guard tarefa == geracao else { return }
        analisandoBiblioteca = false
        isBusy = false
        activeTask = nil
    }

    func cancelarTarefa() {
        geracao += 1
        // só a montagem em curso: a lista de uma que terminou fica até a próxima
        if isBusy, equipe != nil { (ajudantes, equipe) = (nil, nil) }
        activeTask?.cancel()
        activeTask = nil
        if analisandoBiblioteca {
            analisandoBiblioteca = false
            progress = 0
            statusText = "Análise cancelada."
        }
        isBusy = false
    }
}
