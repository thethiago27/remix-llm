import Foundation

// Componente 8 (importação) e Requisito 34: traz os dados do remix-llm em Python (`.stems/`) para os caches e os projetos do app.
// Os arquivos grandes são copiados com `FileManager.copyItem`, que no APFS clona (não ocupa espaço até alguém mudar o arquivo).

public struct ItemPulado: Sendable, Hashable {
    public let item: String
    public let motivo: String

    public init(item: String, motivo: String) {
        self.item = item
        self.motivo = motivo
    }
}

/// Um job que não diz a música: a candidata mais parecida espera a confirmação do usuário.
public struct JobPendente: Sendable, Equatable {
    public let job: String
    public let candidata: Projeto.ID?
    public let semelhanca: Double
    /// A semelhança com cada projeto candidato (0 a 1).
    public let semelhancas: [Projeto.ID: Double]
}

public struct ResultadoDaImportacao: Sendable {
    public var stemsCopiados: [String] = []
    public var projetosCriados: [Projeto.ID] = []
    public var jobsImportados: [String] = []
    public var pendentes: [JobPendente] = []
    public var pulados: [ItemPulado] = []
}

public struct ImportacaoPython: Sendable {
    public typealias Analisador = @Sendable (Projeto) async throws -> (Analise, Set<String>)
    /// A semelhança (0 a 1) entre o render salvo do job e um render curto do plano do job na música do projeto.
    public typealias Comparador = @Sendable (_ job: String, _ candidata: Projeto) async throws -> Double

    /// Os jobs de 27/11, a primeira linha de base do A/B (Componente 13): job → chave da música (`separacao._chave_cache`).
    public static let jobsDe27DeNovembro = [
        "5be1a1ff214444f2": "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05",
        "e1358f4eed6c4985": "Hot___Sexy_-_Zara_Larsson_47fb2952",
    ]
    static let extensoesDeAudio: Set<String> = ["wav", "mp3", "flac", "ogg", "m4a"]
    static let rotuloDaLinhaDeBase = "Python (linha de base)"

    public let stemsDoPython: URL
    public let repositorio: RepositorioDeProjetosEmDisco
    public let caches: GerenciadorDeCaches
    let jobsConhecidos: [String: String]
    let analisar: Analisador
    let compararTrecho: Comparador

    public init(stemsDoPython: URL, repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches,
                jobsConhecidos: [String: String] = ImportacaoPython.jobsDe27DeNovembro,
                analisar: @escaping Analisador, compararTrecho: @escaping Comparador) {
        self.stemsDoPython = stemsDoPython
        self.repositorio = repositorio
        self.caches = caches
        self.jobsConhecidos = jobsConhecidos
        self.analisar = analisar
        self.compararTrecho = compararTrecho
    }

