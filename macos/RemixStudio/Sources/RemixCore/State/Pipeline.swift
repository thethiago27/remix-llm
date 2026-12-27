import Foundation

// Componente 6: o pipeline do estúdio, com as regras de cada etapa e as faixas de progresso.

public enum ErroDoPipeline: Error, Equatable, Sendable, LocalizedError {
    case semMusica
    /// A separação nativa precisa dos pesos, e o usuário ainda não confirmou o download (Requisito 18.4).
    case downloadDosPesosNaoConfirmado
    case planoEditadoInvalido([String])
    case memoria(String)
    /// O separador em CoreML foi escolhido sem o modelo instalado (tarefa 47.8).
    case separacaoCoreMLIndisponivel
    /// O separador CoreML Pro (HTDemucs + Mel-Band RoFormer, Frente 3A) foi escolhido sem o modelo Mel-Band RoFormer instalado.
    case refinoVocalCoreMLIndisponivel

    public var errorDescription: String? {
        switch self {
        case .semMusica:
            "Abra primeiro a música do projeto (Arquivo ▸ Abrir música…) ou gere a música de teste."
        case .downloadDosPesosNaoConfirmado:
            GerenciadorDePesos.perguntaDoDownload
        case .planoEditadoInvalido(let erros):
            "O plano editado não passou na validação:\n- " + erros.joined(separator: "\n- ")
        case .memoria(let mensagem):
            "\(mensagem) Use o preview parcial (Saída ▸ Preview parcial) ou desligue “Exportar stems”."
        case .separacaoCoreMLIndisponivel:
            "O HTDemucs em CoreML não está instalado. Baixe-o em Ajustes ▸ Modelos ou use a separação nativa (htdemucs-cpp)."
        case .refinoVocalCoreMLIndisponivel:
            "O Mel-Band RoFormer em CoreML não está instalado. Baixe-o em Ajustes ▸ Modelos ou use o separador htdemucs-coreml ou o nativo (htdemucs-cpp)."
        }
    }
}

/// A pasta de stems prontos precisa de `vocals.wav`.
public struct ErroDeStemsProntos: Error, Equatable, Sendable, LocalizedError {
    public let pasta: URL
    public init(pasta: URL) { self.pasta = pasta }
    public var errorDescription: String? { "Falta \(pasta.appendingPathComponent("vocals.wav").path) (drums.wav é opcional)" }
}

/// O planejador LLM de um job e como ele aparece no log e na versão do plano.
public struct PlanejadorLLM: Sendable {
    public let planejador: any PlanejadorRevisor
    public let rotulo: String
    public let modelo: String

    public init(planejador: any PlanejadorRevisor, rotulo: String, modelo: String) {
        self.planejador = planejador
        self.rotulo = rotulo
        self.modelo = modelo
    }
}

