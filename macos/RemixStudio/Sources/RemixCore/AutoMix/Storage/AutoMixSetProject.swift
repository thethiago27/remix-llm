import Foundation

public struct AutoMixLibraryItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public var filename: String
    public var relativePath: String
    public var bpm: Double?
    public var key: String?
    public var lufs: Double?
    public var durationS: Double?
    public var analysisRelativePath: String?
    public var sourceRemixID: String?
    public var addedAt: Date
    /// Um remix que o modelo do set criou: o id da faixa de origem na biblioteca e o pedido que ele escreveu.
    public var remixOf: String?
    public var remixBrief: String?

    /// As versões da mesma música (a original e os remixes dela) têm a mesma família: só uma entra no set base.
    public var family: String { remixOf ?? id }

    public init(
        id: String = UUID().uuidString,
        filename: String,
        relativePath: String,
        bpm: Double? = nil,
        key: String? = nil,
        lufs: Double? = nil,
        durationS: Double? = nil,
        analysisRelativePath: String? = nil,
        sourceRemixID: String? = nil,
        addedAt: Date = Date(),
        remixOf: String? = nil,
        remixBrief: String? = nil
    ) {
        self.id = id
        self.filename = filename
        self.relativePath = relativePath
        self.bpm = bpm
        self.key = key
        self.lufs = lufs
        self.durationS = durationS
        self.analysisRelativePath = analysisRelativePath
        self.sourceRemixID = sourceRemixID
        self.addedAt = addedAt
        self.remixOf = remixOf
        self.remixBrief = remixBrief
    }
}

/// Projeto `.set` (AutoMix multi-faixa), persistido separadamente de `projeto.json` (`.remix` 100% intacto).
public struct AutoMixSetProject: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var nome: String
    public var createdAt: Date
    public var updatedAt: Date
    public var library: [AutoMixLibraryItem]
    public var plan: MixPlan? {
        didSet {
            guard lastRenderRelativePath != nil || lastRenderTrackOffsetsS != nil || lastRenderLUFS != nil || lastRenderTruePeakDB != nil
                || lastRenderAudit != nil,
                  plan != oldValue else { return }
            // Parâmetros de FX como 160.0 podem voltar do JSON como 160, com a mesma revisão.
            if let plan, let oldValue {
                let revisao = AutoMixPlanRevision.hash(of: plan)
                if revisao != "invalid", revisao == AutoMixPlanRevision.hash(of: oldValue) { return }
            }
            // O WAV e a tracklist pertencem à mesma versão do plano.
            lastRenderRelativePath = nil
            lastRenderTrackOffsetsS = nil
            lastRenderLUFS = nil
            lastRenderTruePeakDB = nil
            lastRenderAudit = nil
        }
    }
    public var lastRenderRelativePath: String?
    public var lastRenderTrackOffsetsS: [Double]?
    public var lastRenderLUFS: Double?
    public var lastRenderTruePeakDB: Double?
    /// O que a medição do último render achou (`AuditoriaDoRender`); `nil` num render de antes dela.
    public var lastRenderAudit: [AuditIssue]?
    /// O planejador escolhido na folha de criação (`nil` é o Automático), o modelo e o nível do Gemini v2 (`nil` é o padrão do catálogo),
    /// a Direção em texto livre e as opções da folha (`nil` num set antigo: `OpcoesDoSet(master:)`).
    public var planejador: PlanejadorDoSet?
    public var modeloGemini: String?
    public var nivelGemini: NivelDeRaciocinio?
    public var direcao: String?
    public var opcoesDoPlanejador: OpcoesDoSet?
    /// A separação na análise e o separador escolhidos para este set (`nil` num set antigo).
    public var separarStems: Bool?
    public var separadorDeStems: TipoDeSeparador?

    public init(
        id: UUID = UUID(),
        nome: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        library: [AutoMixLibraryItem] = [],
        plan: MixPlan? = nil,
        lastRenderRelativePath: String? = nil,
        lastRenderTrackOffsetsS: [Double]? = nil,
        lastRenderLUFS: Double? = nil,
        lastRenderTruePeakDB: Double? = nil,
        planejador: PlanejadorDoSet? = nil,
        modeloGemini: String? = nil,
        nivelGemini: NivelDeRaciocinio? = nil,
        direcao: String? = nil,
        opcoesDoPlanejador: OpcoesDoSet? = nil
    ) {
        self.id = id
        self.nome = nome
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.library = library
        self.plan = plan
        self.lastRenderRelativePath = lastRenderRelativePath
        self.lastRenderTrackOffsetsS = lastRenderTrackOffsetsS
        self.lastRenderLUFS = lastRenderLUFS
        self.lastRenderTruePeakDB = lastRenderTruePeakDB
        self.planejador = planejador
        self.modeloGemini = modeloGemini
        self.nivelGemini = nivelGemini
        self.direcao = direcao
        self.opcoesDoPlanejador = opcoesDoPlanejador
    }

    /// As faixas do próximo set base, uma por família: a versão que já está no plano; senão, a primeira da biblioteca (a original).
    public var faixasDoSetBase: [AutoMixLibraryItem] {
        let noPlano = Set((plan?.tracks ?? []).map { URL(fileURLWithPath: $0.file).lastPathComponent })
        var escolhida: [String: AutoMixLibraryItem] = [:]
        for item in library {
            let atual = escolhida[item.family]
            let doPlano = noPlano.contains(item.filename)
            if atual == nil || (doPlano && !noPlano.contains(atual!.filename)) { escolhida[item.family] = item }
        }
        return library.filter { escolhida[$0.family]?.id == $0.id }
    }

    /// As opções da folha, ou as derivadas do plano num set antigo.
    public var opcoesEfetivas: OpcoesDoSet {
        opcoesDoPlanejador ?? plan.map { OpcoesDoSet(master: $0.master) } ?? OpcoesDoSet()
    }

    /// A biblioteca pode ter mudado desde o início da análise. Só atualiza as medições das faixas que ainda existem.
    public mutating func aplicarAnalises(_ resultados: [String: AutoMixTrackAnalysis]) {
        for indice in library.indices {
            let id = library[indice].id
            guard let analise = resultados[id] else { continue }
            library[indice].bpm = (analise.bpm * 100).rounded() / 100
            library[indice].key = analise.key.camelot
            library[indice].lufs = (analise.lufs * 100).rounded() / 100
            library[indice].durationS = analise.duration
            library[indice].analysisRelativePath = "analises/\(id).analysis.json"
        }
    }
}