    /// A importação de verdade: análise nativa pelo pipeline (com cache) e comparação por render curto.
    public init(stemsDoPython: URL, repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches = GerenciadorDeCaches(),
                motor: MotorNativo) {
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: caches)
        let analisar: Analisador = { projeto in
            let (_, eventos) = AsyncStream<EventoDoJob>.makeStream()
            let r = try await pipeline.executar(.analisar, projeto: projeto.id, opcoes: OpcoesDoJob(), eventos: eventos)
            guard let analise = r.analise, let stems = r.stems else { throw ErroDoMotor.interno("A análise do projeto não voltou.") }
            return (analise, stems)
        }
        self.init(stemsDoPython: stemsDoPython, repositorio: repositorio, caches: caches, analisar: analisar,
                  compararTrecho: Self.comparadorPorRender(raiz: stemsDoPython, motor: motor, repositorio: repositorio, caches: caches,
                                                           analisar: analisar))
    }

    /// "Hot___Sexy_-_Zara_Larsson.mp3" → "Hot Sexy - Zara Larsson" (o nome seguro da GUI web trocou espaços e símbolos por "_").
    static func nomeDoProjeto(_ arquivo: String) -> String {
        let semExtensao = (arquivo as NSString).deletingPathExtension
        return semExtensao.split(separator: "_", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// Roda de novo sem duplicar: stems já copiados, músicas que já têm projeto e jobs já trazidos ficam como estão.
    /// `confirmados` diz o projeto de cada job sem música que o usuário confirmou.
    public func importar(confirmados: [String: Projeto.ID] = [:]) async throws -> ResultadoDaImportacao {
        var r = ResultadoDaImportacao()
        try copiarStems(&r)

        // Um projeto por música das sessões: a mesma música em duas sessões é o mesmo projeto (mesma chave de cache).
        var porChave: [String: Projeto] = [:]
        for projeto in try await repositorio.listar() {
            if let chave = projeto.musica?.chave, porChave[chave] == nil { porChave[chave] = projeto }
        }
        for sessao in subpastas(stemsDoPython.appendingPathComponent("gui/sessoes", isDirectory: true)) {
            let musicas = arquivos(em: sessao).filter { Self.extensoesDeAudio.contains($0.pathExtension.lowercased()) }
            if musicas.isEmpty {
                r.pulados.append(ItemPulado(item: "sessão \(sessao.lastPathComponent)", motivo: "a sessão não tem música"))
                continue
            }
            for musica in musicas {
                let chave = try chaveDaMusica(musica)
                guard porChave[chave] == nil else { continue }
                let criado = try await repositorio.criar(nome: Self.nomeDoProjeto(musica.lastPathComponent))
                porChave[chave] = try await repositorio.importarMusica(musica, em: criado.id)
                r.projetosCriados.append(criado.id)
            }
        }

        for pastaDoJob in subpastas(stemsDoPython.appendingPathComponent("gui/jobs", isDirectory: true)) {
            let job = pastaDoJob.lastPathComponent
            let arquivoDoPlano = pastaDoJob.appendingPathComponent("plano.json")
            guard FileManager.default.fileExists(atPath: arquivoDoPlano.path) else {
                r.pulados.append(ItemPulado(item: "job \(job)", motivo: "o job não tem plano.json"))
                continue
            }
            if porChave.values.contains(where: { $0.renders.contains { $0.job == job } }) { continue }

            let destino: Projeto.ID
            if let chave = jobsConhecidos[job] {
                guard let projeto = porChave[chave] else {
                    r.pulados.append(ItemPulado(item: "job \(job)", motivo: "a música do job não está em nenhuma sessão"))
                    continue
                }
                destino = projeto.id
            } else if let confirmado = confirmados[job] {
                destino = confirmado
            } else {
                var semelhancas: [Projeto.ID: Double] = [:]
                for projeto in porChave.values { semelhancas[projeto.id] = (try? await compararTrecho(job, projeto)) ?? 0 }
                let melhor = semelhancas.max { $0.value < $1.value }
                r.pendentes.append(JobPendente(job: job, candidata: melhor?.key, semelhanca: melhor?.value ?? 0, semelhancas: semelhancas))
                continue
            }

            let dados: JSONValor
            do { dados = try LeitorJSON.ler(String(contentsOf: arquivoDoPlano, encoding: .utf8)) } catch {
                r.pulados.append(ItemPulado(item: "job \(job)", motivo: "o plano.json não abre: \(error)"))
                continue
            }
            let (analise, stems) = try await analisar(try await repositorio.carregar(destino))
            let validacao = validarPlano(dados, analise: analise, stems: stems)
            guard validacao.ok else {
                r.pulados.append(ItemPulado(item: "job \(job)", motivo: "o plano foi reprovado pela análise nativa: " + validacao.erros.joined(separator: "; ")))
                continue
            }
            let versao = try await repositorio.salvarVersaoDoPlano(dados, origem: .importado, planejador: "python", transporte: nil, modelo: nil,
                                                                   skills: [], em: destino)
            let pastaRelativa = "renders/\(job)"
            let pastaDoRender = try repositorio.resolverCaminho(pastaRelativa, campo: "renders.pasta", em: destino)
            var trazidos: [String] = []
            for nome in ["remix.wav", "plano.json", "arranjo.mid"] where FileManager.default.fileExists(atPath: pastaDoJob.appendingPathComponent(nome).path) {
                try copiar(pastaDoJob.appendingPathComponent(nome), para: pastaDoRender.appendingPathComponent(nome))
                trazidos.append(nome)
            }
            let data = (try? FileManager.default.attributesOfItem(atPath: pastaDoJob.appendingPathComponent("remix.wav").path)[.modificationDate]) as? Date
            let registro = RenderDoProjeto(job: job, pasta: pastaRelativa, versaoDoPlano: versao.numero, arquivos: trazidos, perfil: "python",
                                           rotulo: Self.rotuloDaLinhaDeBase,
                                           criadoEm: data.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) })
            let atualizado = try await repositorio.atualizar(destino) { $0.renders.append(registro) }
            if let chave = atualizado.musica?.chave { porChave[chave] = atualizado }
            r.jobsImportados.append(job)
        }
        return r
    }

    /// `.stems/htdemucs/<chave>/` → `stems/htdemucs/<chave>/` dos caches, numa pasta temporária renomeada no fim (nunca pela metade).
    private func copiarStems(_ r: inout ResultadoDaImportacao) throws {
        for pasta in subpastas(stemsDoPython.appendingPathComponent("htdemucs", isDirectory: true)) {
            let chave = pasta.lastPathComponent
            let faltam = GerenciadorDeCaches.nomesStemsDemucs.filter { !FileManager.default.fileExists(atPath: pasta.appendingPathComponent("\($0).wav").path) }
            guard faltam.isEmpty else {
                r.pulados.append(ItemPulado(item: "stems \(chave)", motivo: "faltam " + faltam.sorted().map { "\($0).wav" }.joined(separator: ", ")))
                continue
            }
            let destino = caches.pastaStemsImportados(chave: chave)
            if GerenciadorDeCaches.nomesStemsDemucs.allSatisfy({ FileManager.default.fileExists(atPath: destino.appendingPathComponent("\($0).wav").path) }) {
                continue
            }
            let temporario = destino.deletingLastPathComponent().appendingPathComponent(".\(chave).\(UUID().uuidString).tmp", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: temporario, withIntermediateDirectories: true)
                for nome in GerenciadorDeCaches.nomesStemsDemucs {
                    try FileManager.default.copyItem(at: pasta.appendingPathComponent("\(nome).wav"), to: temporario.appendingPathComponent("\(nome).wav"))
                }
                if FileManager.default.fileExists(atPath: destino.path) { try FileManager.default.removeItem(at: destino) }
                try FileManager.default.moveItem(at: temporario, to: destino)
            } catch {
                try? FileManager.default.removeItem(at: temporario)
                throw ErroDePersistencia.gravacao(arquivo: chave, motivo: error.localizedDescription)
            }
            r.stemsCopiados.append(chave)
        }
    }

    private func copiar(_ origem: URL, para destino: URL) throws {
        do {
            try FileManager.default.createDirectory(at: destino.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temporario = destino.deletingLastPathComponent().appendingPathComponent(".\(destino.lastPathComponent).\(UUID().uuidString).tmp")
            try FileManager.default.copyItem(at: origem, to: temporario)
            _ = try FileManager.default.replaceItemAt(destino, withItemAt: temporario)
        } catch {
            throw ErroDePersistencia.gravacao(arquivo: destino.lastPathComponent, motivo: error.localizedDescription)
        }
    }

    private func subpastas(_ pasta: URL) -> [URL] {
        let itens = (try? FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return itens.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func arquivos(em pasta: URL) -> [URL] {
        let itens = (try? FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        return itens.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // MARK: Comparação por render curto (jobs sem música)

    /// Renderiza a primeira seção do plano do job na música candidata e mede a correlação com o começo do `remix.wav` salvo.
    /// shortcut: correlação no canal esquerdo dos 8 s iniciais, sem alinhar; basta para separar a música certa das outras, porque o plano
    /// é o mesmo. Se dois projetos tiverem a mesma música com cortes diferentes, trocar por uma medida com alinhamento.
    static func comparadorPorRender(raiz: URL, motor: MotorNativo, repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches,
                                    analisar: @escaping Analisador) -> Comparador {
        { job, candidata in
            guard let chave = candidata.musica?.chave,
                  let stems = caches.buscarStems(chave: chave, pastaDoProjeto: repositorio.pasta(de: candidata.id)) else { return 0 }
            let pastaDoJob = raiz.appendingPathComponent("gui/jobs/\(job)", isDirectory: true)
            let dados = try LeitorJSON.ler(String(contentsOf: pastaDoJob.appendingPathComponent("plano.json"), encoding: .utf8))
            let (analise, disponiveis) = try await analisar(candidata)
            guard validarPlano(dados, analise: analise, stems: disponiveis).ok else { return 0 }
            let plano = try Plano(json: dados).filtrarSecoes("1")
            func estereo(_ nome: String) async throws -> AudioNativo? {
                guard disponiveis.contains(nome) else { return nil }
                return try await motor.converter(try await motor.decodificar(stems.pasta.appendingPathComponent("\(nome).wav")), taxa: 44100, canais: 2)
            }
            guard let vocal = try await estereo("vocals") else { return 0 }
            let entrada = StemsDoRender(vocal: vocal, bateria: try await estereo("drums"), harmonia: try await estereo("other"))
            let curto = try await motor.renderizar(analise: analise, plano: plano, stems: entrada, opcoes: OpcoesDeRender(metricas: false)).master
            let salvo = try await motor.decodificar(pastaDoJob.appendingPathComponent("remix.wav"))
            return correlacao(curto, salvo, amostras: min(curto.amostras, salvo.amostras, 8 * 44100))
        }
    }

    static func correlacao(_ a: AudioNativo, _ b: AudioNativo, amostras n: Int) -> Double {
        guard n > 0 else { return 0 }
        var ab = 0.0, aa = 0.0, bb = 0.0
        a.comCanal(0) { x in
            b.comCanal(0) { y in
                for i in 0..<n {
                    let p = Double(x[i]), q = Double(y[i])
                    ab += p * q
                    aa += p * p
                    bb += q * q
                }
            }
        }
        guard aa > 0, bb > 0 else { return 0 }
        return max(0, ab / (aa * bb).squareRoot())
    }
}
