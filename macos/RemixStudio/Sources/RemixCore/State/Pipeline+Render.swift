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
        let bateria = stems.disponiveis.contains("drums") ? try await carregarEstereo(stems.arquivo("drums")) : nil
        let harmonia = Self.precisaDaHarmonia(planoInicial, revisaoComLLM: revisaoComLLM) ? try await carregarHarmonia(stems) : nil
        let bateriaPecas = try await carregarPecasDeBateria(stems, flags: opcoes.flags)
        let stemsDoRender = StemsDoRender(vocal: try await carregarEstereo(stems.vocal), bateria: bateria, harmonia: harmonia,
                                          samples: try await carregarSamples(em: contexto.pastaDoProjeto.appendingPathComponent("samples", isDirectory: true)),
                                          bateriaPecas: bateriaPecas)
        // "metricas": "v2" (B2 da R5b): as métricas v1 e o render.json de sempre, e o metricas-v2.json do Modelo 8 ao lado dele
        // os detalhes da análise vão ao render e ao MIDI, para as flags que os leem não ficarem de fora (Error Scenario 21): com o v2, os dele;
        // sem o v2 e com flags, os do cache de detalhes (calculados uma vez por análise). Sem flags, o render não os recebe (Propriedade 27).
        // Com o v2, a grade neural e o pitch vocal já entraram nos detalhes dele (`prepararV2`): o agente mede a mesma grade do render final
        var detalhes = v2?.detalhes
        if v2 == nil, !opcoes.flags.isEmpty {
            eventos.yield(.etapa("Calculando os detalhes da análise para as flags do motor...", faixa: .render))
            detalhes = try await detalhesDoJob(analise: analise, musica: contexto.musica, stems: stems, semEles: "as flags que os leem ficam de fora",
                                               eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-GRADE-NEURAL"), let lidos = detalhes {  // tarefa 47.8
            detalhes = try await comGradeNeural(lidos, analise: analise, musica: contexto.musica, stems: stems, faixa: .render, eventos)
        }
        if v2 == nil, opcoes.flags.contains("F-CHOPS-PITCH-NEURAL"), let lidos = detalhes {
            detalhes = try await comPitchVocal(lidos, vocal: stems.vocal, faixa: .render, eventos)
        }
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

    /// Carrega os 4 sub-stems da bateria (`kick`, `snare`, `toms`, `cymbals`) apenas quando `F-BATERIA-PECAS` está nas flags e o cache está
    /// completo, evitando uso extra de RAM quando a flag não é usada.
    func carregarPecasDeBateria(_ stems: StemsEncontrados, flags: Set<FlagDoMotor.ID>) async throws -> [AudioNativo?] {
        guard flags.contains("F-BATERIA-PECAS"), let pasta = stems.pastaSubStemsDeBateria,
              DivisorDeBateriaCoreML.temTodasAsPecas(em: pasta) else {
            return [nil, nil, nil, nil]
        }
        return try await Stems.pecasDeBateria.asyncMap { nome in
            try await carregarEstereo(pasta.appendingPathComponent("\(nome).wav"))
        }
    }

    /// `Stems.carregar(nome, SR)`: estéreo a 44.100 Hz.
    func carregarEstereo(_ url: URL) async throws -> AudioNativo {
        try await motor.converter(try await motor.decodificar(url), taxa: 44100, canais: 2)
    }

    func carregarHarmonia(_ stems: StemsEncontrados) async throws -> AudioNativo? {
        switch Self.fonteDaHarmonia(stems.disponiveis) {
        case .arquivo(let nome): return try await carregarEstereo(stems.pasta.appendingPathComponent("\(nome).wav"))
        case .hpssDoInstrumental:
            let instrumental = try await carregarEstereo(stems.pasta.appendingPathComponent("instrumental.wav"))
            let harmonia = try await motor.harmoniaDoInstrumental(instrumental)
            try await motor.gravarWAV(harmonia, em: stems.pasta.appendingPathComponent("harmonia.wav"), bits: 16)  // em cache, PCM_16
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
}