public struct Pipeline: Sendable {
    public typealias FabricaDoGemini = @Sendable (OpcoesDoJob, _ log: @escaping @Sendable (String) -> Void) throws -> PlanejadorLLM
    /// O planejador v2 de um job (tarefa 40.5), com as ferramentas que o pipeline monta para ele (motor, stems, flags e detalhes do job).
    public typealias FabricaDoGeminiV2 = @Sendable (OpcoesDoJob, FerramentasV2, _ log: @escaping @Sendable (String) -> Void,
                                                     _ progresso: @escaping @Sendable (Double) -> Void) throws -> PlanejadorGeminiV2
    /// O planejador v2 com o Claude pelo Claude Code (tarefa 45): as mesmas ferramentas do job; nunca toca na chave do Gemini.
    public typealias FabricaDoClaudeCode = @Sendable (OpcoesDoJob, FerramentasV2, _ log: @escaping @Sendable (String) -> Void,
                                                       _ progresso: @escaping @Sendable (Double) -> Void) throws -> PlanejadorClaudeCode
    public typealias FabricaDoMeta = @Sendable (OpcoesDoJob, FerramentasV2, _ log: @escaping @Sendable (String) -> Void,
                                                _ progresso: @escaping @Sendable (Double) -> Void) throws -> PlanejadorMeta
    /// O planejador v2 com o GPT pelo Codex.
    public typealias FabricaDoCodex = @Sendable (OpcoesDoJob, FerramentasV2, _ log: @escaping @Sendable (String) -> Void,
                                                 _ progresso: @escaping @Sendable (Double) -> Void) throws -> PlanejadorPorCLI
    /// A conferência do Claude Code ou do Codex no começo do job, antes da separação: o programa existe e o login é o da assinatura.
    public typealias ConferenciaDoClaudeCode = @Sendable (OpcoesDoJob) async throws -> Void
    /// O modelo de grade da F-GRADE-NEURAL instalado, ou nulo sem ele (tarefa 47.8).
    public typealias FornecedorDoModeloDeGrade = @Sendable () async throws -> (any ModeloDeGrade)?
    /// A pasta dos modelos da F-SAT-NEURAL instalados, ou nula sem eles (tarefa 47.9).
    public typealias FornecedorDosPesosDeSaturacao = @Sendable () async throws -> URL?
    /// O `.mlmodelc` do separador em CoreML (tarefa 47.8), quando instalado.
    public typealias FornecedorDoSeparadorCoreML = @Sendable () async throws -> URL?
    /// O modelo de pitch vocal da F-CHOPS-PITCH-NEURAL instalado, ou nulo sem ele (Frente 2).
    public typealias FornecedorDoModeloDePitchVocal = @Sendable () async throws -> (any ModeloDePitchVocal)?
    /// O `.mlmodelc` do refinador vocal Mel-Band RoFormer em CoreML (Frente 3A), quando instalado.
    public typealias FornecedorDoRefinadorVocalCoreML = @Sendable () async throws -> URL?
    /// O `.mlmodelc` do Drum Splitter (DrumSep) em CoreML (Frente 3B), quando instalado.
    public typealias FornecedorDoDivisorDeBateriaCoreML = @Sendable () async throws -> URL?
    /// O diretor espacial do master Atmos instalado (tarefa 48.7), ou nulo: aí o `MasterAtmos` usa o palco determinístico, com o aviso.
    public typealias FornecedorDoDiretorEspacial = @Sendable () async throws -> (any DiretorEspacial)?
    /// Fábrica da Sessão de Sons do job (`F-SONS-DO-CATALOGO`, Retrato + Trava).
    public typealias FornecedorDeSessaoDeSons = @Sendable (PreferenciaDeSons, RetratoDoCatalogo, TravaDeSons?, IndiceDoCatalogo?, Bool) -> SessaoDeSonsDoJob

    /// Os buses que o motor pode devolver; "Exportar stems" pede todos e o motor manda só os que tocaram.
    public static let buses = ["bateria", "baixo", "harmonia", "chops", "sintes", "vocal", "fx"]

    /// Os buses que o render pede ao motor: os 7 padrão com os stems, e os 9 slots espaciais (os 8 sub-buses e o `fx`) com o Atmos.
    static func busesDoRender(_ opcoes: OpcoesDoJob) -> [String] {
        let padrao = opcoes.exportarStems ? buses : []
        return padrao + (opcoes.exportarAtmos ? ContratoEspacial.slots.filter { !padrao.contains($0) } : [])
    }

