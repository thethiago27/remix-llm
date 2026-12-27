import Foundation

// As etapas do `Pipeline.executar`, cada uma com a entrada e a saída explícitas: o contexto do job, os stems e a análise (aqui), o planejamento
// (`Pipeline+Planejamento`), o render e a crítica (`Pipeline+Render`), a revisão e a verificação (`Pipeline+Revisao`) e a gravação
// (`Pipeline+Gravacao`).

/// O que todas as etapas de um job leem: o projeto, as opções, a música e para onde vão os eventos.
struct ContextoDoJob {
    let acao: AcaoDoJob
    /// O projeto pedido pelo job: o da pasta, que é o que vale mesmo se o `projeto.json` dela trouxer outro id.
    let id: Projeto.ID
    let projeto: Projeto
    let opcoes: OpcoesDoJob
    let pastaDoProjeto: URL
    /// O arquivo da música do projeto, conferido no disco.
    let musica: URL
    /// A chave da música nos caches.
    let chaveDaMusica: String
    /// As flags conferidas no catálogo do motor, gravadas em cada versão do plano (33.2).
    let flagsDaVersao: [FlagDoMotor.ID]
    /// O pedido do usuário com as instruções extras, para o planejador e as revisões.
    let pedidoFinal: String
    let eventos: AsyncStream<EventoDoJob>.Continuation
    /// Lê cada arquivo de áudio uma vez no job (item 1.2 do mapeamento de 22/12).
    let leitor: LeitorDeAudio
}

extension StemsEncontrados {
    /// O WAV de um stem na pasta dos stems.
    func arquivo(_ nome: String) -> URL { pasta.appendingPathComponent("\(nome).wav") }
    var vocal: URL { arquivo("vocals") }
}

extension Pipeline {
    /// O contexto do job, com as conferências que vêm antes de qualquer trabalho: as flags no catálogo do motor (33.2: uma flag fora dele só
    /// falharia no render), o Claude Code ou o Codex (sem o programa ou sem o login da assinatura o job falha logo, e nada é renderizado) e a música.
    func contextoDoJob(_ acao: AcaoDoJob, id: Projeto.ID, projeto: Projeto, opcoes: OpcoesDoJob,
                       eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> ContextoDoJob {
        let usaFlags = acao == .completo || acao == .planejar || acao == .renderizar
        let flagsDaVersao = try usaFlags ? FlagDoMotor.efetivas(opcoes.flags, catalogo: MotorNativo.catalogoDeFlags()) : []
        if opcoes.planejador == .claudeCode, opcoes.planeja(acao, versaoAtual: projeto.versaoAtual) {
            try await conferenciaDoClaudeCode(opcoes)
        }
        if opcoes.planejador == .codex, opcoes.planeja(acao, versaoAtual: projeto.versaoAtual) {
            try await conferenciaDoCodex(opcoes)
        }
        guard let musicaDoProjeto = projeto.musica else { throw ErroDoPipeline.semMusica }
        let musica = try repositorio.resolverCaminho(musicaDoProjeto.arquivo, campo: "musica.arquivo", em: id)
        guard FileManager.default.fileExists(atPath: musica.path) else { throw ErroDoPipeline.semMusica }
        return ContextoDoJob(acao: acao, id: id, projeto: projeto, opcoes: opcoes, pastaDoProjeto: repositorio.pasta(de: id), musica: musica,
                             chaveDaMusica: musicaDoProjeto.chave, flagsDaVersao: flagsDaVersao,
                             pedidoFinal: montarPedido(opcoes.pedido, extra: opcoes.promptExtra), eventos: eventos,
                             leitor: LeitorDeAudio(motor: motor))
    }

    /// Os stems do job: os do projeto, os do cache ou os da separação; com a F-BATERIA-PECAS, também as peças da bateria.
    func stemsDoJob(_ contexto: ContextoDoJob) async throws -> StemsEncontrados {
        let stems = try await obterStems(contexto.musica, chave: contexto.chaveDaMusica, pastaDoProjeto: contexto.pastaDoProjeto,
                                         opcoes: contexto.opcoes, contexto.eventos)
        guard contexto.opcoes.flags.contains("F-BATERIA-PECAS"), stems.disponiveis.contains("drums") else { return stems }
        return try await comSubStemsDeBateria(stems, opcoes: contexto.opcoes, contexto.eventos)
    }

    /// A análise (BPM, tom, seções, baixo e acordes): do cache em disco, ou do motor quando o usuário pede para recalcular.
    func analisar(_ contexto: ContextoDoJob, stems: StemsEncontrados) async throws -> Analise {
        let eventos = contexto.eventos, musica = contexto.musica
        eventos.yield(.etapa("Analisando BPM, tom, seções, baixo e acordes...", faixa: .analise))
        let vocal = stems.vocal
        let base = Self.baseDaAnalise(stems.disponiveis).map(stems.arquivo)
        let harmonia = Self.harmoniaDaAnalise(stems.disponiveis).map(stems.arquivo)
        let leitor = contexto.leitor
        if contexto.opcoes.recalcularAnalise {
            async let m = leitor.decodificar(musica)
            async let v = leitor.decodificar(vocal)
            async let b = base.asyncMap { try await leitor.decodificar($0) }
            async let h = harmonia.asyncMap { try await leitor.decodificar($0) }
            let entrada = try await EntradaDaAnalise(mix: m, vocal: v, base: b, harmonia: h)
            let analise = try await motor.analisar(entrada, progresso: publicador(.analise, eventos))
            try cacheDeAnalise.gravar(analise, mix: musica, vocal: vocal, base: base, harmonia: harmonia)
            return analise
        }
        let (lida, doCache) = try await cacheDeAnalise.analisarComCache(motor: motor, mix: musica, vocal: vocal, base: base, harmonia: harmonia,
                                                                        leitor: leitor,
                                                                        progresso: publicador(.analise, eventos))
        if doCache { eventos.yield(.log("Análise reaproveitada do cache em disco.")) }
        return lida
    }
}

extension Pipeline {
    // MARK: Os stems e os detalhes da análise

