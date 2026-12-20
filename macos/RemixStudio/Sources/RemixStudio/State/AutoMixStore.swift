import Foundation
import Observation
import RemixCore

public enum AutoMixTab: String, CaseIterable, Identifiable, Sendable {
    case library = "Biblioteca"
    case mix = "Mix"
    case console = "Console DJ"
    case camelot = "Camelot"
    case fxLab = "FX Lab"
    case yaml = "Roteiro"
    case export = "Exportar"

    public var id: String { rawValue }
    public var systemImage: String {
        switch self {
        case .library: return "music.note.list"
        case .mix: return "slider.horizontal.3"
        case .console: return "hifispeaker.2"
        case .camelot: return "dial.medium"
        case .fxLab: return "waveform.badge.magnifyingglass"
        case .yaml: return "doc.text"
        case .export: return "square.and.arrow.up"
        }
    }
}

/// Estado central `@Observable @MainActor` dos projetos `.set` (AutoMix multi-faixa), 100% in-process (zero HTTP/Python).
@MainActor
@Observable
final class AutoMixStore {
    let motor: MotorNativo
    let repositorio: RepositorioDeSetsEmDisco
    let styleLearner: StyleLearner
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
    var yamlText: String = ""

    var undoStack = UndoStack<MixPlan>()
    var isBusy: Bool = false
    var statusText: String = ""
    var progress: Double = 0.0
    var mensagem: String?
    var lastWaveformRGB: WaveformRGB?
    var fxPreviewURL: URL?

    private var activeTask: Task<Void, Never>?