    public let motor: MotorNativo
    public let repositorio: RepositorioDeProjetosEmDisco
    public let caches: GerenciadorDeCaches
    public let cacheDeAnalise: CacheDeAnalise
    public let cofre: any CofreDeChaves
    public let cofreMeta: any CofreDeChavesMeta
    /// Os pesos do htdemucs da separação nativa.
    public let pesos: GerenciadorDePesos
    /// Teto de memória do render (MB); `nil` deixa o motor usar 80% da RAM.
    public let limiteDeMemoriaMB: Int?
    /// Onde `prepararAB` grava as sessões A/B.
    public let armazemAB: ArmazemAB
    /// Os limiares do verificador; `nil` lê o limiares.json do bundle a cada job (os testes passam outros).
    public let limiares: Limiares?
    let fabricaDoGemini: FabricaDoGemini
    let fabricaDoGeminiV2: FabricaDoGeminiV2
    let fabricaDoClaudeCode: FabricaDoClaudeCode
    let fabricaDoCodex: FabricaDoCodex
    let fabricaDoMeta: FabricaDoMeta
    let conferenciaDoClaudeCode: ConferenciaDoClaudeCode
    let conferenciaDoCodex: ConferenciaDoClaudeCode
    /// O modelo de beat e downbeat da F-GRADE-NEURAL (tarefa 47.8), quando instalado; os testes passam um sintético.
    let modeloDeGrade: FornecedorDoModeloDeGrade
    /// Os modelos de saturação da F-SAT-NEURAL (tarefa 47.9), quando instalados; os testes passam os sintéticos.
    let pesosDeSaturacao: FornecedorDosPesosDeSaturacao
    /// Os da F-SAT-NEURAL-V3 (experimental), quando instalados e conferidos; um pacote que não serve é um erro, com o motivo.
    let pesosDeSaturacaoV3: FornecedorDosPesosDeSaturacao
    /// O modelo do separador em CoreML (tarefa 47.8), quando instalado; os testes passam um sintético.
    let separadorCoreML: FornecedorDoSeparadorCoreML
    /// O modelo de pitch vocal da F-CHOPS-PITCH-NEURAL (Frente 2), quando instalado; os testes passam um sintético.
    let modeloDePitchVocal: FornecedorDoModeloDePitchVocal
    /// O modelo de refino vocal Mel-Band RoFormer em CoreML (Frente 3A), quando instalado; os testes passam um sintético.
    let refinadorVocalCoreML: FornecedorDoRefinadorVocalCoreML
    /// O modelo Drum Splitter (DrumSep) em CoreML (Frente 3B), quando instalado; os testes passam um sintético.
    let divisorDeBateriaCoreML: FornecedorDoDivisorDeBateriaCoreML
    /// O diretor espacial em CoreML do master Atmos (tarefa 48.7), quando instalado na pasta dos modelos; os testes passam um sintético.
    let diretorEspacial: FornecedorDoDiretorEspacial
    /// Fábrica da sessão de sons do job (Catálogo de Sons + Trava).
    let fabricaDeSons: FornecedorDeSessaoDeSons
    /// O transcritor de voz da Etapa da Letra (feature da Letra, Componente 8); os testes passam um `TranscritorFalso`.
    let fabricaDoTranscritor: @Sendable () -> any TranscritorDeVoz

