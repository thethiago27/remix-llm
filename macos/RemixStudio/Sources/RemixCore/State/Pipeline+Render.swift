import Foundation

/// Um render com a crítica dele e a Trava de Sons efetiva.
typealias RenderCriticado = (ResultadoDoRender, RelatorioCritica)

/// O render do job: os stems carregados e as opções do motor, os mesmos no render inicial, nos reparos e nas revisões.
struct RenderizadorDoJob {
    let motor: MotorNativo
    let analise: Analise
    let stems: StemsDoRender
    /// As opções do motor; os detalhes são também os que o MIDI e o verificador leem.
    let opcoes: OpcoesDeRender
    /// Sessão de Sons (Retrato + Trava + loops + sampler) compartilhada no job.
    let sessaoDeSons: SessaoDeSonsDoJob?
    let eventos: AsyncStream<EventoDoJob>.Continuation
    let publicador: (FaixaDeProgresso) -> @Sendable (Progresso) -> Void

    /// Renderiza o plano e julga a crítica; sem memória para o render, `ErroDoPipeline.memoria`.
    func renderizar(_ plano: Plano, faixa: FaixaDeProgresso) async throws -> (render: ResultadoDoRender, relatorio: RelatorioCritica, trava: TravaDeSons) {
        let render: ResultadoDoRender
        let stemsEfetivos: StemsDoRender
        let trava: TravaDeSons
        if let sessaoDeSons {
            (stemsEfetivos, trava) = try sessaoDeSons.aplicar(em: stems, plano: plano, analise: analise, detalhes: opcoes.detalhes, flags: opcoes.flags)
        } else {
            stemsEfetivos = stems
            trava = TravaDeSons(assinaturaCatalogo: "", itens: [])
        }
        do {
            render = try await motor.renderizar(analise: analise, plano: plano, stems: stemsEfetivos, opcoes: opcoes, progresso: publicador(faixa))
        } catch ErroDoMotor.memoria(let mensagem) {
            throw ErroDoPipeline.memoria(mensagem)
        }
        guard let metricas = render.metricas else { throw ErroDoMotor.interno("O render não trouxe as métricas da crítica.") }
        if faixa == .render { eventos.yield(.etapa("Avaliando loudness, balanço voz/base e harmonia...", faixa: .critica)) }
        return (render, julgarCritica(metricas, plano: plano, analise: analise), trava)
    }
}

/// O render que o job vai entregar, trocado a cada revisão ou reparo aceito: o plano (o JSON gravado e o renderizado, que no preview parcial
/// tem só as seções pedidas), o render, a crítica, a versão do plano e o relatório do verificador.
struct EstadoDoRender {
    var dados: JSONValor
    var plano: Plano
    var render: ResultadoDoRender
    var relatorio: RelatorioCritica
    var numeroDaVersao: Int?
    var relatorioDoVerificador: RelatorioDoVerificador?
    var travaEfetiva: TravaDeSons?
}

extension Pipeline {
    /// O plano inteiro e o que vai ao render: no preview parcial, só as seções do filtro.
    static func planosDoRender(_ dados: JSONValor, filtro: String) throws -> (completo: Plano, render: Plano) {
        let completo = try Plano(json: dados)
        return (completo, filtro.isEmpty ? completo : try completo.filtrarSecoes(filtro))
    }

