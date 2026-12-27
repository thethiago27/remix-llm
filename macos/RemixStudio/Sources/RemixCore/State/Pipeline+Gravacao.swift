import Foundation

/// O que a gravação deixa: o render registrado, o projeto com ele e, com o v2, o lint do plano entregue.
struct RenderGravado {
    let registro: RenderDoProjeto
    let projeto: Projeto
    let lint: [AchadoDoLint]?
}

extension Pipeline {
    /// Põe no MIDI uma faixa por músico do plano ou, sem nenhum, o baixo e os acordes de sugestão.
    static func acrescentarInstrumentos(_ instrumentos: SessaoDeInstrumentos, plano: Plano, aoMIDI url: URL) throws {
        let partes = plano.temInstrumentos ? instrumentos.partes(plano) : instrumentos.preparo(plano).sugestoes()
        guard !partes.isEmpty else { return }
        let novo = try MIDIDosInstrumentos.acrescentar(partes, a: Data(contentsOf: url), compassosPorSecao: plano.secoes.map(\.compassos),
                                                       sugestao: !plano.temInstrumentos)
        try novo.write(to: url, options: .atomic)
    }

    /// Os arquivos do render (WAV, MIDI, stems, Atmos, plano, crítica, métricas, verificação e o registro do v2) numa pasta nova de `renders/`,
    /// e o render registrado no projeto.
    func gravarRender(_ estado: EstadoDoRender, contexto: ContextoDoJob, analise: Analise, planejado: PlanoDoJob, opcoesDeRender: OpcoesDeRender,
                      revisaoV2: ResultadoDoPlanejamentoV2?, stems: Set<String>, filtro: String,
                      sessaoDeSons: SessaoDeSonsDoJob? = nil, instrumentos: SessaoDeInstrumentos? = nil) async throws -> RenderGravado {
        let opcoes = contexto.opcoes, eventos = contexto.eventos, render = estado.render
        eventos.yield(.etapa("Salvando arquivos finais...", faixa: .gravacao))
        let job = String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(16))
        let pastaRelativa = "renders/\(job)"
        let pasta = try repositorio.resolverCaminho(pastaRelativa, campo: "renders.pasta", em: contexto.id)
        try criarPasta(pasta)
        var arquivos = ["remix.wav"]
        let wav = pasta.appendingPathComponent("remix.wav")
        try await motor.gravarWAV(render.master, em: wav, bits: 24)
        // a forma de onda da tela, para abrir o projeto sem decodificar o WAV (item 1.6 do mapeamento de 22/12); não entra em `arquivos`
        PicosDoRender.calcular(render.master, wav: wav).gravar(em: pasta)
        if opcoes.exportarMIDI {
            // as mesmas flags e os mesmos detalhes do render (ABI 6, tarefa 36.11): o MIDI toca as notas dele
            try await motor.exportarMIDI(analise: analise, plano: estado.plano, destino: pasta.appendingPathComponent("arranjo.mid"),
                                         flags: opcoesDeRender.flags, detalhes: opcoesDeRender.detalhes)
            arquivos.append("arranjo.mid")
            if let instrumentos {
                do {
                    try Self.acrescentarInstrumentos(instrumentos, plano: estado.plano, aoMIDI: pasta.appendingPathComponent("arranjo.mid"))
                } catch {  // o MIDI do motor continua inteiro no disco
                    eventos.yield(.log("Aviso: o MIDI ficou sem as faixas dos instrumentos (\(Self.descrever(error)))."))
                }
            }
        }
        if opcoes.exportarStems, !render.buses.isEmpty {
            try criarPasta(pasta.appendingPathComponent("stems", isDirectory: true))
            // só os 7 buses padrão: os sub-buses espaciais do Atmos não são stems. Gravados ao mesmo tempo, fora da fila do motor (item 1.1)
            let stemsDoRender = render.buses.sorted(by: { $0.key < $1.key }).filter { Self.buses.contains($0.key) }
            try await withThrowingTaskGroup(of: Void.self) { grupo in
                for (nome, bus) in stemsDoRender {
                    grupo.addTask { try await motor.gravarWAV(bus, em: pasta.appendingPathComponent("stems/\(nome).wav"), bits: 24) }
                }
                try await grupo.waitForAll()
            }
            arquivos += stemsDoRender.map { "stems/\($0.key).wav" }
        }
        if opcoes.exportarAtmos {  // tarefa 48.8: o master Dolby Atmos (ADM BWF) dos sub-buses espaciais, depois do remix.wav
            eventos.yield(.log("Exportando o master Dolby Atmos (ADM BWF)..."))
            let diretor = try await diretorEspacialDoJob(eventos)
            let atmos = try MasterAtmos.exportar(buses: render.buses, plano: estado.plano, diretor: diretor, pasta: pasta)
            for aviso in atmos.avisos { eventos.yield(.log(aviso)) }
            arquivos += [MasterAtmos.nomeDoWAV, MasterAtmos.nomeDoRelatorio, MasterAtmos.nomeDoSidecar]
        }
        try gravarTexto(EscritorJSON.escrever(estado.dados, indentacao: 2), em: pasta.appendingPathComponent("plano.json"))
        try gravarTexto(EscritorJSON.escrever(estado.relatorio.paraDict(), indentacao: 2), em: pasta.appendingPathComponent("relatorio.json"))
        try gravarTexto(render.json, em: pasta.appendingPathComponent("render.json"))
        arquivos += ["plano.json", "relatorio.json", "render.json"]
        if let metricasV2 = render.metricasV2 {
            try gravarTexto(metricasV2.texto, em: pasta.appendingPathComponent("metricas-v2.json"))
            arquivos.append("metricas-v2.json")
        }
        if let relatorioDoVerificador = estado.relatorioDoVerificador {
            try gravarTexto(EscritorJSON.escrever(relatorioDoVerificador.paraDict(), indentacao: 2), em: pasta.appendingPathComponent("verificador.json"))
            arquivos.append("verificador.json")
        }
        // o registro da sessão do v2 (e o da revisão), cada uma com o resumo que o Diagnóstico lê, e o lint do plano entregue, que os reparos
        // e a revisão podem ter mudado
        var lint: [AchadoDoLint]?
        if let v2 = planejado.v2, let sessao = planejado.sessaoV2 {
            let flagSons = opcoes.flags.contains(LimitesDoPlano.flagDosSons)
            let achados = lintMusical(estado.dados, analise: analise, detalhes: v2.detalhes, stems: stems, flags: opcoes.flags, limiares: v2.limiares,
                                      retrato: flagSons ? sessaoDeSons?.retrato : nil,
                                      indiceDeCatalogo: flagSons ? sessaoDeSons?.indiceDeCatalogo : nil)
            lint = achados
            try gravarTexto(ResumoDaSessaoV2.jsonl(sessao: sessao, revisao: revisaoV2), em: pasta.appendingPathComponent("sessao-llm.jsonl"))
            try gravarTexto(EscritorJSON.escrever(lintComoJSON(achados), indentacao: 2), em: pasta.appendingPathComponent("lint.json"))
            arquivos += ["sessao-llm.jsonl", "lint.json"]
        }

