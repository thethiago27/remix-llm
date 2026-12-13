import Foundation

// Componente 6: o pipeline do estúdio, com as regras de `_rodar_pipeline` da GUI web (remixer/web.py) e as faixas de progresso dela.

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

/// `PastaDeStems.separar` do Python: a pasta de stems prontos precisa de `vocals.wav`.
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
    /// A conferência do Claude Code no começo do job, antes da separação: o `claude` existe e o login é o da assinatura.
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

    /// Os buses que o motor pode devolver; "Exportar stems" pede todos e o motor manda só os que tocaram.
    public static let buses = ["bateria", "baixo", "harmonia", "chops", "sintes", "vocal", "fx"]

    /// Os buses que o render pede ao motor: os 7 padrão com os stems, e os 9 slots espaciais (os 8 sub-buses e o `fx`) com o Atmos.
    static func busesDoRender(_ opcoes: OpcoesDoJob) -> [String] {
        let padrao = opcoes.exportarStems ? buses : []
        return padrao + (opcoes.exportarAtmos ? ContratoEspacial.slots.filter { !padrao.contains($0) } : [])
    }
    static let samplesDoKit = ["kick", "clap", "hat", "perc"]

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
    let fabricaDoMeta: FabricaDoMeta
    let conferenciaDoClaudeCode: ConferenciaDoClaudeCode
    /// O modelo de beat e downbeat da F-GRADE-NEURAL (tarefa 47.8), quando instalado; os testes passam um sintético.
    let modeloDeGrade: FornecedorDoModeloDeGrade
    /// Os modelos de saturação da F-SAT-NEURAL (tarefa 47.9), quando instalados; os testes passam os sintéticos.
    let pesosDeSaturacao: FornecedorDosPesosDeSaturacao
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
    /// O transcritor de voz da Etapa da Letra (feature da Letra, Componente 8); os testes passam um `TranscritorFalso`.
    let fabricaDoTranscritor: @Sendable () -> any TranscritorDeVoz

    public init(motor: MotorNativo, repositorio: RepositorioDeProjetosEmDisco, caches: GerenciadorDeCaches = GerenciadorDeCaches(),
                cofre: any CofreDeChaves = CofreDeChavesKeychain(), cofreMeta: any CofreDeChavesMeta = CofreDeChavesMetaKeychain(),
                pesos: GerenciadorDePesos? = nil, limiteDeMemoriaMB: Int? = nil,
                armazemAB: ArmazemAB = ArmazemAB(), limiares: Limiares? = nil,
                fabricaDoTranscritor: (@Sendable () -> any TranscritorDeVoz)? = nil, fabricaDoGemini: FabricaDoGemini? = nil,
                fabricaDoGeminiV2: FabricaDoGeminiV2? = nil, fabricaDoClaudeCode: FabricaDoClaudeCode? = nil,
                fabricaDoMeta: FabricaDoMeta? = nil,
                conferenciaDoClaudeCode: ConferenciaDoClaudeCode? = nil, modeloDeGrade: FornecedorDoModeloDeGrade? = nil,
                pesosDeSaturacao: FornecedorDosPesosDeSaturacao? = nil, separadorCoreML: FornecedorDoSeparadorCoreML? = nil,
                modeloDePitchVocal: FornecedorDoModeloDePitchVocal? = nil,
                refinadorVocalCoreML: FornecedorDoRefinadorVocalCoreML? = nil,
                divisorDeBateriaCoreML: FornecedorDoDivisorDeBateriaCoreML? = nil,
                diretorEspacial: FornecedorDoDiretorEspacial? = nil) {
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
            // a conferência do login já rodou no começo do job; aqui só o caminho do `claude`
            let executavel = try LocalizadorDoClaudeCode(configurado: opcoes.caminhoDoClaude).localizarOuFalhar()
            return PlanejadorClaudeCode(modelo: opcoes.modeloClaude, esforco: opcoes.esforcoClaude, orcamento: opcoes.orcamentoV2, ferramentas: ferramentas,
                                        executavel: executavel, aoRegistrarLog: log, aoProgredir: progresso)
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
        self.separadorCoreML = separadorCoreML ?? { try await ModelosOpcionais.separacaoInstalada(pasta: pastaDosModelos) }
        self.modeloDePitchVocal = modeloDePitchVocal ?? { try await ModelosOpcionais.pitchVocalInstalado(pasta: pastaDosModelos) }
        self.refinadorVocalCoreML = refinadorVocalCoreML ?? { try await ModelosOpcionais.refinoVocalInstalado(pasta: pastaDosModelos) }
        self.divisorDeBateriaCoreML = divisorDeBateriaCoreML ?? { try await ModelosOpcionais.drumSplitterInstalado(pasta: pastaDosModelos) }
        self.diretorEspacial = diretorEspacial ?? { try await ModelosOpcionais.diretorEspacialInstalado(pasta: pastaDosModelos) }
        self.conferenciaDoClaudeCode = conferenciaDoClaudeCode ?? { opcoes in
            let localizador = LocalizadorDoClaudeCode(configurado: opcoes.caminhoDoClaude)
            _ = try await localizador.conferir(try localizador.localizarOuFalhar())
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
        guard let musica = projeto.musica, let mix = try? repositorio.resolverCaminho(musica.arquivo, campo: "musica.arquivo", em: projeto.id),
              let stems = caches.buscarStems(chave: musica.chave, pastaDoProjeto: repositorio.pasta(de: projeto.id),
                                             separador: TipoDeSeparador(salvo: projeto.opcoes.separador)) else { return nil }
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        guard let analise = try? cacheDeAnalise.ler(mix: mix, vocal: stems.pasta.appendingPathComponent("vocals.wav"),
                                                    base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                                                    harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis))) else { return nil }
        return (analise, stems.disponiveis)
    }

    // MARK: Execução

    public func executar(_ acao: AcaoDoJob, projeto id: Projeto.ID, opcoes: OpcoesDoJob,
                         eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        if acao == .prepararAB { return try await prepararAB(opcoes.pedidoAB, eventos) }
        var projeto = try await repositorio.carregar(id)
        if acao == .musicaDeTeste { return try await gerarMusicaDeTeste(&projeto, eventos) }
        // as flags conferidas antes da separação e do planejamento (33.2): uma flag fora do catálogo só falharia no render
        let usaFlags = acao == .completo || acao == .planejar || acao == .renderizar
        let flagsDaVersao = try usaFlags ? FlagDoMotor.efetivas(opcoes.flags, catalogo: MotorNativo.catalogoDeFlags()) : []
        // o Claude Code conferido antes da separação: sem o `claude` ou sem o login da assinatura o job falha logo, e nada é renderizado
        if opcoes.planejador == .claudeCode, acao == .completo || acao == .planejar, opcoes.planoManual == nil {
            try await conferenciaDoClaudeCode(opcoes)
        }

        let pastaDoProjeto = repositorio.pasta(de: id)
        guard let musicaDoProjeto = projeto.musica else { throw ErroDoPipeline.semMusica }
        let musica = try repositorio.resolverCaminho(musicaDoProjeto.arquivo, campo: "musica.arquivo", em: id)
        guard FileManager.default.fileExists(atPath: musica.path) else { throw ErroDoPipeline.semMusica }
        var resultado = ResultadoDoJob()

        // 1. Stems e análise
        var stems = try await obterStems(musica, chave: musicaDoProjeto.chave, pastaDoProjeto: pastaDoProjeto, opcoes: opcoes, eventos)
        if opcoes.flags.contains("F-BATERIA-PECAS"), stems.disponiveis.contains("drums") {
            stems = try await comSubStemsDeBateria(stems, opcoes: opcoes, eventos)
        }
        resultado.stems = stems.disponiveis
        if acao == .separar {
            eventos.yield(.etapa("Stems prontos: \(stems.disponiveis.sorted().joined(separator: ", ")).", fracao: 1.0))
            return resultado
        }

        eventos.yield(.etapa("Analisando BPM, tom, seções, baixo e acordes...", faixa: .analise))
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        let vocal = stems.pasta.appendingPathComponent("vocals.wav")
        let base = caminho(Self.baseDaAnalise(stems.disponiveis))
        let harmoniaDaAnalise = caminho(Self.harmoniaDaAnalise(stems.disponiveis))
        let analise: Analise
        if opcoes.recalcularAnalise {
            let entrada = EntradaDaAnalise(mix: try await motor.decodificar(musica), vocal: try await motor.decodificar(vocal),
                                           base: try await base.asyncMap { try await motor.decodificar($0) },
                                           harmonia: try await harmoniaDaAnalise.asyncMap { try await motor.decodificar($0) })
            analise = try await motor.analisar(entrada, progresso: publicador(.analise, eventos))
            try cacheDeAnalise.gravar(analise, mix: musica, vocal: vocal, base: base, harmonia: harmoniaDaAnalise)
        } else {
            let (lida, doCache) = try await cacheDeAnalise.analisarComCache(motor: motor, mix: musica, vocal: vocal, base: base,
                                                                            harmonia: harmoniaDaAnalise, progresso: publicador(.analise, eventos))
            if doCache { eventos.yield(.log("Análise reaproveitada do cache em disco.")) }
            analise = lida
        }
        resultado.analise = analise
        if acao == .analisar {
            // A Etapa da Letra roda aqui também (Componente 8): transcreve e grava o cache, para a Tela de Análise mostrar a letra sem um job de planejar.
            resultado.letra = try await etapaDaLetra(analise: analise, voz: vocal, projetoID: id, idiomaDaLetra: projeto.opcoes.idiomaDaLetra,
                                                     opcoes: opcoes, faixa: .analise, eventos)
            eventos.yield(.etapa("Análise concluída!", fracao: 1.0))
            return resultado
        }

        // 2. Planejamento (ou o plano editado à mão)
        let disponiveis = stems.disponiveis
        let pedidoFinal = montarPedido(opcoes.pedido, extra: opcoes.promptExtra)
        var dados: JSONValor
        var origem: OrigemDoPlano?
        var llm: PlanejadorLLM?
        var v2: JobDoV2?
        var numeroDaVersao: Int?
        if acao == .renderizar, let manual = opcoes.planoManual {
            eventos.yield(.etapa("Validando plano editado...", faixa: .planejamento))
            dados = manual
            origem = .edicao
        } else if acao == .renderizar, let atual = opcoes.versaoDoPlano ?? projeto.versaoAtual {
            eventos.yield(.etapa("Usando plano atual do projeto...", faixa: .planejamento))
            dados = try await repositorio.carregarPlano(versao: atual, em: id)
            numeroDaVersao = atual
        } else {
            var tipo = opcoes.planejador
            if tipo == .automatico { tipo = cofre.temChaveGemini() ? .gemini : .regras }
            if tipo == .regras {
                let regras = try PlanejadorPorRegras(bpmAlvo: opcoes.bpmAlvo, estilo: opcoes.estilo)
                eventos.yield(.etapa("Montando plano determinístico (preset '\(opcoes.estilo)', \(String(format: "%g", opcoes.bpmAlvo)) BPM)...",
                                     faixa: .planejamento))
                dados = regras.planejar(analise, stems: disponiveis)
                origem = .regras
            } else if tipo == .geminiV2 || tipo == .claudeCode || tipo == .meta {
                // tarefa 40.5 (e 45.6): os detalhes da análise (em cache), as ferramentas com o motor e os stems do job, e a sessão do v2, do Gemini
                // ou do Claude pelo Claude Code: o mesmo caminho daqui em diante
                let preparado = try await prepararV2(analise: analise, musica: musica, stems: stems, pastaDoProjeto: pastaDoProjeto, opcoes: opcoes,
                                                     tipo: tipo, projetoID: id, idiomaDaLetra: projeto.opcoes.idiomaDaLetra, eventos)
                resultado.skillsForaDoCatalogo = preparado.foraDoCatalogo
                let planejadorV2 = preparado.job.planejador
                eventos.yield(.etapa("Pedindo arranjo ao \(planejadorV2.nomeParaOUsuario) (\(planejadorV2.rotuloDoModelo))...", faixa: .planejamento))
                let sessao = try await planejadorV2.planejarV2(analise, detalhes: preparado.job.detalhes, pedido: pedidoFinal, stems: disponiveis,
                                                               flags: opcoes.flags, limiares: preparado.job.limiares)
                eventos.yield(.log("\(planejadorV2.nomeParaOUsuario): sessão encerrada (\(sessao.motivoDaParada.rawValue)); "
                                   + "\(sessao.consumo.chamadasDeModelo) chamadas do modelo e "
                                   + "\(sessao.consumo.execucoesDeFerramenta) de ferramenta; plano do registro \(sessao.registro)."))
                dados = sessao.plano
                origem = planejadorV2.origemDoPlano
                v2 = preparado.job
                resultado.sessaoV2 = sessao
                resultado.letra = preparado.job.letra
            } else {
                let escolhido = try fabricaDoGemini(opcoes) { eventos.yield(.log($0)) }
                eventos.yield(.etapa("Pedindo arranjo ao Gemini (\(escolhido.rotulo))...", faixa: .planejamento))
                dados = try await escolhido.planejador.planejar(analise, pedido: pedidoFinal, stems: disponiveis)
                origem = .gemini
                llm = escolhido
            }
        }

        let validacao = validarPlano(dados, analise: analise, stems: disponiveis, flags: opcoes.flags)
        guard validacao.ok else {
            if origem == .edicao { throw ErroDoPipeline.planoEditadoInvalido(validacao.erros) }
            throw PlanoInvalido(erros: validacao.erros)
        }
        for aviso in validacao.avisos { eventos.yield(.log("Aviso: \(aviso)")) }
        resultado.avisos = validacao.avisos
        if let origem {
            let versao = try await repositorio.salvarVersaoDoPlano(dados, origem: origem, planejador: llm == nil ? origem.rawValue : "gemini",
                                                                   transporte: v2 != nil ? v2?.planejador.transporteGravado
                                                                       : (llm == nil ? nil : TipoDeTransporte.interactions.rawValue),
                                                                   modelo: llm?.modelo ?? v2?.planejador.idDoModelo, skills: resultado.sessaoV2?.skills ?? [],
                                                                   flagsEfetivas: flagsDaVersao, letra: v2?.letra?.resumoParaVersao, em: id)
            numeroDaVersao = versao.numero
        }
        if let v2 {
            resultado.lint = lintMusical(dados, analise: analise, detalhes: v2.detalhes, stems: disponiveis, flags: opcoes.flags, limiares: v2.limiares)
        }
        resultado.plano = dados
        resultado.versaoDoPlano = numeroDaVersao
        if acao == .planejar {
            eventos.yield(.etapa("Plano pronto! Você pode revisá-lo/editá-lo ou clicar em Renderizar.", fracao: 1.0))
            resultado.projeto = try await repositorio.carregar(id)
            return resultado
        }

        // 3. Render, com preview parcial opcional
        let filtro = opcoes.secoes.trimmingCharacters(in: .whitespacesAndNewlines)
        func filtrar(_ dados: JSONValor) throws -> (completo: Plano, render: Plano) {
            let completo = try Plano(json: dados)
            return (completo, filtro.isEmpty ? completo : try completo.filtrarSecoes(filtro))
        }
        let (planoCompleto, planoInicial) = try filtrar(dados)
        var plano = planoInicial
        if !filtro.isEmpty {
            eventos.yield(.log("Preview parcial: \(plano.secoes.count)/\(planoCompleto.secoes.count) seções (\(plano.secoes.map(\.nome).joined(separator: ", ")))."))
        }

        eventos.yield(.etapa("Carregando stems e renderizando áudio...", faixa: .render))
        // a harmonia fica carregada quando um re-render pode pedir `harmonia_original` que o plano inicial não usa: a revisão do Gemini
        // clássico e a do v2 (os reparos do verificador só a desligam)
        let revisaoComLLM = (opcoes.revisar && llm != nil) || v2 != nil
        let bateria = disponiveis.contains("drums") ? try await carregarEstereo(stems.pasta.appendingPathComponent("drums.wav")) : nil
        let harmonia = Self.precisaDaHarmonia(plano, revisaoComLLM: revisaoComLLM) ? try await carregarHarmonia(stems) : nil
        let bateriaPecas = try await carregarPecasDeBateria(stems, flags: opcoes.flags)
        let stemsDoRender = StemsDoRender(vocal: try await carregarEstereo(vocal), bateria: bateria, harmonia: harmonia,
                                          samples: try await carregarSamples(em: pastaDoProjeto.appendingPathComponent("samples", isDirectory: true)),
                                          bateriaPecas: bateriaPecas)
        // "metricas": "v2" (B2 da R5b): as métricas v1 e o render.json de sempre, e o metricas-v2.json do Modelo 8 ao lado dele
        // os detalhes da análise vão ao render e ao MIDI, para as flags que os leem não ficarem de fora (Error Scenario 21): com o v2, os dele;
        // sem o v2 e com flags, os do cache de detalhes (calculados uma vez por análise). Sem flags, o render não os recebe (Propriedade 27).
        // Com o v2, a grade neural e o pitch vocal já entraram nos detalhes dele (`prepararV2`): o agente mede a mesma grade do render final
        var detalhesDoRender = v2?.detalhes
        if v2 == nil, !opcoes.flags.isEmpty {
            eventos.yield(.etapa("Calculando os detalhes da análise para as flags do motor...", faixa: .render))
            detalhesDoRender = try await detalhesDoJob(analise: analise, musica: musica, stems: stems, semEles: "as flags que os leem ficam de fora",
                                                       eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-GRADE-NEURAL"), let detalhes = detalhesDoRender {  // tarefa 47.8
            detalhesDoRender = try await comGradeNeural(detalhes, analise: analise, musica: musica, stems: stems, faixa: .render, eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-CHOPS-PITCH-NEURAL"), let detalhes = detalhesDoRender {
            detalhesDoRender = try await comPitchVocal(detalhes, vocal: vocal, faixa: .render, eventos)
        }
        let saturacao = try await pesosDeSaturacaoDoJob(opcoes.flags, log: { eventos.yield(.log($0)) })
        let opcoesDeRender = OpcoesDeRender(buses: Self.busesDoRender(opcoes), metricasV2: true, limiteDeMemoriaMB: limiteDeMemoriaMB,
                                            flags: opcoes.flags, detalhes: detalhesDoRender, pesosDeSaturacao: saturacao)
        func renderizar(_ plano: Plano, faixa: FaixaDeProgresso) async throws -> (ResultadoDoRender, RelatorioCritica) {
            let render: ResultadoDoRender
            do {
                render = try await motor.renderizar(analise: analise, plano: plano, stems: stemsDoRender, opcoes: opcoesDeRender,
                                                    progresso: publicador(faixa, eventos))
            } catch ErroDoMotor.memoria(let mensagem) {
                throw ErroDoPipeline.memoria(mensagem)
            }
            guard let metricas = render.metricas else { throw ErroDoMotor.interno("O render não trouxe as métricas da crítica.") }
            if faixa == .render { eventos.yield(.etapa("Avaliando loudness, balanço voz/base e harmonia...", faixa: .critica)) }
            return (render, julgarCritica(metricas, plano: plano, analise: analise))
        }
        var (render, relatorio) = try await renderizar(plano, faixa: .render)

        // Loop de crítica opcional, só com o LLM do próprio job e com o relatório não ok
        if opcoes.revisar, !relatorio.ok, let llm {
            eventos.yield(.etapa("Revisando plano com \(llm.rotulo) a partir da crítica...", faixa: .revisao))
            do {
                let revisado = try await llm.planejador.revisar(analise, pedido: pedidoFinal, planoAtual: dados,
                                                                relatorio: relatorio.paraDict(), stems: disponiveis)
                let validacaoDaRevisao = validarPlano(revisado, analise: analise, stems: disponiveis, flags: opcoes.flags)
                guard validacaoDaRevisao.ok else { throw PlanoInvalido(erros: validacaoDaRevisao.erros) }
                plano = try filtrar(revisado).render
                eventos.yield(.etapa("Re-renderizando plano revisado...", fracao: 0.92))
                (render, relatorio) = try await renderizar(plano, faixa: .revisao)
                dados = revisado
                numeroDaVersao = try await repositorio.salvarVersaoDoPlano(revisado, origem: .revisao, planejador: "gemini",
                                                                           transporte: TipoDeTransporte.interactions.rawValue,
                                                                           modelo: llm.modelo, skills: [],
                                                                           flagsEfetivas: flagsDaVersao, em: id).numero
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                eventos.yield(.log("Revisão automática ignorada (\(Self.descrever(error))); mantido render inicial."))
            }
        }

        // Verificador com reparo (Algoritmo 10, tarefa 33.7): só no render inteiro, porque os portões conferem o remix todo
        var relatorioDoVerificador: RelatorioDoVerificador?
        // com o v2, o verificador roda sempre (a revisão do v2 parte do relatório dele); com ou sem o v2, ele lê os detalhes que o render
        // recebeu (os mesmos do MIDI): sem eles (sem flags e sem o v2), o portão do atraso da grade não roda
        let verificarRender = opcoes.verificar || v2 != nil
        if verificarRender && !filtro.isEmpty {
            eventos.yield(.log("Verificador desligado no preview parcial: ele confere o render inteiro."))
        } else if verificarRender {
            eventos.yield(.etapa("Conferindo o render nos portões do verificador...", faixa: .critica))
            let limiares = try self.limiares ?? Limiares.doBundle()
            let verificador = Verificador()
            func verificar(_ planoJSON: JSONValor, _ feito: (ResultadoDoRender, RelatorioCritica)) throws -> RelatorioDoVerificador {
                guard let metricas = feito.0.metricasV2 else { throw ErroDoMotor.interno("O render não trouxe as métricas v2 para o verificador.") }
                return try verificador.verificar(metricas, master: SinalDoMaster(feito.0.master), plano: try Plano(json: planoJSON), analise: analise,
                                                 detalhes: opcoesDeRender.detalhes, limiares: limiares)
            }
            do {
                let laco = try await LacoDeVerificacao.executar(
                    plano: dados, render: (render, relatorio), relatorio: try verificar(dados, (render, relatorio)), analise: analise, stems: disponiveis,
                    flags: opcoes.flags, renderizar: { novo in
                        eventos.yield(.etapa("Reparando o plano e renderizando de novo...", faixa: .revisao))
                        return try await renderizar(try Plano(json: novo), faixa: .revisao)
                    },
                    verificar: verificar)
                for rodada in laco.aceitas {
                    numeroDaVersao = try await repositorio.salvarVersaoDoPlano(rodada.plano, origem: .reparo, planejador: "verificador", transporte: nil,
                                                                               modelo: nil, skills: [], flagsEfetivas: flagsDaVersao, reparos: rodada.reparos,
                                                                               letra: v2?.letra?.resumoParaVersao, em: id).numero
                    for reparo in rodada.reparos { eventos.yield(.log("Reparo (\(reparo.portao)): \(reparo.edicao)")) }
                }
                dados = laco.plano
                plano = try Plano(json: dados)
                (render, relatorio) = laco.render
                for portao in laco.relatorio.portoes {
                    eventos.yield(.log("Verificador: \(portao.id) \(portao.reprova ? "reprovou" : "avisou") (seções \(portao.secoes.map(String.init).joined(separator: ", ")))."))
                }
                relatorioDoVerificador = laco.relatorio
                // Error Scenario 17: com o v2 e orçamento restante, a revisão parte do relatório do verificador; ela só fica se reduz a dívida
                // sem portão duro reprovado
                if let job = v2, let sessao = resultado.sessaoV2, !laco.relatorio.aprovado {
                    let restante = opcoes.orcamentoV2.limitado.restante(depois: sessao.consumo)
                    if restante.chamadasDeModelo == 0 {
                        eventos.yield(.log("Revisão do v2 sem orçamento de modelo; mantido o render verificado."))
                    } else {
                        eventos.yield(.etapa("Revisando o plano com o \(job.planejador.nomeParaOUsuario) a partir do verificador...", faixa: .revisao))
                        do {
                            let revisao = try await job.planejador.revisarV2(analise, detalhes: job.detalhes, pedido: pedidoFinal, planoAtual: dados,
                                                                             relatorio: laco.relatorio, stems: disponiveis, flags: opcoes.flags,
                                                                             limiares: job.limiares, restante: restante)
                            resultado.revisaoV2 = revisao
                            let validacaoDaRevisao = validarPlano(revisao.plano, analise: analise, stems: disponiveis, flags: opcoes.flags)
                            guard validacaoDaRevisao.ok else { throw PlanoInvalido(erros: validacaoDaRevisao.erros) }
                            let planoRevisado = try Plano(json: revisao.plano)
                            let feito = try await renderizar(planoRevisado, faixa: .revisao)
                            let relatorioRevisado = try verificar(revisao.plano, feito)
                            if !relatorioRevisado.temPortaoDuroReprovado, relatorioRevisado.divida < laco.relatorio.divida {
                                dados = revisao.plano
                                plano = planoRevisado
                                (render, relatorio) = feito
                                relatorioDoVerificador = relatorioRevisado
                                numeroDaVersao = try await repositorio.salvarVersaoDoPlano(revisao.plano, origem: .revisao, planejador: job.planejador.origemDoPlano.rawValue,
                                                                                           transporte: job.planejador.transporteGravado,
                                                                                           modelo: job.planejador.idDoModeloDaRevisao, skills: revisao.skills,
                                                                                           flagsEfetivas: flagsDaVersao, letra: job.letra?.resumoParaVersao, em: id).numero
                            } else {
                                eventos.yield(.log("Revisão do v2 ignorada (não reduziu a dívida do verificador sem portão duro); mantido o render anterior."))
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            eventos.yield(.log("Revisão automática ignorada (\(Self.descrever(error))); mantido render inicial."))
                        }
                    }
                }
            } catch let erro as ErroDoVerificador {
                // Error Scenarios 12 e 18: o log guarda o plano e as opções (nunca o áudio) para reproduzir o caso num teste
                if case .portaoDuro(_, _, let planoReprovado, let relatorioReprovado) = erro {
                    eventos.yield(.log("Plano do render reprovado: \(EscritorJSON.escrever(planoReprovado, indentacao: nil))"))
                    eventos.yield(.log("Opções do render reprovado: buses \(opcoesDeRender.buses), métricas v2, flags \(opcoesDeRender.flags.sorted())"))
                    eventos.yield(.log("Relatório do verificador: \(EscritorJSON.escrever(relatorioReprovado.paraDict(), indentacao: nil))"))
                }
                throw erro
            }
        }

        // as flags que o motor desligou no render (Error Scenario 21) vão para o log e para os avisos do job
        for aviso in render.avisos { eventos.yield(.log("Aviso: \(aviso)")) }
        resultado.avisos += render.avisos

        // 4. Gravação de WAV, MIDI, stems, plano e relatório
        eventos.yield(.etapa("Salvando arquivos finais...", faixa: .gravacao))
        let job = String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(16))
        let pastaRelativa = "renders/\(job)"
        let pasta = try repositorio.resolverCaminho(pastaRelativa, campo: "renders.pasta", em: id)
        try criarPasta(pasta)
        var arquivos = ["remix.wav"]
        try await motor.gravarWAV(render.master, em: pasta.appendingPathComponent("remix.wav"), bits: 24)
        if opcoes.exportarMIDI {
            // as mesmas flags e os mesmos detalhes do render (ABI 6, tarefa 36.11): o MIDI toca as notas dele
            try await motor.exportarMIDI(analise: analise, plano: plano, destino: pasta.appendingPathComponent("arranjo.mid"),
                                         flags: opcoesDeRender.flags, detalhes: opcoesDeRender.detalhes)
            arquivos.append("arranjo.mid")
        }
        if opcoes.exportarStems, !render.buses.isEmpty {
            try criarPasta(pasta.appendingPathComponent("stems", isDirectory: true))
            // só os 7 buses padrão: os sub-buses espaciais do Atmos não são stems
            for (nome, bus) in render.buses.sorted(by: { $0.key < $1.key }) where Self.buses.contains(nome) {
                try await motor.gravarWAV(bus, em: pasta.appendingPathComponent("stems/\(nome).wav"), bits: 24)
                arquivos.append("stems/\(nome).wav")
            }
        }
        if opcoes.exportarAtmos {  // tarefa 48.8: o master Dolby Atmos (ADM BWF) dos sub-buses espaciais, depois do remix.wav
            eventos.yield(.log("Exportando o master Dolby Atmos (ADM BWF)..."))
            let diretor = try await diretorEspacialDoJob(eventos)
            let atmos = try MasterAtmos.exportar(buses: render.buses, plano: plano, diretor: diretor, pasta: pasta)
            for aviso in atmos.avisos { eventos.yield(.log(aviso)) }
            arquivos += [MasterAtmos.nomeDoWAV, MasterAtmos.nomeDoRelatorio, MasterAtmos.nomeDoSidecar]
        }
        try gravarTexto(EscritorJSON.escrever(dados, indentacao: 2), em: pasta.appendingPathComponent("plano.json"))
        try gravarTexto(EscritorJSON.escrever(relatorio.paraDict(), indentacao: 2), em: pasta.appendingPathComponent("relatorio.json"))
        try gravarTexto(render.json, em: pasta.appendingPathComponent("render.json"))
        arquivos += ["plano.json", "relatorio.json", "render.json"]
        if let metricasV2 = render.metricasV2 {
            try gravarTexto(metricasV2.texto, em: pasta.appendingPathComponent("metricas-v2.json"))
            arquivos.append("metricas-v2.json")
        }
        if let relatorioDoVerificador {
            try gravarTexto(EscritorJSON.escrever(relatorioDoVerificador.paraDict(), indentacao: 2), em: pasta.appendingPathComponent("verificador.json"))
            arquivos.append("verificador.json")
        }
        // o registro da sessão do v2 (e o da revisão), cada uma com o resumo que o Diagnóstico lê, e o lint do plano entregue, que os reparos
        // e a revisão podem ter mudado
        if let v2, let sessao = resultado.sessaoV2 {
            resultado.lint = lintMusical(dados, analise: analise, detalhes: v2.detalhes, stems: disponiveis, flags: opcoes.flags, limiares: v2.limiares)
            try gravarTexto(ResumoDaSessaoV2.jsonl(sessao: sessao, revisao: resultado.revisaoV2), em: pasta.appendingPathComponent("sessao-llm.jsonl"))
            try gravarTexto(EscritorJSON.escrever(lintComoJSON(resultado.lint), indentacao: 2), em: pasta.appendingPathComponent("lint.json"))
            arquivos += ["sessao-llm.jsonl", "lint.json"]
        }

        let registro = RenderDoProjeto(job: job, pasta: pastaRelativa, versaoDoPlano: numeroDaVersao ?? 0, secoes: filtro, arquivos: arquivos,
                                       perfil: RenderDoProjeto.perfilNativo, flagsEfetivas: render.flagsEfetivas,
                                       criadoEm: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        projeto = try await repositorio.atualizar(id) { $0.renders.append(registro) }

        resultado.plano = dados
        resultado.versaoDoPlano = numeroDaVersao
        resultado.marcos = render.marcos
        resultado.duracaoS = (Double(render.master.amostras) / 44100 * 10).rounded() / 10
        resultado.relatorio = relatorio
        resultado.metricasV2 = render.metricasV2
        resultado.masterEstudio = render.masterEstudio
        resultado.relatorioDoVerificador = relatorioDoVerificador
        resultado.render = registro
        resultado.projeto = projeto
        eventos.yield(.etapa("Remix pronto!", fracao: 1.0))
        return resultado
    }

    // MARK: Preparo do A/B (tarefa 31.2; as flags de cada lado desde o A/B das flags, 34.3 a 36.16)

    /// Renderiza, um por vez, cada lado de cada música (a versão do plano com as flags do lado) e prepara a sessão (recorte, medição, igualação
    /// e sorteio). As flags são conferidas no catálogo do motor antes de qualquer render. Com flags diferentes nos dois lados, um trecho que sai
    /// igual, amostra por amostra, recusa a sessão e diz em que músicas: um ensaio assim gasta a escuta à toa.
    private func prepararAB(_ pedido: PedidoDeVersoesAB?, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        guard let pedido, !pedido.musicas.isEmpty else { throw ErroDePreparoAB.pedidoInvalido("O pedido da sessão A/B não tem nenhuma música.") }
        let catalogo = try MotorNativo.catalogoDeFlags()
        let flagsDaBase = try FlagDoMotor.efetivas(pedido.flagsDaLinhaDeBase, catalogo: catalogo)
        let flagsDaCandidata = try FlagDoMotor.efetivas(pedido.flagsDaCandidata, catalogo: catalogo)
        let origemDaBase = OrigemAB(flags: flagsDaBase, plano: pedido.rotuloDaLinhaDeBase)
        let origemDaCandidata = OrigemAB(flags: flagsDaCandidata, plano: pedido.rotuloDaCandidata)
        guard origemDaBase != origemDaCandidata else { throw ErroDePreparoAB.pedidoInvalido("A linha de base e a candidata não podem ter a mesma origem.") }
        if flagsDaBase == flagsDaCandidata, let mesma = pedido.musicas.first(where: { $0.linhaDeBase == $0.candidata }) {
            throw ErroDePreparoAB.pedidoInvalido("Em \(mesma.rotulo), os dois lados têm a mesma versão do plano e as mesmas flags.")
        }
        var pares: [ParAB] = []
        var iguais: [String] = []
        for (n, musica) in pedido.musicas.enumerated() {
            eventos.yield(.etapa("Preparando \(musica.rotulo) (\(n + 1) de \(pedido.musicas.count))...", fracao: 0.9 * Double(n) / Double(pedido.musicas.count)))
            let planos = try await [musica.linhaDeBase, musica.candidata].asyncMap {
                try Plano(json: try await repositorio.carregarPlano(versao: $0, em: musica.projeto))
            }
            let trechos = try TrechosDeVersoesAB.calcular(linhaDeBase: planos[0], candidata: planos[1], compassosDoBuild: pedido.compassosDoBuild,
                                                          compassosDoDrop: pedido.compassosDoDrop)
            let base = try await renderDaVersao(musica.linhaDeBase, flags: pedido.flagsDaLinhaDeBase, efetivas: flagsDaBase, musica: musica, eventos)
            let candidata = try await renderDaVersao(musica.candidata, flags: pedido.flagsDaCandidata, efetivas: flagsDaCandidata, musica: musica, eventos)
            if flagsDaBase != flagsDaCandidata, try await trechosIguais(base, trechos.linhaDeBase, candidata, trechos.candidata) {
                iguais.append(musica.rotulo)
            }
            pares.append(ParAB(
                musica: musica.rotulo,
                linhaDeBase: ComponenteAB(origem: origemDaBase, versaoDoPlano: musica.linhaDeBase, arquivo: base, trecho: trechos.linhaDeBase),
                candidata: ComponenteAB(origem: origemDaCandidata, versaoDoPlano: musica.candidata, arquivo: candidata, trecho: trechos.candidata)))
        }
        guard iguais.isEmpty else { throw ErroDePreparoAB.trechosIguais(musicas: iguais) }
        eventos.yield(.etapa("Medindo e igualando os trechos...", fracao: 0.9))
        let id = UUID()
        let sessao = try await PreparoAB.preparar(PedidoDeSessaoAB(tipo: pedido.tipo, semente: pedido.semente, pares: pares, repeticoes: pedido.repeticoes,
                                                                   controles: pedido.controles),
                                                  motor: motor, pasta: armazemAB.pasta(de: id), id: id)
        try await armazemAB.salvar(sessao)
        eventos.yield(.etapa("Sessão A/B pronta!", fracao: 1.0))
        var resultado = ResultadoDoJob()
        resultado.sessaoAB = id
        return resultado
    }

    /// O `remix.wav` do render completo da versão do plano com as flags do lado. Sem flags, o render sem flags que o projeto já tem (a
    /// Propriedade 27 o prende), ou um novo. Com flags, sempre um render novo: as constantes das flags mudam de um build para outro ("cada valor
    /// pede um build"), e um render antigo com a flag pode ser de outro valor. As flags pedidas precisam ficar efetivas; uma que o motor deixou de
    /// fora recusa a sessão, com os avisos dele.
    private func renderDaVersao(_ versao: Int, flags: Set<FlagDoMotor.ID>, efetivas: [FlagDoMotor.ID], musica: MusicaDeVersoesAB,
                                _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> URL {
        let id = musica.projeto
        func arquivo(_ render: RenderDoProjeto) throws -> URL? {
            guard render.arquivos.contains("remix.wav") else { return nil }
            let url = try repositorio.resolverCaminho(render.pasta, campo: "renders.pasta", em: id).appendingPathComponent("remix.wav")
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        if flags.isEmpty {
            for render in try await repositorio.carregar(id).renders.reversed() where render.versaoDoPlano == versao
                && render.perfil == RenderDoProjeto.perfilNativo && render.flagsEfetivas.isEmpty && render.secoes.isEmpty {
                if let url = try arquivo(render) { return url }
            }
        }
        var opcoes = OpcoesDoJob()
        opcoes.versaoDoPlano = versao
        opcoes.flags = flags
        let resultado = try await executar(.renderizar, projeto: id, opcoes: opcoes, eventos: eventos)
        guard let render = resultado.render, let url = try arquivo(render) else { throw ErroDoMotor.interno("O render da versão \(versao) não deixou o remix.wav.") }
        guard render.flagsEfetivas == efetivas else {
            throw ErroDePreparoAB.flagsIgnoradas(musica: musica.rotulo, avisos: resultado.avisos.filter { $0.hasPrefix("Flag ") })
        }
        return url
    }

    /// Se os dois trechos saem iguais, amostra por amostra. Um trecho que não cabe no arquivo não é igual a nada: o preparo o recusa depois,
    /// com o erro dele.
    private func trechosIguais(_ a: URL, _ trechoA: TrechoAB, _ b: URL, _ trechoB: TrechoAB) async throws -> Bool {
        guard let x = try? await motor.decodificar(a).recorte(inicio: trechoA.inicioS, fim: trechoA.fimS),
              let y = try? await motor.decodificar(b).recorte(inicio: trechoB.inicioS, fim: trechoB.fimS),
              x.canais == y.canais, x.amostras == y.amostras else { return false }
        for canal in 0..<x.canais where !x.comCanal(canal, { pa in y.comCanal(canal) { pb in pa.elementsEqual(pb) } }) { return false }
        return true
    }

    // MARK: Etapas

    private func gerarMusicaDeTeste(_ projeto: inout Projeto, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ResultadoDoJob {
        eventos.yield(.etapa("Gerando música de teste (118 BPM, Lá menor)...", fracao: 0.30))
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let pasta = repositorio.pasta(de: projeto.id)
        try criarPasta(pasta.appendingPathComponent("fonte", isDirectory: true))
        try criarPasta(pasta.appendingPathComponent("stems", isDirectory: true))
        let fonte = pasta.appendingPathComponent("fonte/musica_teste.wav")
        try await motor.gravarWAV(mix, em: fonte, bits: 16)  // os stems já vêm quantizados em PCM_16, como o Python os grava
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

    /// Projeto (stems prontos), depois `htdemucs-cpp/<chave>`, depois `htdemucs/<chave>`; sem nenhum (ou com "Separar de novo"), a
    /// separação nativa. Os pesos só são baixados com a confirmação do usuário (`permitirDownloadDosPesos`). Com o separador em CoreML, só os
    /// stems do projeto e os de `htdemucs-coreml/<chave>`; sem eles, a separação em CoreML, que nunca baixa o modelo.
    private func obterStems(_ musica: URL, chave: String, pastaDoProjeto: URL, opcoes: OpcoesDoJob,
                            _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> StemsEncontrados {
        if opcoes.separador == .stemsProntos {
            let pasta = pastaDoProjeto.appendingPathComponent("stems", isDirectory: true)
            let prontos = try await PastaDeStems(pasta: pasta).separar(musica)
            eventos.yield(.etapa("Carregando stems enviados...", fracao: 0.15))
            return StemsEncontrados(pasta: prontos.pasta, origem: .projeto, disponiveis: prontos.disponiveis())
        }
        if !opcoes.separarDeNovo, let achados = caches.buscarStems(chave: chave, pastaDoProjeto: pastaDoProjeto, separador: opcoes.separador) {
            eventos.yield(.etapa(achados.origem == .projeto ? "Carregando stems enviados..." : "Usando os stems do cache (\(achados.origem.rawValue))...",
                                 fracao: 0.15))
            return achados
        }
        if opcoes.separador == .demucsCoreML {
            guard let compilado = try await separadorCoreML() else { throw ErroDoPipeline.separacaoCoreMLIndisponivel }
            eventos.yield(.etapa("Separando stems com o HTDemucs em CoreML...", faixa: .separacao))
            let identificador = ModelosOpcionais.identificadorDaSeparacao
            let separador = SeparadorCoreML(motor: motor, caches: caches, separarDeNovo: true) {
                try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: identificador)
            }
            let separados = try await separador.separar(musica, progresso: publicador(.separacao, eventos))
            return StemsEncontrados(pasta: separados.pasta, origem: .htdemucsCoreML, disponiveis: separados.disponiveis())
        }
        if opcoes.separador == .demucsCoreMLPro {
            guard let compiladoSeparador = try await separadorCoreML() else { throw ErroDoPipeline.separacaoCoreMLIndisponivel }
            guard let compiladoRefinador = try await refinadorVocalCoreML() else { throw ErroDoPipeline.refinoVocalCoreMLIndisponivel }
            eventos.yield(.etapa("Separando stems em 2 estágios (HTDemucs + Mel-Band RoFormer CoreML)...", faixa: .separacao))
            let idSeparador = ModelosOpcionais.identificadorDaSeparacao
            let idRefinador = ModelosOpcionais.identificadorDoRefinoVocal
            let separador = SeparadorCoreMLPro(
                motor: motor, caches: caches, separarDeNovo: true,
                carregarSeparador: { try ModeloDeSeparacaoCoreML(compilado: compiladoSeparador, identificador: idSeparador) },
                carregarRefinador: { try ModeloDeRefinoVocalCoreML(compilado: compiladoRefinador, identificador: idRefinador) }
            )
            let separados = try await separador.separar(musica, progresso: publicador(.separacao, eventos))
            return StemsEncontrados(pasta: separados.pasta, origem: .htdemucsRoformer, disponiveis: separados.disponiveis())
        }
        if await pesos.situacao() != .verificado {
            guard opcoes.permitirDownloadDosPesos else { throw ErroDoPipeline.downloadDosPesosNaoConfirmado }
            eventos.yield(.etapa("Baixando os pesos do htdemucs (84 MB) do Hugging Face...", faixa: .separacao))
            _ = try await pesos.baixar()
        }
        eventos.yield(.etapa("Separando stems com Demucs (pode levar alguns minutos na CPU)...", faixa: .separacao))
        let separador = SeparadorNativo(motor: motor, caches: caches, pesos: pesos, opcoes: opcoes.separacao, separarDeNovo: true)
        let separados = try await separador.separar(musica, progresso: publicador(.separacao, eventos))
        return StemsEncontrados(pasta: separados.pasta, origem: .htdemucsCpp, disponiveis: separados.disponiveis())
    }

    /// O preparo do planejador v2 (tarefa 40.5): os detalhes da análise, uma vez por análise e em cache, com a grade neural e o pitch vocal das
    /// flags (os mesmos que o render final recebe, para as prévias e a verificação do agente medirem o que vai ser exportado); os stems do render
    /// para as prévias e a verificação; o catálogo de skills (as de fora vão para o log); e o planejador da fábrica. Sem os detalhes (o motor
    /// recusou), o v2 segue sem eles: o lint e o verificador não rodam as regras que os leem.
    /// Alguma seção da análise tem voz suficiente para valer a pena transcrever (R: `Secao.vocal >= 0,1`).
    static func precisaTranscrever(_ analise: Analise) -> Bool { analise.secoes.contains { $0.vocal >= 0.1 } }

    /// A Etapa da Letra (Componente 8): respeita a Chave da Letra, transcreve (ou reaproveita o cache) e alinha. `nil` quando a Chave está desligada,
    /// não há voz nem Letra Colada, o transcritor está indisponível ou o idioma não foi decidido — o job segue sem letra, com log, nunca erro (R1.6).
    /// Só o cancelamento sobe como `CancellationError`, e nele nada é gravado no cache.
    func etapaDaLetra(analise: Analise, voz: URL, projetoID: Projeto.ID, idiomaDaLetra: String?, opcoes: OpcoesDoJob,
                      faixa faixaDaLetra: FaixaDeProgresso, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> LetraAlinhada? {
        guard opcoes.letraParaOPlanejador else { return nil }                        // R9.4: Chave desligada
        let colada = repositorio.lerLetraColada(projetoID)
        let coladaLinhas = colada.map(LetraColada.ler) ?? []
        guard Self.precisaTranscrever(analise) || !coladaLinhas.isEmpty else { return nil }   // R1.9: sem voz nem colada
        let transcritor = fabricaDoTranscritor()
        let id = transcritor.identificador
        let cache = CacheDaLetra(caches: caches)

        func alinharSoColada() -> LetraAlinhada? {
            guard !coladaLinhas.isEmpty else { return nil }
            return AlinhadorDaLetra.alinhar(transcricao: nil, analise: analise, colada: coladaLinhas, idioma: "", como: .unico, transcritor: id)
        }

        guard await transcritor.disponivel() else {                                  // R1.4 / R5.13
            eventos.yield(.log("Letra: transcritor de voz indisponível; seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))
            return alinharSoColada()
        }
        let preferencia: PreferenciaDeIdioma = idiomaDaLetra.map { .fixo($0) } ?? .automatico
        let decisao: EscolhaDoIdioma.Resultado
        do {
            decisao = try await EscolhaDoIdioma.decidir(preferencia: preferencia, colada: colada, transcritor: transcritor,
                                                        voz: voz, analise: analise, cache: cache)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Task.isCancelled { throw CancellationError() }
            eventos.yield(.log("Letra: escolha do idioma falhou (\(Self.descrever(error))); seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))   // R1.6
            return alinharSoColada()
        }
        guard let idioma = decisao.idioma else {                                     // R3.9 / R1.5
            eventos.yield(.log("Letra: idioma não decidido; seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))
            return alinharSoColada()
        }

        var transcricao: TranscricaoDaVoz?
        if Self.precisaTranscrever(analise) {
            eventos.yield(.etapa("Transcrevendo a voz para a letra...", faixa: faixaDaLetra))
            let progresso: @Sendable (Double) -> Void = { f in eventos.yield(.progresso(faixaDaLetra.fracaoGlobal(f))) }
            do {
                if let doCache = try cache.lerTranscricao(voz: voz, transcritor: id, idioma: idioma) {
                    transcricao = doCache
                } else if let nova = try await transcritor.transcrever(voz, idioma: idioma, progresso: progresso) {
                    try Task.checkCancellation()                                      // R2.3: um cancelamento no fim não grava cache nem usa o parcial
                    _ = try? cache.gravarTranscricao(nova, voz: voz, transcritor: id)
                    transcricao = nova
                }
            } catch is CancellationError {
                throw CancellationError()                                             // R2.3: cancelamento sobe; nada gravado
            } catch {
                if Task.isCancelled { throw CancellationError() }
                eventos.yield(.log("Letra: transcrição falhou (\(Self.descrever(error))); seguindo \(coladaLinhas.isEmpty ? "sem letra" : "só com a letra colada")."))   // R1.6
            }
        }
        guard transcricao != nil || !coladaLinhas.isEmpty else { return nil }

        let letra = AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analise, colada: coladaLinhas,
                                             idioma: idioma, como: decisao.como, transcritor: id)
        eventos.yield(.log("Letra: \(letra.origem.rawValue), idioma \(letra.idioma), como \(letra.comoEscolhido.rawValue); "
                           + "\(letra.numeroDePalavras) palavras, \(letra.linhas.count) linhas, \(letra.ganchos.count) ganchos."))
        return letra
    }

    /// A Letra Alinhada montada sem job, para a Tela de Análise (R11.6): a Transcrição do cache (se houver) + a Letra Colada, pelo Alinhador —
    /// espelha `analiseEmCache`. Nunca transcreve. `nil` sem análise em cache, ou sem transcrição nem colada.
    public func letraEmCache(de projeto: Projeto) -> LetraAlinhada? {
        guard let musica = projeto.musica, let (analise, _) = analiseEmCache(de: projeto),
              let stems = caches.buscarStems(chave: musica.chave, pastaDoProjeto: repositorio.pasta(de: projeto.id),
                                             separador: TipoDeSeparador(salvo: projeto.opcoes.separador)) else { return nil }
        let voz = stems.pasta.appendingPathComponent("vocals.wav")
        let colada = repositorio.lerLetraColada(projeto.id)
        let coladaLinhas = colada.map(LetraColada.ler) ?? []
        let id = fabricaDoTranscritor().identificador
        let cache = CacheDaLetra(caches: caches)
        let decisao = try? cache.lerDecisaoDeIdioma(voz: voz, transcritor: id)
        let idioma = projeto.opcoes.idiomaDaLetra ?? decisao?.idioma
        let transcricao: TranscricaoDaVoz? = idioma.flatMap { try? cache.lerTranscricao(voz: voz, transcritor: id, idioma: $0) }
        guard transcricao != nil || !coladaLinhas.isEmpty else { return nil }
        let como: ComoEscolhido = projeto.opcoes.idiomaDaLetra != nil ? .fixado : (decisao?.como ?? .unico)
        return AlinhadorDaLetra.alinhar(transcricao: transcricao, analise: analise, colada: coladaLinhas,
                                        idioma: idioma ?? "", como: como, transcritor: id)
    }

    private func prepararV2(analise: Analise, musica: URL, stems: StemsEncontrados, pastaDoProjeto: URL, opcoes: OpcoesDoJob, tipo: TipoDePlanejador,
                            projetoID: Projeto.ID, idiomaDaLetra: String?,
                            _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> (job: JobDoV2, foraDoCatalogo: [SkillForaDoCatalogo]) {
        eventos.yield(.etapa("Calculando os detalhes da análise para o planejador v2...", faixa: .planejamento))
        let vocal = stems.pasta.appendingPathComponent("vocals.wav")
        var detalhes = try await detalhesDoJob(analise: analise, musica: musica, stems: stems, semEles: "o planejador v2 segue sem eles", eventos)
        // a mesma ordem do render sem o v2: a grade e depois o pitch vocal
        if opcoes.flags.contains("F-GRADE-NEURAL"), let lidos = detalhes {
            detalhes = try await comGradeNeural(lidos, analise: analise, musica: musica, stems: stems, faixa: .planejamento, eventos)
        }
        if opcoes.flags.contains("F-CHOPS-PITCH-NEURAL"), let lidos = detalhes {
            detalhes = try await comPitchVocal(lidos, vocal: vocal, faixa: .planejamento, eventos)
        }
        let bateria = stems.disponiveis.contains("drums") ? try await carregarEstereo(stems.pasta.appendingPathComponent("drums.wav")) : nil
        let bateriaPecas = try await carregarPecasDeBateria(stems, flags: opcoes.flags)
        let stemsDoRender = StemsDoRender(vocal: try await carregarEstereo(vocal), bateria: bateria, harmonia: try await carregarHarmonia(stems),
                                          samples: try await carregarSamples(em: pastaDoProjeto.appendingPathComponent("samples", isDirectory: true)),
                                          bateriaPecas: bateriaPecas)
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        for fora in catalogo.foraDoCatalogo { eventos.yield(.log(fora.mensagem)) }
        let limiares = try self.limiares ?? Limiares.doBundle()
        let rag: ServicoRAGLocal?
        do {
            let servico = try ServicoRAGLocal(bancoURL: caches.arquivoBancoRAG)
            let flagsDoCatalogo = (try? MotorNativo.catalogoDeFlags()) ?? []
            let stats = try await servico.inicializar(catalogo: catalogo, limiares: limiares, flags: flagsDoCatalogo)
            eventos.yield(.log("RAG local pronto: \(stats.totalTrechos) trechos (\(stats.carregadoDoCache ? "cache SQLite" : "indexados agora"))."))
            rag = servico
        } catch {
            eventos.yield(.log("Aviso: RAG local indisponível (\(Self.descrever(error))); seguindo sem busca local."))
            rag = nil
        }
        let letra = try await etapaDaLetra(analise: analise, voz: vocal, projetoID: projetoID, idiomaDaLetra: idiomaDaLetra, opcoes: opcoes,
                                           faixa: .planejamento, eventos)
        let ferramentas = FerramentasV2(
            motor: MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stemsDoRender, flags: opcoes.flags, detalhes: detalhes,
                                             limiteDeMemoriaMB: limiteDeMemoriaMB,
                                             pesosDeSaturacao: try await pesosDeSaturacaoDoJob(opcoes.flags, log: nil)),
            skills: catalogo, audioExperimental: tipo == .geminiV2 ? opcoes.audioExperimental : false, rag: rag, letra: letra)
        let faixa = FaixaDeProgresso.planejamento
        let log: @Sendable (String) -> Void = { eventos.yield(.log($0)) }
        let progresso: @Sendable (Double) -> Void = { eventos.yield(.progresso(faixa.fracaoGlobal($0))) }
        let planejador: any PlanejadorAgentico = switch tipo {
        case .claudeCode: try fabricaDoClaudeCode(opcoes, ferramentas, log, progresso)
        case .meta: try fabricaDoMeta(opcoes, ferramentas, log, progresso)
        default: try fabricaDoGeminiV2(opcoes, ferramentas, log, progresso)
        }
        return (JobDoV2(planejador: planejador, detalhes: detalhes, limiares: limiares, letra: letra), catalogo.foraDoCatalogo)
    }

    /// Os detalhes da análise do job (tarefa 30.5), lidos do cache ou calculados e guardados, com a bateria que só eles leem. Sem eles (o motor
    /// recusou), devolve `nil` e diz no log por quê e o que segue sem eles (`semEles`); o cancelamento passa adiante.
    private func detalhesDoJob(analise: Analise, musica: URL, stems: StemsEncontrados, semEles: String,
                               _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise? {
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        do {
            let (lidos, doCache) = try await CacheDeDetalhes(caches: caches).detalharComCache(
                motor: motor, mix: musica, vocal: stems.pasta.appendingPathComponent("vocals.wav"), base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis)), bateria: stems.disponiveis.contains("drums") ? caminho("drums") : nil,
                analise: analise)
            if doCache { eventos.yield(.log("Detalhes da análise reaproveitados do cache em disco.")) }
            return lidos
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Detalhes da análise indisponíveis (\(Self.descrever(error))); \(semEles)."))
            return nil
        }
    }

    /// A pasta dos modelos da F-SAT-NEURAL, só com a flag (tarefa 47.9). Sem eles, ou com o erro de lê-los, nula: o motor desliga a flag com o
    /// aviso. `log` nulo cala as linhas (a prévia do planejador pede os mesmos pesos, e o log fica com as do render); o cancelamento passa adiante.
    private func pesosDeSaturacaoDoJob(_ flags: Set<FlagDoMotor.ID>, log: (@Sendable (String) -> Void)?) async throws -> URL? {
        guard flags.contains("F-SAT-NEURAL") else { return nil }
        do {
            guard let pasta = try await pesosDeSaturacao() else {
                log?("Modelos de saturação neural não instalados: a F-SAT-NEURAL fica de fora.")
                return nil
            }
            return pasta
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            log?("Modelos de saturação neural indisponíveis (\(Self.descrever(error))): a F-SAT-NEURAL fica de fora.")
            return nil
        }
    }

    /// O diretor espacial do master Atmos (tarefa 48.7), ou nulo. Sem o modelo, ou com o erro de carregá-lo, nulo: o `MasterAtmos` usa o palco
    /// determinístico, e o erro vai para o log em vez de derrubar o job depois do `remix.wav`; o cancelamento passa adiante.
    private func diretorEspacialDoJob(_ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> (any DiretorEspacial)? {
        do {
            return try await diretorEspacial()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Diretor espacial neural indisponível (\(Self.descrever(error))): usando palco Atmos determinístico."))
            return nil
        }
    }

    /// Os detalhes do render com a grade neural do modelo instalado (tarefa 47.8), lida do cache ou calculada e guardada. Sem o modelo, ou sem a
    /// grade, os detalhes seguem como estão e o motor desliga a F-GRADE-NEURAL com o aviso; o cancelamento passa adiante. `faixa` é a etapa do
    /// job em que ela roda: o planejamento com o v2, o render sem ele.
    private func comGradeNeural(_ detalhes: DetalhesDaAnalise, analise: Analise, musica: URL, stems: StemsEncontrados, faixa: FaixaDeProgresso,
                                _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise {
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        do {
            guard let modelo = try await modeloDeGrade() else {
                eventos.yield(.log("Modelo de grade neural não instalado: a F-GRADE-NEURAL fica de fora."))
                return detalhes
            }
            eventos.yield(.etapa("Calculando a grade neural...", faixa: faixa))
            let (grade, doCache) = try await CacheDaGradeNeural(caches: caches).gradeComCache(
                motor: motor, mix: musica, vocal: stems.pasta.appendingPathComponent("vocals.wav"), base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis)), analise: analise, modelo: modelo)
            guard let grade else {
                eventos.yield(.log("A grade neural não saiu (a música é curta demais ou a análise não tem compasso): a F-GRADE-NEURAL fica de fora."))
                return detalhes
            }
            if doCache { eventos.yield(.log("Grade neural reaproveitada do cache em disco.")) }
            eventos.yield(.log("Grade neural: tempo 1 deslocado \(grade.deslocamentoTempos) tempo(s), confiança \(String(format: "%.2f", grade.confiancaDownbeat))."))
            return try detalhes.comGradeNeural(grade)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Grade neural indisponível (\(Self.descrever(error))): a F-GRADE-NEURAL fica de fora."))
            return detalhes
        }
    }

    /// Os detalhes com o contorno F0 vocal neural (`f0_vocal`), lido do cache ou calculado pelo modelo instalado. Sem o modelo ou com erro
    /// recuperável, os detalhes seguem sem ele e o motor desliga a `F-CHOPS-PITCH-NEURAL` com aviso; o cancelamento passa adiante. `faixa` é a
    /// etapa do job em que ele roda: o planejamento com o v2, o render sem ele.
    private func comPitchVocal(_ detalhes: DetalhesDaAnalise, vocal: URL, faixa: FaixaDeProgresso,
                               _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise {
        do {
            guard let modelo = try await modeloDePitchVocal() else {
                eventos.yield(.log("Modelo de pitch vocal não instalado: a F-CHOPS-PITCH-NEURAL fica de fora."))
                return detalhes
            }
            eventos.yield(.etapa("Extraindo o contorno F0 vocal neural...", faixa: faixa))
            let (pitch, doCache) = try await CacheDePitchVocal(caches: caches).pitchComCache(motor: motor, vocal: vocal, modelo: modelo)
            guard let pitch else {
                eventos.yield(.log("O contorno F0 vocal não saiu (vocal vazio): a F-CHOPS-PITCH-NEURAL fica de fora."))
                return detalhes
            }
            if doCache { eventos.yield(.log("Contorno F0 vocal reaproveitado do cache em disco.")) }
            let comVoz = pitch.confianca.filter { $0 >= 0.65 }.count
            eventos.yield(.log("Pitch vocal neural: \(comVoz)/\(pitch.f0Hz.count) quadros com voz."))
            return try detalhes.comPitchVocal(pitch)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Pitch vocal neural indisponível (\(Self.descrever(error))): a F-CHOPS-PITCH-NEURAL fica de fora."))
            return detalhes
        }
    }

    /// Divide `drums.wav` em `kick`, `snare`, `toms` e `cymbals` no cache isolado `stems/drumsep/<chave_do_drums>/` quando `F-BATERIA-PECAS`
    /// está ligada e o modelo DrumSep está instalado. Sem o modelo ou com erro recuperável, devolve os stems intactos e o motor desliga a flag
    /// com o aviso padrão; o cancelamento passa adiante.
    private func comSubStemsDeBateria(_ stems: StemsEncontrados, opcoes: OpcoesDoJob,
                                      _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> StemsEncontrados {
        do {
            guard let compilado = try await divisorDeBateriaCoreML() else {
                eventos.yield(.log("Modelo Drum Splitter não instalado: a F-BATERIA-PECAS fica de fora."))
                return stems
            }
            let drumsURL = stems.pasta.appendingPathComponent("drums.wav")
            guard FileManager.default.fileExists(atPath: drumsURL.path) else { return stems }
            eventos.yield(.etapa("Dividindo bateria em peças (DrumSep CoreML)...", faixa: .separacao))
            let id = ModelosOpcionais.identificadorDoDrumSplitter
            let divisor = DivisorDeBateriaCoreML(motor: motor, caches: caches, separarDeNovo: opcoes.separarDeNovo) {
                try ModeloDeSeparacaoCoreML(compilado: compilado, identificador: id)
            }
            let (pastaPecas, doCache) = try await divisor.dividir(drumsURL, progresso: publicador(.separacao, eventos))
            if doCache { eventos.yield(.log("Sub-stems da bateria (DrumSep) reaproveitados do cache em disco.")) }
            return StemsEncontrados(
                pasta: stems.pasta,
                origem: stems.origem,
                disponiveis: stems.disponiveis.union(Stems.subStemsDeBateriaDisponiveis),
                pastaSubStemsDeBateria: pastaPecas
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Drum Splitter indisponível (\(Self.descrever(error))): a F-BATERIA-PECAS fica de fora."))
            return stems
        }
    }

    /// Carrega os 4 sub-stems da bateria (`kick`, `snare`, `toms`, `cymbals`) apenas quando `F-BATERIA-PECAS` está nas flags e o cache está
    /// completo, evitando uso extra de RAM quando a flag não é usada.
    private func carregarPecasDeBateria(_ stems: StemsEncontrados, flags: Set<FlagDoMotor.ID>) async throws -> [AudioNativo?] {
        guard flags.contains("F-BATERIA-PECAS"), let pasta = stems.pastaSubStemsDeBateria,
              DivisorDeBateriaCoreML.temTodasAsPecas(em: pasta) else {
            return [nil, nil, nil, nil]
        }
        return try await Stems.pecasDeBateria.asyncMap { nome in
            try await carregarEstereo(pasta.appendingPathComponent("\(nome).wav"))
        }
    }

    /// `Stems.carregar(nome, SR)`: estéreo a 44.100 Hz.
    private func carregarEstereo(_ url: URL) async throws -> AudioNativo {
        try await motor.converter(try await motor.decodificar(url), taxa: 44100, canais: 2)
    }

    private func carregarHarmonia(_ stems: StemsEncontrados) async throws -> AudioNativo? {
        switch Self.fonteDaHarmonia(stems.disponiveis) {
        case .arquivo(let nome): return try await carregarEstereo(stems.pasta.appendingPathComponent("\(nome).wav"))
        case .hpssDoInstrumental:
            let instrumental = try await carregarEstereo(stems.pasta.appendingPathComponent("instrumental.wav"))
            let harmonia = try await motor.harmoniaDoInstrumental(instrumental)
            try await motor.gravarWAV(harmonia, em: stems.pasta.appendingPathComponent("harmonia.wav"), bits: 16)  // em cache, PCM_16 como o sf.write do Python
            return harmonia
        case nil: return nil
        }
    }

    /// `KitDeBateria.carregar`: cada sample presente vai para 44.100 Hz, mantendo os canais (até 2); o que falta fica com o kit sintetizado.
    func carregarSamples(em pasta: URL) async throws -> [AudioNativo?] {
        var samples: [AudioNativo?] = []
        for nome in Self.samplesDoKit {
            let arquivo = pasta.appendingPathComponent("\(nome).wav")
            guard FileManager.default.fileExists(atPath: arquivo.path) else { samples.append(nil); continue }
            let audio = try await motor.decodificar(arquivo)
            samples.append(try await motor.converter(audio, taxa: 44100, canais: min(2, audio.canais)))
        }
        return samples
    }

    /// O progresso fino do motor dentro da faixa, no máximo ~20 atualizações por segundo.
    private func publicador(_ faixa: FaixaDeProgresso, _ eventos: AsyncStream<EventoDoJob>.Continuation) -> @Sendable (Progresso) -> Void {
        let limite = UltimaPublicacao(intervalo: .milliseconds(50))
        return { p in if limite.devePublicar(final: p.fracao >= 1.0) { eventos.yield(.progresso(faixa.fracaoGlobal(p.fracao))) } }
    }

    public static func descrever(_ erro: any Error) -> String { (erro as? LocalizedError)?.errorDescription ?? String(describing: erro) }

    private func criarPasta(_ url: URL) throws {
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        catch { throw ErroDePersistencia.gravacao(arquivo: url.lastPathComponent, motivo: error.localizedDescription) }
    }

    private func gravarTexto(_ texto: String, em url: URL) throws {
        do { try Data(texto.utf8).write(to: url, options: .atomic) }
        catch { throw ErroDePersistencia.gravacao(arquivo: url.lastPathComponent, motivo: error.localizedDescription) }
    }
}

private extension Array {
    func asyncMap<T>(_ transformar: (Element) async throws -> T) async rethrows -> [T] {
        var saida: [T] = []
        for item in self { saida.append(try await transformar(item)) }
        return saida
    }
}

private extension Optional {
    func asyncMap<T>(_ transformar: (Wrapped) async throws -> T) async rethrows -> T? {
        switch self {
        case .some(let valor): try await transformar(valor)
        case .none: nil
        }
    }
}