    /// Projeto (stems prontos), depois `htdemucs-cpp/<chave>`, depois `htdemucs/<chave>`; sem nenhum (ou com "Separar de novo"), a
    /// separação nativa. Os pesos só são baixados com a confirmação do usuário (`permitirDownloadDosPesos`). Com o separador em CoreML, só os
    /// stems do projeto e os de `htdemucs-coreml/<chave>`; sem eles, a separação em CoreML, que nunca baixa o modelo.
    func obterStems(_ musica: URL, chave: String, pastaDoProjeto: URL, opcoes: OpcoesDoJob,
                    _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> StemsEncontrados {
        if opcoes.separador == .stemsProntos {
            let pasta = pastaDoProjeto.appendingPathComponent("stems", isDirectory: true)
            let prontos = try await PastaDeStems(pasta: pasta).separar(musica)
            eventos.yield(.etapa("Carregando stems enviados...", fracao: 0.15))
            return StemsEncontrados(pasta: prontos.pasta, origem: .projeto, disponiveis: prontos.disponiveis())
        }
        if !opcoes.separarDeNovo, let achados = caches.buscarStems(chave: chave, pastaDoProjeto: pastaDoProjeto, separador: opcoes.separador) {
            if await stemsIntegros(achados) {
                eventos.yield(.etapa(achados.origem == .projeto ? "Carregando stems enviados..." : "Usando os stems do cache (\(achados.origem.rawValue))...",
                                     fracao: 0.15))
                return achados
            }
            try Task.checkCancellation()
            eventos.yield(.log("Há stems ilegíveis, vazios ou com valores inválidos no cache. Separando a música de novo."))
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
            let naGPU = ModelosOpcionais.refinoVocalNaGPU(compiladoRefinador)
            let idRefinador = naGPU ? ModelosOpcionais.identificadorDoRefinoVocal : ModelosOpcionais.identificadorDoRefinoVocalV1
            let separador = SeparadorCoreMLPro(
                motor: motor, caches: caches, separarDeNovo: true, refinadorNaGPU: naGPU,
                carregarSeparador: { try ModeloDeSeparacaoCoreML(compilado: compiladoSeparador, identificador: idSeparador) },
                carregarRefinador: {
                    try ModeloDeRefinoVocalCoreML(compilado: compiladoRefinador, identificador: idRefinador, unidades: naGPU ? .cpuAndGPU : .cpuOnly)
                }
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

    /// Os stems do cache não têm NaN nem infinito. Até 23/12/2026, o HTDemucs em CoreML podia gravar um bloco inteiro de NaN num fade-out. Os do
    /// projeto são do usuário e não são refeitos: se vierem com NaN, a análise diz qual é.
    func stemsIntegros(_ stems: StemsEncontrados) async -> Bool {
        guard stems.origem != .projeto else { return true }
        for nome in stems.disponiveis.sorted() {
            guard let audio = try? await motor.decodificar(stems.arquivo(nome)), audio.amostras > 0, audio.canais > 0 else { return false }
            for canal in 0..<audio.canais where !audio.comCanal(canal, { MotorDeBlocos.finitos($0) }) { return false }
        }
        return true
    }

    /// Divide `drums.wav` em `kick`, `snare`, `toms` e `cymbals` no cache isolado `stems/drumsep/<chave_do_drums>/` quando `F-BATERIA-PECAS`
    /// está ligada e o modelo DrumSep está instalado. Sem o modelo ou com erro recuperável, devolve os stems intactos e o motor desliga a flag
    /// com o aviso padrão; o cancelamento passa adiante.
    func comSubStemsDeBateria(_ stems: StemsEncontrados, opcoes: OpcoesDoJob,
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

    /// Os detalhes da análise do job (tarefa 30.5), lidos do cache ou calculados e guardados, com a bateria que só eles leem. Sem eles (o motor
    /// recusou), devolve `nil` e diz no log por quê e o que segue sem eles (`semEles`); o cancelamento passa adiante.
    func detalhesDoJob(analise: Analise, musica: URL, stems: StemsEncontrados, semEles: String, leitor: LeitorDeAudio,
                       _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise? {
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        do {
            let (lidos, doCache) = try await CacheDeDetalhes(caches: caches).detalharComCache(
                motor: motor, mix: musica, vocal: stems.pasta.appendingPathComponent("vocals.wav"), base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis)), bateria: stems.disponiveis.contains("drums") ? caminho("drums") : nil,
                analise: analise, leitor: leitor)
            if doCache { eventos.yield(.log("Detalhes da análise reaproveitados do cache em disco.")) }
            return lidos
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Detalhes da análise indisponíveis (\(Self.descrever(error))); \(semEles)."))
            return nil
        }
    }

    /// Os detalhes do render com a grade neural do modelo instalado (tarefa 47.8), lida do cache ou calculada e guardada. Sem o modelo, ou sem a
    /// grade, os detalhes seguem como estão e o motor desliga a F-GRADE-NEURAL com o aviso; o cancelamento passa adiante. `faixa` é a etapa do
    /// job em que ela roda: o planejamento com o v2, o render sem ele.
    func comGradeNeural(_ detalhes: DetalhesDaAnalise, analise: Analise, musica: URL, stems: StemsEncontrados, faixa: FaixaDeProgresso,
                        leitor: LeitorDeAudio, _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise {
        func caminho(_ nome: String?) -> URL? { nome.map { stems.pasta.appendingPathComponent("\($0).wav") } }
        do {
            guard let modelo = try await modeloDeGrade() else {
                eventos.yield(.log("Modelo de grade neural não instalado: a F-GRADE-NEURAL fica de fora."))
                return detalhes
            }
            eventos.yield(.etapa("Calculando a grade neural...", faixa: faixa))
            let (grade, doCache) = try await CacheDaGradeNeural(caches: caches).gradeComCache(
                motor: motor, mix: musica, vocal: stems.pasta.appendingPathComponent("vocals.wav"), base: caminho(Self.baseDaAnalise(stems.disponiveis)),
                harmonia: caminho(Self.harmoniaDaAnalise(stems.disponiveis)), analise: analise, modelo: modelo, leitor: leitor)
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
    func comPitchVocal(_ detalhes: DetalhesDaAnalise, vocal: URL, faixa: FaixaDeProgresso, leitor: LeitorDeAudio,
                       _ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> DetalhesDaAnalise {
        do {
            guard let modelo = try await modeloDePitchVocal() else {
                eventos.yield(.log("Modelo de pitch vocal não instalado: a F-CHOPS-PITCH-NEURAL fica de fora."))
                return detalhes
            }
            eventos.yield(.etapa("Extraindo o contorno F0 vocal neural...", faixa: faixa))
            let (pitch, doCache) = try await CacheDePitchVocal(caches: caches).pitchComCache(motor: motor, vocal: vocal, modelo: modelo,
                                                                                             leitor: leitor)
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
}