    init(
        motor: MotorNativo,
        raizSets: URL = RepositorioDeSetsEmDisco.raizPadrao,
        cofreGemini: any CofreDeChaves = CofreDeChavesKeychain(),
        cofreMeta: any CofreDeChavesMeta = CofreDeChavesMetaKeychain()
    ) {
        self.motor = motor
        self.repositorio = RepositorioDeSetsEmDisco(raiz: raizSets)
        self.styleLearner = StyleLearner(trainingDir: raizSets.appending(path: "_StyleLearner", directoryHint: .isDirectory))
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
        guard let id else {
            setAtivo = nil; analyses = [:]; audit = nil; yamlText = ""; return
        }
        do {
            let proj = try await repositorio.carregar(id)
            setAtivo = proj
            undoStack.clear()
            pendingReview = nil
            pendingMarkdown = ""
            await carregarAnalises(de: proj)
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
        guard var proj = try? await repositorio.carregar(id) else { return }
        let clean = novoNome.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        proj.nome = clean
        try? await repositorio.salvar(proj)
        if setAtivo?.id == id { setAtivo = proj }
        await recarregarSets()
    }

    func apagarSet(_ id: UUID) async {
        try? await repositorio.apagar(id)
        if setAtivo?.id == id {
            setAtivo = nil; analyses = [:]; audit = nil; yamlText = ""
        }
        await recarregarSets()
    }

    // MARK: - Ponte .remix -> .set

    func importarRemixNoSet(remixWAV: URL, titulo: String, bpm: Double?, key: String?, setID: UUID) async {
        do {
            let proj = try await repositorio.importarAudio(remixWAV, em: setID, sourceRemixID: titulo, bpm: bpm, key: key)
            await recarregarSets()
            if setAtivo?.id == setID { setAtivo = proj }
            statusText = "Remix “\(titulo)” enviado para o set “\(proj.nome)”."
        } catch {
            mensagem = "Erro ao enviar remix para o set: \(error.localizedDescription)"
        }
    }

    // MARK: - Biblioteca e Análise Nativa

    func importarAudios(_ urls: [URL]) async {
        guard let set = setAtivo else { return }
        do {
            var current = set
            for url in urls where url.isFileURL {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                current = try await repositorio.importarAudio(url, em: set.id)
            }
            setAtivo = current
            await recarregarSets()
        } catch {
            mensagem = "Falha ao importar faixas: \(error.localizedDescription)"
        }
    }

    func analisarBiblioteca() {
        guard var proj = setAtivo else { return }
        cancelarTarefa()
        isBusy = true
        progress = 0.0
        statusText = "Analisando faixas…"
        let setID = proj.id
        let baseDir = repositorio.pasta(de: setID)
        let anaDir = repositorio.pastaDeAnalises(setID)

        activeTask = Task {
            defer { isBusy = false; activeTask = nil }
            let total = Double(max(1, proj.library.count))
            for i in proj.library.indices {
                if Task.isCancelled { statusText = "Análise cancelada"; return }
                let item = proj.library[i]
                let audioURL = baseDir.appending(path: item.relativePath)
                let cacheURL = anaDir.appending(path: "\(item.id).analysis.json")
                statusText = "Analisando \(item.filename) (\(i + 1)/\(proj.library.count))…"
                do {
                    let ana: AutoMixTrackAnalysis
                    if let data = try? Data(contentsOf: cacheURL),
                       let cached = try? JSONDecoder().decode(AutoMixTrackAnalysis.self, from: data) {
                        ana = cached
                    } else {
                        let audio = try await motor.decodificar(audioURL)
                        ana = try await AutoMixTrackAnalyzer.analisarAudio(audio, file: audioURL.path, motor: motor)
                        try? FileManager.default.createDirectory(at: anaDir, withIntermediateDirectories: true)
                        if let enc = try? JSONEncoder().encode(ana) {
                            try? enc.write(to: cacheURL, options: .atomic)
                        }
                    }
                    analyses[item.id] = ana
                    analyses[item.relativePath] = ana
                    analyses[audioURL.path] = ana
                    proj.library[i].bpm = (ana.bpm * 100).rounded() / 100
                    proj.library[i].key = ana.key.camelot
                    proj.library[i].lufs = (ana.lufs * 100).rounded() / 100
                    proj.library[i].durationS = ana.duration
                    proj.library[i].analysisRelativePath = "analises/\(item.id).analysis.json"
                } catch {
                    mensagem = "Erro ao analisar \(item.filename): \(error.localizedDescription)"
                }
                progress = Double(i + 1) / total
            }
            try? await repositorio.salvar(proj)
            setAtivo = proj
            statusText = "Análise concluída (\(proj.library.count) faixas)."
        }
    }

    private func carregarAnalises(de proj: AutoMixSetProject) async {
        analyses.removeAll()
        let base = repositorio.pasta(de: proj.id)
        let dec = JSONDecoder()
        for item in proj.library {
            guard let rel = item.analysisRelativePath else { continue }
            let url = base.appending(path: rel)
            if let data = try? Data(contentsOf: url),
               let ana = try? dec.decode(AutoMixTrackAnalysis.self, from: data) {
                analyses[item.id] = ana
                analyses[item.relativePath] = ana
                analyses[base.appending(path: item.relativePath).path] = ana
            }
        }
    }

    // MARK: - Planejador v2, Edição, Undo/Redo e StyleLearner

    func planejarSet(options: PlanOptions = PlanOptions(dryRun: false)) {
        guard var proj = setAtivo else { return }
        let anaList: [AutoMixTrackAnalysis] = proj.library.compactMap { analyses[$0.id] }
        guard !anaList.isEmpty else {
            mensagem = "Analise pelo menos uma faixa antes de planejar o set."
            return
        }
        cancelarTarefa()
        isBusy = true
        progress = 0.1
        statusText = "Planejando set com motor v2…"
        var opts = options
        opts.baseDir = repositorio.pasta(de: proj.id)
        opts.styleModel = styleLearner.currentModel()

        activeTask = Task {
            defer { isBusy = false; activeTask = nil }
            do {
                let planner = AutoMixPlannerV2(motor: motor)
                let outcome = try await planner.planSet(analyses: anaList, options: opts)
                if let old = proj.plan { undoStack.record(previous: old) }
                proj.plan = outcome.plan
                try await repositorio.salvar(proj)
                setAtivo = proj
                atualizarDerivados(do: proj)
                activeTab = .mix
                progress = 1.0
                statusText = "Plano v2 pronto (\(outcome.plan.tracks.count) faixas)."
            } catch {
                mensagem = "Falha ao planejar set: \(error.localizedDescription)"
            }
        }
    }

    func atualizarPlano(_ newPlan: MixPlan, aprenderEdicao: Bool = false) async {
        guard var proj = setAtivo else { return }
        if let old = proj.plan {
            undoStack.record(previous: old)
            if aprenderEdicao {
                styleLearner.learnFromPlanEdit(oldPlan: old, newPlan: newPlan, analyses: analyses)
            }
        }
        proj.plan = newPlan
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.salvar(proj)
    }

    func undo() async {
        guard var proj = setAtivo, let cur = proj.plan, let prev = undoStack.undo(current: cur) else { return }
        proj.plan = prev
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.salvar(proj)
    }

    func redo() async {
        guard var proj = setAtivo, let cur = proj.plan, let next = undoStack.redo(current: cur) else { return }
        proj.plan = next
        setAtivo = proj
        atualizarDerivados(do: proj)
        try? await repositorio.salvar(proj)
    }

    func aplicarYAML(_ texto: String) async {
        do {
            let parsed = try MixPlanYAML.load(texto)
            await atualizarPlano(parsed, aprenderEdicao: true)
            statusText = "Roteiro YAML aplicado com sucesso."
        } catch {
            mensagem = "YAML inválido: \(error.localizedDescription)"
        }
    }

    func registrarVotoAB(vencedor: TransitionStyle, perdedor: TransitionStyle, transitionIndex: Int) {
        guard let plan = setAtivo?.plan, transitionIndex >= 0 && transitionIndex < plan.transitions.count else { return }
        let ea = plan.tracks[transitionIndex]
        let eb = plan.tracks[transitionIndex + 1]
        let z: [Double]
        if let aa = analyses[ea.id] ?? analyses[ea.file], let ab = analyses[eb.id] ?? analyses[eb.file] {
            let scale = tempoScaleFor(bpmA: ea.bpm, bpmB: eb.bpm)
            z = StylePreferenceFeatures.transitionFeatures(
                aa, ab, cueOutA: ea.cueOut, cueInB: eb.cueIn, nBeats: plan.transitions[transitionIndex].beats,
                bpmA: ea.bpm, bpmB: eb.bpm * scale, shiftA: ea.pitchShiftSemitones, shiftB: eb.pitchShiftSemitones
            ).features
        } else {
            z = StylePreferenceFeatures.encode(stretchCost: 0.02, vocalOverlap: 0.05, percAvg: 0.5, energyJump: 0.0, hasLoopOut: false, camelotScore: 0.85)
        }
        styleLearner.recordVote(winner: vencedor, loser: perdedor, features: z, window: "\(ea.id)->\(eb.id)")
        statusText = "Voto registrado: \(vencedor.rawValue) > \(perdedor.rawValue)."
    }

    private func atualizarDerivados(do proj: AutoMixSetProject) {
        if let plan = proj.plan {
            audit = MixAuditor.audit(plan: plan, analyses: analyses)
            yamlText = (try? MixPlanYAML.dump(plan)) ?? ""
        } else {
            audit = nil
            yamlText = ""
        }
    }

    // MARK: - Render & Export

    func renderizarSet() {
        guard var proj = setAtivo, let plan = proj.plan else { return }
        cancelarTarefa()
        isBusy = true
        progress = 0.0
        statusText = "Renderizando set v2…"
        let base = repositorio.pasta(de: proj.id)
        let rendersDir = repositorio.pastaDeRenders(proj.id)

        activeTask = Task {
            defer { isBusy = false; activeTask = nil }
            do {
                var audios: [AudioNativo] = []
                var grids: [BeatGrid] = []
                for entry in plan.tracks {
                    let fullURL = entry.file.hasPrefix("/") ? URL(fileURLWithPath: entry.file) : base.appending(path: entry.file)
                    let audio = try await motor.decodificar(fullURL)
                    audios.append(audio)
                    if let ana = analyses[entry.id] ?? analyses[entry.file] {
                        grids.append(ana.grid)
                    } else {
                        grids.append(try BeatGrid.regular(bpm: entry.bpm, count: max(entry.cueOut + 16, 64)))
                    }
                }
                let renderer = AutoMixRendererV2(motor: motor)
                let storeRef = self
                let res = try await renderer.renderSet(plan: plan, audios: audios, grids: grids, highQuality: true) { pct, msg in
                    Task { @MainActor in storeRef.progress = pct; storeRef.statusText = msg }
                }
                let outURL = rendersDir.appending(path: "set_latest.wav")
                try AutoMixExporter.export(audio: res.audio, to: outURL, format: .wav24)
                proj.lastRenderRelativePath = "renders/set_latest.wav"
                proj.lastRenderTrackOffsetsS = res.trackOffsetsS
                proj.lastRenderLUFS = res.lufs
                proj.lastRenderTruePeakDB = res.truePeakDB
                try await repositorio.salvar(proj)
                setAtivo = proj
                lastWaveformRGB = res.waveformRGB
                player.load(url: outURL, autoPlay: false)
                statusText = String(format: "Render pronto · %.1f LUFS · %.2f dBTP", res.lufs, res.truePeakDB)
            } catch is CancellationError {
                statusText = "Render cancelado"
            } catch {
                mensagem = "Erro no render: \(error.localizedDescription)"
            }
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
            try AutoMixExporter.export(audio: audio, to: url, format: formato)
            statusText = "Exportado para \(url.lastPathComponent)."
        } catch {
            mensagem = "Falha na exportação: \(error.localizedDescription)"
        }
    }

    func gerarPreviaFX(item: AutoMixLibraryItem, kind: EffectKind, durationBeats: Double) {
        guard let proj = setAtivo else { return }
        cancelarTarefa()
        isBusy = true
        statusText = "Gerando prévia de \(kind.rawValue)…"
        let audioURL = repositorio.pasta(de: proj.id).appending(path: item.relativePath)
        let outURL = repositorio.pastaDeRenders(proj.id).appending(path: "fx_preview.wav")
        let bpm = item.bpm ?? 124.0

        activeTask = Task {
            defer { isBusy = false; activeTask = nil }
            do {
                let src = try await motor.decodificar(audioURL)
                let clipLen = min(src.amostras, Int(src.taxa * 10.0))
                let clip = try DeckAudioOps.slice(src, startSample: 0, endSample: clipLen)
                let spec = try EffectSpec(kind: kind, atBeat: 0.0, durationBeats: durationBeats)
                let processed = try await motor.aplicarEfeitoDJ(clip, bpm: bpm, spec: spec)
                try AutoMixExporter.export(audio: processed, to: outURL, format: .wav16)
                fxPreviewURL = outURL
                player.load(url: outURL, autoPlay: true)
                statusText = "Prévia pronta: \(kind.rawValue)"
            } catch {
                mensagem = "Erro ao aplicar efeito: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Revisor / Compositor LLM Unificado

    private func makeLLMClient() -> (any AutoMixLLMClient)? {
        if let key = try? cofreGemini.chave(), !key.isEmpty {
            let cofre = cofreGemini
            return GeminiAutoMixLLMClient(apiKeyProvider: { try? cofre.chave() })
        }
        if let key = try? cofreMeta.chave(), !key.isEmpty {
            let cofre = cofreMeta
            return MetaAutoMixLLMClient(apiKeyProvider: { try? cofre.chave() })
        }
        return nil
    }

    func revisarComIA(direcao: String? = nil) {
        guard let proj = setAtivo, let plan = proj.plan else { return }
        guard let client = makeLLMClient() else {
            mensagem = "Configure uma chave do Gemini ou Meta em Ajustes para usar o Revisor/Compositor IA."
            return
        }
        cancelarTarefa()
        isBusy = true
        statusText = direcao == nil ? "Revisor IA analisando o set…" : "Compositor IA reestruturando o set…"

        activeTask = Task {
            defer { isBusy = false; activeTask = nil }
            do {
                let service = AutoMixReviewerService(client: client)
                let report: ReviewReport
                if let direcao, !direcao.trimmingCharacters(in: .whitespaces).isEmpty {
                    report = try await service.compose(plan: plan, analyses: analyses, direction: direcao)
                } else {
                    report = try await service.review(plan: plan, analyses: analyses)
                }
                pendingReview = report.pendingReview
                pendingMarkdown = report.markdown
                statusText = "Revisão IA pronta para conferência."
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
            await atualizarPlano(applied, aprenderEdicao: false)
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

    func cancelarTarefa() {
        activeTask?.cancel()
        activeTask = nil
        isBusy = false
    }
}