    /// O renderizador do job: carrega os stems, calcula os detalhes da análise para as flags e monta as opções do motor.
    func renderizadorDoJob(_ contexto: ContextoDoJob, analise: Analise, stems: StemsEncontrados, planoInicial: Plano,
                           planejado: PlanoDoJob, sessaoDeSons: SessaoDeSonsDoJob? = nil) async throws -> RenderizadorDoJob {
        let opcoes = contexto.opcoes, eventos = contexto.eventos, v2 = planejado.v2
        eventos.yield(.etapa("Carregando stems e renderizando áudio...", faixa: .render))
        // a harmonia fica carregada quando um re-render pode pedir `harmonia_original` que o plano inicial não usa: a revisão do Gemini
        // clássico e a do v2 (os reparos do verificador só a desligam)
        let revisaoComLLM = (opcoes.revisar && planejado.llm != nil) || v2 != nil
        // com o v2, os stems que as ferramentas dele já carregaram (os mesmos: a harmonia sempre, as peças e os samples das mesmas flags e da
        // mesma pasta); sem ele, lidos agora, em paralelo e pelo leitor do job (item 1.2 do mapeamento de 22/12)
        let stemsDoRender: StemsDoRender
        if let carregados = v2?.stems {
            stemsDoRender = carregados
        } else {
            stemsDoRender = try await carregarStemsDoRender(stems, comHarmonia: Self.precisaDaHarmonia(planoInicial, revisaoComLLM: revisaoComLLM),
                                                            flags: opcoes.flags, pastaDoProjeto: contexto.pastaDoProjeto, leitor: contexto.leitor)
        }
        // "metricas": "v2" (B2 da R5b): as métricas v1 e o render.json de sempre, e o metricas-v2.json do Modelo 8 ao lado dele
        // os detalhes da análise vão ao render e ao MIDI, para as flags que os leem não ficarem de fora (Error Scenario 21): com o v2, os dele;
        // sem o v2 e com flags, os do cache de detalhes (calculados uma vez por análise). Sem flags, o render não os recebe (Propriedade 27).
        // Com o v2, a grade neural e o pitch vocal já entraram nos detalhes dele (`prepararV2`): o agente mede a mesma grade do render final
        var detalhes = v2?.detalhes
        if v2 == nil, !opcoes.flags.isEmpty {
            eventos.yield(.etapa("Calculando os detalhes da análise para as flags do motor...", faixa: .render))
            detalhes = try await detalhesDoJob(analise: analise, musica: contexto.musica, stems: stems, semEles: "as flags que os leem ficam de fora",
                                               leitor: contexto.leitor, eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-GRADE-NEURAL"), let lidos = detalhes {  // tarefa 47.8
            detalhes = try await comGradeNeural(lidos, analise: analise, musica: contexto.musica, stems: stems, faixa: .render,
                                                leitor: contexto.leitor, eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-CHOPS-PITCH-NEURAL"), let lidos = detalhes {
            detalhes = try await comPitchVocal(lidos, vocal: stems.vocal, faixa: .render, leitor: contexto.leitor, eventos)
        }
        // daqui em diante o job só usa os stems do render, que continuam vivos neles: o mix e os stems da análise voltam para o sistema
        await contexto.leitor.esvaziar()
        let saturacao = try await pesosDeSaturacaoDoJob(opcoes.flags, log: { eventos.yield(.log($0)) })
        let opcoesDeRender = OpcoesDeRender(buses: Self.busesDoRender(opcoes), metricasV2: true, limiteDeMemoriaMB: limiteDeMemoriaMB,
                                            flags: opcoes.flags, detalhes: detalhes, pesosDeSaturacao: saturacao)
        return RenderizadorDoJob(motor: motor, analise: analise, stems: stemsDoRender, opcoes: opcoesDeRender,
                                 sessaoDeSons: sessaoDeSons, eventos: eventos,
                                 publicador: { publicador($0, eventos) })
    }
}

extension Pipeline {
    // MARK: Os stems e os modelos do render

    /// A pasta dos modelos da F-SAT-NEURAL, só com a flag (tarefa 47.9). Sem eles, ou com o erro de lê-los, nula: o motor desliga a flag com o
    /// aviso. `log` nulo cala as linhas (a prévia do planejador pede os mesmos pesos, e o log fica com as do render); o cancelamento passa adiante.
    func pesosDeSaturacaoDoJob(_ flags: Set<FlagDoMotor.ID>, log: (@Sendable (String) -> Void)?) async throws -> URL? {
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

    /// Os stems que o render e as ferramentas do v2 leem: a voz, a bateria, a harmonia (quando pedida), as peças da bateria e os samples do
    /// kit, lidos ao mesmo tempo pelo leitor do job.
    func carregarStemsDoRender(_ stems: StemsEncontrados, comHarmonia: Bool, flags: Set<FlagDoMotor.ID>, pastaDoProjeto: URL,
                               leitor: LeitorDeAudio) async throws -> StemsDoRender {
        async let vocal = carregarEstereo(stems.vocal, leitor: leitor)
        async let bateria = stems.disponiveis.contains("drums") ? carregarEstereo(stems.arquivo("drums"), leitor: leitor) : nil
        async let harmonia = comHarmonia ? carregarHarmonia(stems, leitor: leitor) : nil
        async let pecas = carregarPecasDeBateria(stems, flags: flags, leitor: leitor)
        async let samples = carregarSamples(em: pastaDoProjeto.appendingPathComponent("samples", isDirectory: true), leitor: leitor)
        return try await StemsDoRender(vocal: vocal, bateria: bateria, harmonia: harmonia, samples: samples, bateriaPecas: pecas)
    }

    /// Carrega os 4 sub-stems da bateria (`kick`, `snare`, `toms`, `cymbals`) apenas quando `F-BATERIA-PECAS` está nas flags e o cache está
    /// completo, evitando uso extra de RAM quando a flag não é usada.
    func carregarPecasDeBateria(_ stems: StemsEncontrados, flags: Set<FlagDoMotor.ID>, leitor: LeitorDeAudio? = nil) async throws -> [AudioNativo?] {
        guard flags.contains("F-BATERIA-PECAS"), let pasta = stems.pastaSubStemsDeBateria,
              DivisorDeBateriaCoreML.temTodasAsPecas(em: pasta) else {
            return [nil, nil, nil, nil]
        }
        return try await carregarEmParalelo(Stems.pecasDeBateria.map { pasta.appendingPathComponent("\($0).wav") }) { url in
            try await carregarEstereo(url, leitor: leitor)
        }
    }

    /// `Stems.carregar(nome, SR)`: estéreo a 44.100 Hz.
    func carregarEstereo(_ url: URL, leitor: LeitorDeAudio? = nil) async throws -> AudioNativo {
        try await motor.converter(url, taxa: 44100, canais: 2, via: leitor)
    }

    func carregarHarmonia(_ stems: StemsEncontrados, leitor: LeitorDeAudio? = nil) async throws -> AudioNativo? {
        switch Self.fonteDaHarmonia(stems.disponiveis) {
        case .arquivo(let nome): return try await carregarEstereo(stems.pasta.appendingPathComponent("\(nome).wav"), leitor: leitor)
        case .hpssDoInstrumental:
            let instrumental = try await carregarEstereo(stems.pasta.appendingPathComponent("instrumental.wav"), leitor: leitor)
            let harmonia = try await motor.harmoniaDoInstrumental(instrumental)
            try await motor.gravarWAV(harmonia, em: stems.pasta.appendingPathComponent("harmonia.wav"), bits: 16)  // em cache, PCM_16
            return harmonia
        case nil: return nil
        }
    }

    /// `KitDeBateria.carregar`: cada sample presente vai para 44.100 Hz, mantendo os canais (até 2); o que falta fica com o kit sintetizado.
    func carregarSamples(em pasta: URL, leitor: LeitorDeAudio? = nil) async throws -> [AudioNativo?] {
        let arquivos = Self.samplesDoKit.map { pasta.appendingPathComponent("\($0).wav") }
        return try await carregarEmParalelo(arquivos) { [motor] arquivo -> AudioNativo? in
            guard FileManager.default.fileExists(atPath: arquivo.path) else { return nil }
            let audio = try await motor.decodificar(arquivo, via: leitor)
            return try await motor.converter(audio, taxa: 44100, canais: min(2, audio.canais))
        }
    }

    /// `carregar` de cada arquivo ao mesmo tempo, com os resultados na ordem dos arquivos.
    func carregarEmParalelo<T: Sendable>(_ arquivos: [URL], _ carregar: @escaping @Sendable (URL) async throws -> T) async throws -> [T] {
        try await withThrowingTaskGroup(of: (Int, T).self) { grupo in
            for (i, arquivo) in arquivos.enumerated() { grupo.addTask { (i, try await carregar(arquivo)) } }
            var lidos = [T?](repeating: nil, count: arquivos.count)
            for try await (i, valor) in grupo { lidos[i] = valor }
            return lidos.map { $0! }
        }
    }
}