/// Repositório em disco de projetos `.set` em `~/Library/Application Support/RemixStudio/Sets/<uuid>/`.
public actor RepositorioDeSetsEmDisco {
    public nonisolated let raiz: URL

    public static var raizPadrao: URL {
        URL.applicationSupportDirectory.appending(path: "RemixStudio/Sets", directoryHint: .isDirectory)
    }

    public init(raiz: URL = RepositorioDeSetsEmDisco.raizPadrao) {
        self.raiz = raiz
    }

    public nonisolated func pasta(de id: UUID) -> URL {
        raiz.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public nonisolated func arquivoDoSet(_ id: UUID) -> URL {
        pasta(de: id).appending(path: "set.json")
    }


    public nonisolated func pastaDeAudio(_ id: UUID) -> URL {
        pasta(de: id).appending(path: "audio", directoryHint: .isDirectory)
    }

    public nonisolated func pastaDeAnalises(_ id: UUID) -> URL {
        pasta(de: id).appending(path: "analises", directoryHint: .isDirectory)
    }

    public nonisolated func pastaDeRenders(_ id: UUID) -> URL {
        pasta(de: id).appending(path: "renders", directoryHint: .isDirectory)
    }

    public nonisolated func pastaDeRevisoes(_ id: UUID) -> URL {
        pasta(de: id).appending(path: "revisoes", directoryHint: .isDirectory)
    }

    public func listar() throws -> [AutoMixSetProject] {
        guard FileManager.default.fileExists(atPath: raiz.path) else { return [] }
        let dirs = try FileManager.default.contentsOfDirectory(at: raiz, includingPropertiesForKeys: nil)
        let dec = JSONDecoder()
        var out: [AutoMixSetProject] = []
        for dir in dirs {
            let file = dir.appending(path: "set.json")
            guard let data = try? Data(contentsOf: file),
                  let set = try? dec.decode(AutoMixSetProject.self, from: data) else { continue }
            out.append(set)
        }
        return out.sorted { $0.updatedAt > $1.updatedAt }
    }

    public func criar(nome: String) throws -> AutoMixSetProject {
        let proj = AutoMixSetProject(nome: nome)
        let dir = pasta(de: proj.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pastaDeAudio(proj.id), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pastaDeAnalises(proj.id), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pastaDeRenders(proj.id), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pastaDeRevisoes(proj.id), withIntermediateDirectories: true)
        try salvar(proj)
        return proj
    }

    public func carregar(_ id: UUID) throws -> AutoMixSetProject {
        let data = try Data(contentsOf: arquivoDoSet(id))
        return try JSONDecoder().decode(AutoMixSetProject.self, from: data)
    }

    public func salvar(_ projeto: AutoMixSetProject) throws {
        var copy = projeto
        copy.updatedAt = Date()
        // Só criar(nome:) cria a pasta do set. Uma gravação tardia não pode ocupar o destino do Desfazer.
        let data = try JSONEncoder().encode(copy)
        try data.write(to: arquivoDoSet(copy.id), options: .atomic)
    }

    /// Lê, altera e grava sem suspender no meio, inclusive quando a análise e uma importação terminam juntas.
    public func atualizar(_ id: UUID, _ mudar: @Sendable (inout AutoMixSetProject) throws -> Void) throws {
        var projeto = try carregar(id)
        try mudar(&projeto)
        try salvar(projeto)
    }

    public func apagar(_ id: UUID) throws {
        let dir = pasta(de: id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    /// Manda a pasta do set para o Lixo do Finder e devolve onde ela foi parar, para o Desfazer (item 4.6 do mapeamento de 22/12).
    public func moverParaOLixo(_ id: UUID) throws -> URL? {
        let dir = pasta(de: id)
        guard FileManager.default.fileExists(atPath: dir.path) else { return nil }
        return try Lixo.mover(dir)
    }

    /// Devolve do Lixo a pasta de um set mandado para lá por `moverParaOLixo`.
    public func restaurarDoLixo(_ noLixo: URL, id: UUID) throws {
        try Lixo.restaurar(noLixo, para: pasta(de: id))
    }

    /// Copia um áudio para a pasta do set com o nome dado (com um número, se já existir), sem mexer no `set.json`.
    public func copiarAudio(_ url: URL, nome: String, em id: UUID) throws -> URL {
        let audioDir = pastaDeAudio(id)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let limpo = nome.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        var destino = audioDir.appending(path: "\(limpo).\(url.pathExtension)")
        var n = 1
        while FileManager.default.fileExists(atPath: destino.path) {
            destino = audioDir.appending(path: "\(limpo)_\(n).\(url.pathExtension)")
            n += 1
        }
        try FileManager.default.copyItem(at: url, to: destino)
        return destino
    }

    /// Acrescenta uma faixa pronta à biblioteca gravada em disco.
    public func acrescentar(_ item: AutoMixLibraryItem, em id: UUID) throws -> AutoMixSetProject {
        var proj = try carregar(id)
        if !proj.library.contains(where: { $0.id == item.id }) { proj.library.append(item) }
        try salvar(proj)
        return proj
    }

    public func importarAudio(_ url: URL, em id: UUID, sourceRemixID: String? = nil, bpm: Double? = nil, key: String? = nil) throws -> AutoMixSetProject {
        var proj = try carregar(id)
        let audioDir = pastaDeAudio(id)
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let originalName = url.lastPathComponent
        var destName = originalName
        var counter = 1
        while FileManager.default.fileExists(atPath: audioDir.appending(path: destName).path) {
            let stem = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            destName = "\(stem)_\(counter).\(ext)"
            counter += 1
        }
        let destURL = audioDir.appending(path: destName)
        try FileManager.default.copyItem(at: url, to: destURL)
        let item = AutoMixLibraryItem(
            filename: destName,
            relativePath: "audio/\(destName)",
            bpm: bpm,
            key: key,
            sourceRemixID: sourceRemixID
        )
        proj.library.append(item)
        try salvar(proj)
        return proj
    }
}