    public init(motor: MotorNativo, repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches = GerenciadorDeCaches(),
                cofre: any CofreDeChaves = CofreDeChavesKeychain(), cofreMeta: any CofreDeChavesMeta = CofreDeChavesMetaKeychain(),
                pesos: GerenciadorDePesos? = nil, limiteDeMemoriaMB: Int? = nil,
                armazemAB: ArmazemAB = ArmazemAB(), limiares: Limiares? = nil,
                fabricaDoTranscritor: (@Sendable () -> any TranscritorDeVoz)? = nil, fabricaDoGemini: FabricaDoGemini? = nil,
                fabricaDoGeminiV2: FabricaDoGeminiV2? = nil, fabricaDoClaudeCode: FabricaDoClaudeCode? = nil,
                fabricaDoCodex: FabricaDoCodex? = nil, fabricaDoMeta: FabricaDoMeta? = nil,
                conferenciaDoClaudeCode: ConferenciaDoClaudeCode? = nil, conferenciaDoCodex: ConferenciaDoClaudeCode? = nil,
                modeloDeGrade: FornecedorDoModeloDeGrade? = nil,
                pesosDeSaturacao: FornecedorDosPesosDeSaturacao? = nil, pesosDeSaturacaoV3: FornecedorDosPesosDeSaturacao? = nil,
                separadorCoreML: FornecedorDoSeparadorCoreML? = nil,
                modeloDePitchVocal: FornecedorDoModeloDePitchVocal? = nil,
                refinadorVocalCoreML: FornecedorDoRefinadorVocalCoreML? = nil,
                divisorDeBateriaCoreML: FornecedorDoDivisorDeBateriaCoreML? = nil,
                diretorEspacial: FornecedorDoDiretorEspacial? = nil,
                fabricaDeSons: FornecedorDeSessaoDeSons? = nil) {
        self.motor = motor
        self.repositorio = repositorio
        self.caches = caches
        self.cacheDeAnalise = CacheDeAnalise(caches: caches)
        self.cofre = cofre
        self.cofreMeta = cofreMeta
        self.pesos = pesos ?? GerenciadorDePesos()
        self.limiteDeMemoriaMB = limiteDeMemoriaMB
        self.armazemAB = armazemAB
        self.limiares = limiares
        self.fabricaDoGemini = fabricaDoGemini ?? { opcoes, log in
            let gemini = try PlanejadorGemini(modelo: opcoes.modelo, nivel: opcoes.nivel, cofre: cofre, aoRegistrarLog: log)
            return PlanejadorLLM(planejador: gemini, rotulo: gemini.rotuloDoModelo, modelo: gemini.modelo.id)
        }
        self.fabricaDoGeminiV2 = fabricaDoGeminiV2 ?? { opcoes, ferramentas, log, progresso in
            try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, cofre: cofre, guardarNoServidor: opcoes.guardarNoServidor,
                                   orcamento: opcoes.orcamentoV2, ferramentas: ferramentas, juiz: JuizDeRespostaOnDevice(),
                                   aoRegistrarLog: log, aoProgredir: progresso)
        }
        self.fabricaDoClaudeCode = fabricaDoClaudeCode ?? { opcoes, ferramentas, log, progresso in
            // A conferência do login já rodou no começo do job. O juiz só roda no fim sem plano,
            // quando a primeira consulta ainda pode ter de carregar o modelo local.
            let executavel = try LocalizadorDoClaudeCode(configurado: opcoes.caminhoDoClaude).localizarOuFalhar()
            return PlanejadorClaudeCode(modelo: opcoes.modeloClaude, esforco: opcoes.esforcoClaude, orcamento: opcoes.orcamentoV2, ferramentas: ferramentas,
                                        executavel: executavel, juiz: JuizDeRespostaOnDevice(orcamentoDeLatencia: .seconds(2)),
                                        aoRegistrarLog: log, aoProgredir: progresso)
        }
        self.fabricaDoCodex = fabricaDoCodex ?? { opcoes, ferramentas, log, progresso in
            let executavel = try LocalizadorDoCodex(configurado: opcoes.caminhoDoCodex).localizarOuFalhar()
            return PlanejadorPorCLI(codex: opcoes.modeloCodex, esforco: opcoes.esforcoCodex, orcamento: opcoes.orcamentoV2, ferramentas: ferramentas,
                                    executavel: executavel, juiz: JuizDeRespostaOnDevice(orcamentoDeLatencia: .seconds(2)),
                                    aoRegistrarLog: log, aoProgredir: progresso)
        }
        self.fabricaDoMeta = fabricaDoMeta ?? { opcoes, ferramentas, log, progresso in
            try PlanejadorMeta(
                modeloPrincipal: opcoes.modeloMeta,
                esforcoPrincipal: opcoes.esforcoMeta,
                modeloRevisao: opcoes.modeloRevisaoMeta,
                esforcoRevisao: opcoes.esforcoRevisaoMeta,
                cofre: cofreMeta,
                orcamento: opcoes.orcamentoV2,
                ferramentas: ferramentas,
                juiz: JuizDeRespostaOnDevice(),
                aoRegistrarLog: log,
                aoProgredir: progresso
            )
        }
        // os modelos opcionais ficam na pasta dos pesos do estúdio, a mesma em que Ajustes ▸ Modelos os instala
        let pastaDosModelos = pesos?.pasta ?? GerenciadorDePesos.pastaPadrao
        self.modeloDeGrade = modeloDeGrade ?? { try await ModelosOpcionais.gradeInstalada(pasta: pastaDosModelos) }
        self.pesosDeSaturacao = pesosDeSaturacao ?? { try await ModelosOpcionais.saturacaoInstalada(pasta: pastaDosModelos) }
        self.pesosDeSaturacaoV3 = pesosDeSaturacaoV3 ?? { try await ModelosOpcionais.saturacaoV3Instalada(pasta: pastaDosModelos) }
        self.separadorCoreML = separadorCoreML ?? { try await ModelosOpcionais.separacaoInstalada(pasta: pastaDosModelos) }
        self.modeloDePitchVocal = modeloDePitchVocal ?? { try await ModelosOpcionais.pitchVocalInstalado(pasta: pastaDosModelos) }
        self.refinadorVocalCoreML = refinadorVocalCoreML ?? { try await ModelosOpcionais.refinoVocalInstalado(pasta: pastaDosModelos) }
        self.divisorDeBateriaCoreML = divisorDeBateriaCoreML ?? { try await ModelosOpcionais.drumSplitterInstalado(pasta: pastaDosModelos) }
        self.diretorEspacial = diretorEspacial ?? { try await ModelosOpcionais.diretorEspacialInstalado(pasta: pastaDosModelos) }
        self.fabricaDeSons = fabricaDeSons ?? { pref, retrato, trava, indice, flagAtiva in
            SessaoDeSonsDoJob(retrato: retrato, trava: trava, preferencia: pref, indiceDeCatalogo: indice, flagAtiva: flagAtiva)
        }
        self.conferenciaDoClaudeCode = conferenciaDoClaudeCode ?? { opcoes in
            let localizador = LocalizadorDoClaudeCode(configurado: opcoes.caminhoDoClaude)
            _ = try await localizador.conferir(try localizador.localizarOuFalhar())
        }
        self.conferenciaDoCodex = conferenciaDoCodex ?? { opcoes in
            let localizador = LocalizadorDoCodex(configurado: opcoes.caminhoDoCodex)
            try await localizador.conferir(try localizador.localizarOuFalhar())
        }
        self.fabricaDoTranscritor = fabricaDoTranscritor ?? { [caches] in TranscritorWhisper(pastaBase: caches.pastaDoWhisper) }
    }

    /// O que o planejador v2 deixa para o resto do job: o planejador (para a revisão), os detalhes da análise e os limiares.
    struct JobDoV2 {
        let planejador: any PlanejadorAgentico
        let detalhes: DetalhesDaAnalise?
        let limiares: Limiares
        /// A Letra Alinhada que foi para as ferramentas e o pedido do planejador (feature da Letra); `nil` quando o job segue sem letra.
        let letra: LetraAlinhada?
        /// Os stems que as ferramentas carregaram; o render do job usa os mesmos, sem ler de novo (item 1.2 do mapeamento de 22/12).
        let stems: StemsDoRender
        /// Os pesos e as flags de saturação das prévias, que o render do job repete.
        let saturacao: ResolucaoDeSaturacao
    }

    // MARK: Escolhas de stems (Requisito 27.5 e 27.6)

    /// Base da análise: `bass`, senão `instrumental`.
    static func baseDaAnalise(_ disponiveis: Set<String>) -> String? { ["bass", "instrumental"].first { disponiveis.contains($0) } }
    /// Harmonia da análise: `other`, senão `instrumental`.
    static func harmoniaDaAnalise(_ disponiveis: Set<String>) -> String? { ["other", "instrumental"].first { disponiveis.contains($0) } }

    enum FonteDaHarmonia: Equatable { case arquivo(String), hpssDoInstrumental }

    /// `Stems.carregar_harmonia`: `harmonia.wav`, senão `other.wav`, senão o HPSS do instrumental (gravado como `harmonia.wav`).
    static func fonteDaHarmonia(_ disponiveis: Set<String>) -> FonteDaHarmonia? {
        if disponiveis.contains("harmonia") { return .arquivo("harmonia") }
        if disponiveis.contains("other") { return .arquivo("other") }
        return disponiveis.contains("instrumental") ? .hpssDoInstrumental : nil
    }

    /// A harmonia só é carregada se alguma seção usa `harmonia_original` ou se há revisão com LLM.
    static func precisaDaHarmonia(_ plano: Plano, revisaoComLLM: Bool) -> Bool {
        revisaoComLLM || plano.secoes.contains { $0.harmoniaOriginal }
    }

    /// A análise já guardada no cache para a música e os stems do projeto, sem rodar o motor (para reabrir o projeto com os painéis cheios).
    public func analiseEmCache(de projeto: Projeto) -> (analise: Analise, stems: Set<String>)? {
        lerAnaliseEStems(de: projeto).map { ($0.analise, $0.stems.disponiveis) }
    }

    func lerAnaliseEStems(de projeto: Projeto) -> (analise: Analise, stems: StemsEncontrados)? {
        guard let musica = projeto.musica, let mix = try? repositorio.resolverCaminho(musica.arquivo, campo: "musica.arquivo", em: projeto.id),
              let stems = caches.buscarStems(chave: musica.chave, pastaDoProjeto: repositorio.pasta(de: projeto.id),
                                             separador: TipoDeSeparador(salvo: projeto.opcoes.separador)) else { return nil }
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        guard let analise = try? cacheDeAnalise.ler(mix: mix, vocal: stems.pasta.appendingPathComponent("vocals.wav"),
                                                    base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                                                    harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis))) else { return nil }
        return (analise, stems)
    }

    // MARK: Execução

    /// O job, etapa por etapa: os stems, a análise, o plano (validado e gravado como versão), o render com a crítica, a revisão pela crítica, o
    /// verificador com reparo (e a revisão do v2) e a gravação. "Separar", "Só analisar" e "Só planejar" param na etapa delas.
    public func executar(_ acao: AcaoDoJob, projeto id: Projeto.ID, opcoes: OpcoesDoJob,
                         eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        if acao == .prepararAB { return try await prepararAB(opcoes.pedidoAB, eventos) }
        var projeto = try await repositorio.carregar(id)
        if acao == .musicaDeTeste { return try await gerarMusicaDeTeste(&projeto, eventos) }
        let contexto = try await contextoDoJob(acao, id: id, projeto: projeto, opcoes: opcoes, eventos: eventos)
        var resultado = ResultadoDoJob()

        // 1. Stems
        let stems = try await stemsDoJob(contexto)
        resultado.stems = stems.disponiveis
        if acao == .separar {
            eventos.yield(.etapa("Stems prontos: \(stems.disponiveis.sorted().joined(separator: ", ")).", fracao: 1.0))
            return resultado
        }

        // 2. Análise (e, em "Só analisar", a Etapa da Letra, Componente 8: a Tela de Análise mostra a letra sem um job de planejar)
        let analise = try await analisar(contexto, stems: stems)
        resultado.analise = analise
        if acao == .analisar {
            resultado.letra = try await etapaDaLetra(analise: analise, voz: stems.vocal, projetoID: id, idiomaDaLetra: projeto.opcoes.idiomaDaLetra,
                                                     opcoes: opcoes, faixa: .analise, eventos)
            eventos.yield(.etapa("Análise concluída!", fracao: 1.0))
            return resultado
        }

        // Sessão de Sons imutável durante o job (Requisitos 3.9, 5.1, 5.2, 5.4, 5.5, 13.4, 16.2).
        let flagSonsAtiva = opcoes.flags.contains(LimitesDoPlano.flagDosSons)
        let travaDaVersao: TravaDeSons? = (acao == .renderizar && opcoes.planoManual == nil)
            ? (opcoes.versaoDoPlano ?? projeto.versaoAtual).flatMap { num in projeto.versoesDoPlano.first(where: { $0.numero == num })?.trava }
            : nil
        let sessaoDeSons = try await carregarSessaoDeSons(
            preferencia: opcoes.timbres, trava: travaDaVersao, flagAtiva: flagSonsAtiva,
            exibirLog: acao == .completo || acao == .planejar || acao == .renderizar, eventos: eventos
        )

        // 3. Planejamento (ou o plano editado à mão, ou uma versão gravada), validado e gravado como versão
        let planejado = try await planejar(contexto, analise: analise, stems: stems, sessaoDeSons: sessaoDeSons)
        resultado.skillsForaDoCatalogo = planejado.foraDoCatalogo
        resultado.sessaoV2 = planejado.sessaoV2
        resultado.letra = planejado.v2?.letra
        let (avisos, versao) = try await validarEGravar(planejado, contexto: contexto, analise: analise, stems: stems.disponiveis,
                                                        sessaoDeSons: sessaoDeSons)
        resultado.avisos = avisos
        if let v2 = planejado.v2 {
            resultado.lint = lintMusical(planejado.dados, analise: analise, detalhes: v2.detalhes, stems: stems.disponiveis, flags: opcoes.flags,
                                         limiares: v2.limiares, retrato: flagSonsAtiva ? sessaoDeSons.retrato : nil,
                                         indiceDeCatalogo: flagSonsAtiva ? sessaoDeSons.indiceDeCatalogo : nil)
        }
        resultado.plano = planejado.dados
        resultado.versaoDoPlano = versao
        if acao == .planejar {
            eventos.yield(.etapa("Plano pronto! Você pode revisá-lo/editá-lo ou clicar em Renderizar.", fracao: 1.0))
            resultado.projeto = try await repositorio.carregar(id)
            return resultado
        }

        // 4. Render, com preview parcial opcional
        let filtro = opcoes.secoes.trimmingCharacters(in: .whitespacesAndNewlines)
        let (planoCompleto, planoInicial) = try Self.planosDoRender(planejado.dados, filtro: filtro)
        if !filtro.isEmpty {
            eventos.yield(.log("Preview parcial: \(planoInicial.secoes.count)/\(planoCompleto.secoes.count) seções (\(planoInicial.secoes.map(\.nome).joined(separator: ", ")))."))
        }
        let renderizador = try await renderizadorDoJob(contexto, analise: analise, stems: stems, planoInicial: planoInicial, planejado: planejado,
                                                       sessaoDeSons: sessaoDeSons)
        let (render, relatorio, travaEfetiva) = try await renderizador.renderizar(planoInicial, faixa: .render)
        var estado = EstadoDoRender(dados: planejado.dados, plano: planoInicial, render: render, relatorio: relatorio,
                                    numeroDaVersao: versao, travaEfetiva: flagSonsAtiva ? travaEfetiva : nil)

        // 5. A revisão pela crítica (Gemini clássico), o verificador com reparo e a revisão do v2 a partir dele
        try await revisarPelaCritica(&estado, planejado: planejado, contexto: contexto, analise: analise, stems: stems.disponiveis, filtro: filtro,
                                     renderizador: renderizador, sessaoDeSons: sessaoDeSons)
        try await verificarComReparo(&estado, resultado: &resultado, planejado: planejado, contexto: contexto, analise: analise,
                                     stems: stems.disponiveis, filtro: filtro, renderizador: renderizador, sessaoDeSons: sessaoDeSons)

        if renderizador.saturacao.mudou { estado.render = estado.render.comAvisos([ResolucaoDeSaturacao.pesosMudaram]) }

        // Avisos da Trava de Sons (SHA alterado, loop ausente) e do motor vão para o log.
        for aviso in sessaoDeSons.avisos() { eventos.yield(.log("Aviso: \(aviso)")) }
        resultado.avisos += sessaoDeSons.avisos()
        // as flags que o motor desligou no render (Error Scenario 21) vão para o log e para os avisos do job
        for aviso in estado.render.avisos { eventos.yield(.log("Aviso: \(aviso)")) }
        resultado.avisos += estado.render.avisos

        // 6. Gravação de WAV, MIDI, stems, plano e relatório
        let gravado = try await gravarRender(estado, contexto: contexto, analise: analise, planejado: planejado, opcoesDeRender: renderizador.opcoes,
                                             revisaoV2: resultado.revisaoV2, stems: stems.disponiveis, filtro: filtro, sessaoDeSons: sessaoDeSons,
                                             instrumentos: renderizador.instrumentos)
        if let lint = gravado.lint { resultado.lint = lint }
        resultado.plano = estado.dados
        resultado.versaoDoPlano = estado.numeroDaVersao
        resultado.marcos = estado.render.marcos
        resultado.duracaoS = (Double(estado.render.master.amostras) / 44100 * 10).rounded() / 10
        resultado.relatorio = estado.relatorio
        resultado.metricasV2 = estado.render.metricasV2
        resultado.masterEstudio = estado.render.masterEstudio
        resultado.travaDeSons = estado.travaEfetiva
        resultado.relatorioDoVerificador = estado.relatorioDoVerificador
        resultado.render = gravado.registro
        resultado.projeto = gravado.projeto
        eventos.yield(.etapa("Remix pronto!", fracao: 1.0))
        return resultado
    }

    /// Carrega o Retrato imutável do Catálogo de Sons para o job (indexando sob demanda se o índice ainda não existir — 3.9, 5.1, 5.4, 5.5).
    func carregarSessaoDeSons(preferencia: PreferenciaDeSons, trava: TravaDeSons?, flagAtiva: Bool,
                              exibirLog: Bool, eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> SessaoDeSonsDoJob {
        guard flagAtiva else {
            let sessao = fabricaDeSons(preferencia, .vazio, nil, nil, false)
            if exibirLog { eventos.yield(.log(sessao.linhaDeLog)) }
            return sessao
        }
        var indice: IndiceDoCatalogo?
        var retrato = RetratoDoCatalogo.vazio
        do {
            let aberto = try IndiceDoCatalogo(url: caches.arquivoIndiceCatalogo)
            indice = aberto
            if !aberto.estaInicializado() {
                eventos.yield(.etapa("Indexando Catálogo de Sons...", faixa: .analise))
                let resumo = try aberto.atualizar(
                    fontes: preferencia.configuracaoDeFontes(),
                    progresso: { p in eventos.yield(.etapa(p.etapa, fracao: 0.25 + 0.10 * p.fracao)) },
                    cancelamento: { Task.isCancelled }
                )
                eventos.yield(.log("Catálogo indexado sob demanda: \(resumo.totalRecursos) recurso(s), \(resumo.arquivosIgnorados) ignorado(s)."))
            }
            retrato = try CatalogoDeSons(indice: aberto).retrato(fontesLigadas: preferencia.fontesLigadas)
        } catch is CancellationError {
            throw CancellationError()
        } catch ErroDoIndiceDeCatalogo.cancelado {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Aviso: Índice do Catálogo indisponível (\(Self.descrever(error))); seguindo com retrato vazio."))
            indice = nil
            retrato = .vazio
        }
        let sessao = fabricaDeSons(preferencia, retrato, trava, indice, true)
        if exibirLog { eventos.yield(.log(sessao.linhaDeLog)) }
        return sessao
    }

    private func gerarMusicaDeTeste(_ projeto: inout Projeto, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        eventos.yield(.etapa("Gerando música de teste (118 BPM, Lá menor)...", fracao: 0.30))
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let pasta = repositorio.pasta(de: projeto.id)
        try criarPasta(pasta.appendingPathComponent("fonte", isDirectory: true))
        try criarPasta(pasta.appendingPathComponent("stems", isDirectory: true))
        let fonte = pasta.appendingPathComponent("fonte/musica_teste.wav")
        try await motor.gravarWAV(mix, em: fonte, bits: 16)  // os stems já vêm quantizados em PCM_16
        for (nome, audio) in [("drums", stems.drums), ("bass", stems.bass), ("other", stems.other), ("vocals", stems.vocals)] {
            try await motor.gravarWAV(audio, em: pasta.appendingPathComponent("stems/\(nome).wav"), bits: 16)
        }
        let chave = try chaveDaMusica(fonte)
        projeto = try await repositorio.atualizar(projeto.id) {
            $0.musica = MusicaDoProjeto(arquivo: "fonte/musica_teste.wav", chave: chave)
            $0.stemsProntos = ["stems/drums.wav", "stems/bass.wav", "stems/other.wav", "stems/vocals.wav"]
        }
        eventos.yield(.etapa("Música de teste pronta (com 4 stems separados)!", fracao: 1.0))
        var resultado = ResultadoDoJob()
        resultado.stems = ["vocals", "drums", "bass", "other"]
        resultado.projeto = projeto
        return resultado
    }

    /// O progresso fino do motor dentro da faixa, no máximo ~20 atualizações por segundo.
    func publicador(_ faixa: FaixaDeProgresso, _ eventos: AsyncStream<EventoDoJob>.Continuation) -> @Sendable (Progresso) -> Void {
        let limite = UltimaPublicacao(intervalo: .milliseconds(50))
        return { p in if limite.devePublicar(final: p.fracao >= 1.0) { eventos.yield(.progresso(faixa.fracaoGlobal(p.fracao))) } }
    }

    public static func descrever(_ erro: any Error) -> String { (erro as? LocalizedError)?.errorDescription ?? String(describing: erro) }
}