        let registro = RenderDoProjeto(job: job, pasta: pastaRelativa, versaoDoPlano: estado.numeroDaVersao ?? 0, secoes: filtro, arquivos: arquivos,
                                       perfil: RenderDoProjeto.perfilNativo, flagsEfetivas: render.flagsEfetivas,
                                       trava: estado.travaEfetiva,
                                       criadoEm: Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)))
        let projeto = try await repositorio.atualizar(contexto.id) { $0.renders.append(registro) }
        return RenderGravado(registro: registro, projeto: projeto, lint: lint)
    }
}

extension Pipeline {
    // MARK: O diretor do Atmos e os arquivos

    /// O diretor espacial do master Atmos (tarefa 48.7), ou nulo. Sem o modelo, ou com o erro de carregá-lo, nulo: o `MasterAtmos` usa o palco
    /// determinístico, e o erro vai para o log em vez de derrubar o job depois do `remix.wav`; o cancelamento passa adiante.
    func diretorEspacialDoJob(_ eventos: AsyncStream<EventoDoJob>.Continuation) async throws -> (any DiretorEspacial)? {
        do {
            return try await diretorEspacial()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            eventos.yield(.log("Diretor espacial neural indisponível (\(Self.descrever(error))): usando palco Atmos determinístico."))
            return nil
        }
    }

    func criarPasta(_ url: URL) throws {
        do { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        catch { throw ErroDePersistencia.gravacao(arquivo: url.lastPathComponent, motivo: error.localizedDescription) }
    }

    func gravarTexto(_ texto: String, em url: URL) throws {
        do { try Data(texto.utf8).write(to: url, options: .atomic) }
        catch { throw ErroDePersistencia.gravacao(arquivo: url.lastPathComponent, motivo: error.localizedDescription) }
    }
}
