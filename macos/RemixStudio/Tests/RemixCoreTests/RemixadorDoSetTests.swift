import Foundation
import Testing
@testable import RemixCore

// O modelo do set cria remixes no meio da sessão: delegados (create_remix) ou escritos por ele (open_remix … finish_remix). Offline: a música de
// teste, o motor nativo e um roteiro no lugar do Gemini.

private final class TurnosDoRemix: @unchecked Sendable {
    private let trava = NSLock()
    private var turnos: [TurnoDoModelo] = []
    func definir(_ t: [TurnoDoModelo]) { trava.withLock { turnos = t } }
    func proximo() -> TurnoDoModelo { trava.withLock { turnos.isEmpty ? Turnos.texto("Fim.", numero: 99) : turnos.removeFirst() } }
}

private struct BancadaDoSet {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let sets: RepositorioDeSetsEmDisco
    let pipeline: Pipeline
    let turnos = TurnosDoRemix()
    let criados = Protegido<[Projeto.ID]>([])
    let apagados = Protegido<[Projeto.ID]>([])

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("remix-do-set-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        sets = RepositorioDeSetsEmDisco(raiz: raiz.appendingPathComponent("Sets", isDirectory: true))
        let turnos = self.turnos
        let transporte = TransporteRoteirizado { _, _ in turnos.proximo() }
        let cofre = CofreDeChavesEmMemoria(chaveInicial: "chave-do-set")
        pipeline = Pipeline(
            motor: MotorNativo(threads: 4, cacheDeCompassosMB: 256), repositorio: repositorio,
            caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true)), cofre: cofre,
            pesos: GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao()),
            fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
            fabricaDoGeminiV2: { opcoes, ferramentas, log, progresso in
                try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, transporte: transporte, cofre: cofre,
                                       guardarNoServidor: false, orcamento: opcoes.orcamentoV2, ferramentas: ferramentas,
                                       aoRegistrarLog: log, aoProgredir: progresso)
            })
    }

    /// Um set com a música de teste (os stems dela já no cache) e uma segunda faixa só com a análise sintética.
    func montar() async throws -> (set: AutoMixSetProject, analises: [String: AutoMixTrackAnalysis], plano: JSONValor, base: MixPlan) {
        let projeto = try await repositorio.criar(nome: "teste")
        _ = try await rodar(.musicaDeTeste, projeto.id, OpcoesDoJob())
        let analisado = try await rodar(.analisar, projeto.id, OpcoesDoJob())
        let analise = try #require(analisado.analise)
        let plano = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: analisado.stems)
        let musica = try #require(try await repositorio.carregar(projeto.id).musica)
        let wav = try repositorio.resolverCaminho(musica.arquivo, campo: "musica", em: projeto.id)
        // a separação da faixa já está no cache dos remixes: nada é baixado
        let stems = pipeline.caches.pastaStemsNativos(chave: try chaveDaMusica(wav))
        try FileManager.default.createDirectory(at: stems.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: repositorio.pastaDeStems(projeto.id), to: stems)
        var set = try await sets.criar(nome: "Set")
        set = try await sets.importarAudio(wav, em: set.id)
        set.library.append(AutoMixLibraryItem(filename: "b.wav", relativePath: "audio/b.wav"))
        try await sets.salvar(set)
        var analises: [String: AutoMixTrackAnalysis] = [:]
        let base = sets.pasta(de: set.id)
        for (item, bpm) in zip(set.library, [analise.bpm, 124]) {
            let a = try makeSyntheticAnalysis(file: base.appending(path: item.relativePath).path, bpm: bpm, key: try MusicalKey.parse("8A"), beats: 256)
            analises[item.id] = a
            analises[a.file] = a
        }
        let lista = set.library.compactMap { analises[$0.id] }
        return (set, analises, plano, try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions(baseDir: base)).plan)
    }

    func rodar(_ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob) async throws -> ResultadoDoJob {
        let (_, eventos) = AsyncStream<EventoDoJob>.makeStream()
        defer { eventos.finish() }
        return try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: eventos)
    }

    func remixador(_ set: UUID, executarJob: RemixadorDoSet.ExecutorDeJob? = nil) throws -> RemixadorDoSet {
        var o = OpcoesDoJob()
        o.planejador = .geminiV2
        o.flags = FlagDoMotor.fixas(catalogo: try MotorNativo.catalogoDeFlags())
        o.letraParaOPlanejador = false
        return RemixadorDoSet(pipeline: pipeline, sets: sets, setID: set, opcoes: o, executarJob: executarJob,
                              aoCriarProjeto: { [criados] id, _ in criados.mudar { $0.append(id) } },
                              aoApagarProjeto: { [apagados] id in apagados.mudar { $0.append(id) } })
    }

    func executor(_ s: AutoMixSetProject, _ analises: [String: AutoMixTrackAnalysis], _ base: MixPlan, _ remixador: RemixadorDoSet?,
                  esperaMaxima: Duration? = nil) -> AutoMixDJToolExecutor {
        AutoMixDJToolExecutor(plan: base, analyses: analises, opcoes: PlanOptions(baseDir: sets.pasta(de: s.id)),
                              recursos: RecursosDoDJ(biblioteca: s.library, remixador: remixador), esperaMaxima: esperaMaxima)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }
}

private func chamar(_ e: AutoMixDJToolExecutor, _ nome: String, _ args: JSONValor = [:]) async -> String {
    await e.execute(ChamadaDeFuncao(id: UUID().uuidString, nome: nome, argumentos: args))
}

private let pedidoHouse: JSONValor = ["library_index": 0, "style": "house", "bpm": 124, "brief": "Intro mixável e drop forte.", "reason": "falta energia"]
private let aberturaHouse: JSONValor = ["library_index": 0, "style": "house", "bpm": 124, "reason": "quero escrever o drop"]

@Suite("Remixes criados pelo modelo do set", .serialized)
struct RemixadorDoSetTests {
    @Test("delegado: o remix nasce como projeto, entra analisado na biblioteca, vai para o plano e a original fica intacta")
    func delegado() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, plano, base) = try await b.montar()
        let original = b.sets.pasta(de: set.id).appending(path: set.library[0].relativePath)
        let bytes = try Data(contentsOf: original)
        let e = b.executor(set, analises, base, try b.remixador(set.id))
        b.turnos.definir([Turnos.chamadas([("registrar_plano", ["plano_json": .texto(EscritorJSON.escrever(plano, indentacao: nil))])], numero: 1)])

        var pedido = try #require(pedidoHouse.comoObjeto)
        let flag = try #require(FlagDoMotor.fixas(catalogo: try MotorNativo.catalogoDeFlags()).sorted().first)
        pedido["disable_flags"] = .textos([flag])
        let resposta = await chamar(e, "create_remix", .objeto(pedido))
        #expect(resposta.contains(#""ok""#), "\(resposta)")
        #expect(e.workingPlan == base, "criar um remix não mexe no plano")

        let gravado = try await b.sets.carregar(set.id)
        let item = try #require(gravado.library.last)
        #expect(gravado.library.count == 3 && item.remixOf == set.library[0].id && item.remixBrief == "Intro mixável e drop forte.")
        #expect(item.bpm != nil && item.analysisRelativePath != nil)
        #expect(FileManager.default.fileExists(atPath: b.sets.pasta(de: set.id).appending(path: item.relativePath).path))
        #expect(try Data(contentsOf: original) == bytes)
        let projeto = try await b.repositorio.carregar(try #require(UUID(uuidString: item.sourceRemixID ?? "")))
        #expect(projeto.versoesDoPlano.last?.origem == .geminiV2)

        let i = try #require(e.workingPlan.tracks.firstIndex { $0.file.hasSuffix(set.library[0].filename) })
        let troca = await chamar(e, "replace_track", ["index": .inteiro(Int64(i)), "library_index": 2])
        #expect(troca.contains(#""ok""#), "\(troca)")
        #expect(e.workingPlan.tracks[i].file.hasSuffix(item.filename))

        // o set base guarda uma versão por família: a do plano; sem plano, a original
        var comPlano = gravado
        comPlano.plan = e.workingPlan
        #expect(Set(comPlano.faixasDoSetBase.map(\.id)) == [item.id, set.library[1].id])
        comPlano.plan = nil
        #expect(comPlano.faixasDoSetBase.map(\.id) == set.library.map(\.id))
    }

    @Test("direto: o modelo escreve o plano na bancada, o plano inválido é recusado e a versão leva a origem do provedor")
    func direto() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, plano, base) = try await b.montar()
        let e = b.executor(set, analises, base, try b.remixador(set.id))
        #expect(await chamar(e, "remix_obter_schema_plano").contains("open_remix"))

        let aberto = await chamar(e, "open_remix", aberturaHouse)
        #expect(aberto.contains("instructions") && aberto.contains("S1"), "\(aberto.prefix(400))")
        #expect(await chamar(e, "propose_plan", ["summary": "ok"]).contains("finish_remix"))
        #expect(await chamar(e, "finish_remix").contains("remix_registrar_plano"))
        #expect(await chamar(e, "remix_registrar_plano", ["plano_json": "{}"]).contains("error"))
        let registrado = await chamar(e, "remix_registrar_plano", ["plano_json": .texto(EscritorJSON.escrever(plano, indentacao: nil))])
        #expect(!registrado.contains(#""error""#), "\(registrado)")
        let pronto = await chamar(e, "finish_remix")
        #expect(pronto.contains(#""ok""#), "\(pronto)")
        await e.encerrarTrabalho()
        #expect(b.apagados.mudar { $0.isEmpty })

        let item = try #require(try await b.sets.carregar(set.id).library.last)
        let projeto = try await b.repositorio.carregar(try #require(UUID(uuidString: item.sourceRemixID ?? "")))
        #expect(projeto.versoesDoPlano.last?.origem == .geminiV2 && projeto.renders.count == 1)
        #expect(await chamar(e, "propose_plan", ["summary": "ok"]).contains("ok"))
    }

    @Test("pedidos fora do catálogo são recusados, e uma falha volta como erro sem deixar projeto vazio")
    func recusas() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, _, base) = try await b.montar()
        struct Falha: LocalizedError { var errorDescription: String? { "acabou o disco" } }
        let e = b.executor(set, analises, base, try b.remixador(set.id) { _, _, _, _ in throw Falha() })
        let antes = try await b.repositorio.listar().count
        func com(_ k: String, _ v: JSONValor) -> JSONValor {
            var o = pedidoHouse.comoObjeto!
            o[k] = v
            return .objeto(o)
        }
        #expect(await chamar(e, "create_remix", com("disable_flags", ["F-NAO-EXISTE"])).contains("F-NAO-EXISTE"))
        #expect(await chamar(e, "create_remix", com("bpm", 200)).contains("bpm"))
        #expect(await chamar(e, "create_remix", com("library_index", 9)).contains("library_index"))
        #expect(await chamar(e, "create_remix", pedidoHouse).contains("acabou o disco"))
        #expect(try await b.repositorio.listar().count == antes)
        #expect(b.criados.mudar { $0.count } == 1)
        #expect(b.apagados.mudar { $0 } == b.criados.mudar { $0 })
        #expect(try await b.sets.carregar(set.id).library.count == 2 && e.workingPlan == base)
    }

    @Test("dois Remixadores planejam ao mesmo tempo, os remixes chegam à biblioteca, e um cancelado não deixa projeto")
    func remixadores() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, plano, base) = try await b.montar()
        let registrado = JSONValor.texto(EscritorJSON.escrever(plano, indentacao: nil))
        let transporte = TransporteRoteirizado { r, n in
            let conversa = String(describing: r.entradas)
            // o que recebe a tarefa "desista" nunca registra um plano
            if conversa.contains("desista") { return Turnos.texto("Não deu.", numero: n) }
            if !conversa.contains("function_result") { return Turnos.chamadas([("remix_registrar_plano", ["plano_json": registrado])], numero: n) }
            return Turnos.chamadas([("finish_remix", [:])], numero: n)
        }
        let equipe = EquipeDeAjudantes(provedor: try .gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "k")), direcao: "")
        var recursos = RecursosDoDJ(biblioteca: set.library, remixador: try b.remixador(set.id))
        recursos.equipe = equipe
        let e = AutoMixDJToolExecutor(plan: base, analyses: analises, opcoes: PlanOptions(baseDir: b.sets.pasta(de: set.id)), recursos: recursos)
        #expect(!e.declaracoes.contains { $0.nome == "create_remix" } && e.declaracoes.contains { $0.nome == "open_remix" })

        func pedir(_ tarefa: String) -> JSONValor { ["role": "remixer", "task": .texto(tarefa), "library_index": 0, "style": "house", "bpm": 124] }
        for tarefa in ["Intro mixável.", "Drop forte.", "desista"] {
            #expect(await chamar(e, "spawn_helper", pedir(tarefa)).contains("helper_id"))
        }
        let r = await chamar(e, "wait_helpers", ["mode": "all"])
        #expect(e.biblioteca.count == 4, "\(r)")
        #expect(r.contains("sem um plano válido"))
        #expect(try await b.sets.carregar(set.id).library.count == 4)
        #expect(e.workingPlan == base, "um remix pronto não mexe no plano")
        #expect(b.criados.mudar { $0.count } == 3 && b.apagados.mudar { $0.count } == 1)
        #expect(await chamar(e, "propose_plan", ["summary": "ok"]).contains("proposed"), "sem Direção, o Crítico não é cobrado")
        await e.encerrarTrabalho()
        #expect(e.toolCalls.filter { $0.name == "helper:remixer" }.count == 3)
    }

    @Test("desistir ou encerrar a sessão limpa o projeto vazio e avisa o estúdio uma única vez")
    func descartarOuEncerrar() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, _, base) = try await b.montar()
        let antes = try await b.repositorio.listar().map(\.id)
        let e = b.executor(set, analises, base, try b.remixador(set.id))
        #expect(await chamar(e, "open_remix", aberturaHouse).contains("instructions"))
        #expect(await chamar(e, "discard_remix").contains("ok"))
        #expect(b.apagados.mudar { $0.count } == 1)
        #expect(await chamar(e, "open_remix", aberturaHouse).contains("instructions"))
        await e.encerrarTrabalho()
        await e.encerrarTrabalho()
        #expect(e.pendenciaDoRemix == nil)
        #expect(try await b.repositorio.listar().map(\.id) == antes)
        #expect(b.apagados.mudar { $0 } == b.criados.mudar { $0 })
    }

    @Test("ao fechar a bancada preserva o projeto e o vínculo se já houver uma versão ou um render")
    func preservarProjeto() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, plano, base) = try await b.montar()
        let e = b.executor(set, analises, base, try b.remixador(set.id))
        #expect(await chamar(e, "open_remix", aberturaHouse).contains("instructions"))
        let comPlano = try #require(e.bancada?.projeto)
        _ = try await b.repositorio.salvarVersaoDoPlano(plano, origem: .edicao, em: comPlano)
        #expect(await chamar(e, "discard_remix").contains("ok"))
        #expect(await chamar(e, "open_remix", aberturaHouse).contains("instructions"))
        let comRender = try #require(e.bancada?.projeto)
        try await b.repositorio.atualizar(comRender) { $0.renders = [RenderDoProjeto(job: "j1", pasta: "renders/j1", versaoDoPlano: 1)] }
        await e.encerrarTrabalho()
        #expect(e.pendenciaDoRemix == nil)
        #expect(try await b.repositorio.carregar(comPlano).versoesDoPlano.count == 1)
        #expect(try await b.repositorio.carregar(comRender).renders.count == 1)
        #expect(b.apagados.mudar { $0.isEmpty })
    }

    @Test("cancelar ou encerrar antes de wait_remix descarta até a abertura que já terminou")
    func aberturaSemEspera() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, _, base) = try await b.montar()
        let antes = try await b.repositorio.listar().map(\.id)
        for cancelar in [true, false] {
            let e = b.executor(set, analises, base, try b.remixador(set.id), esperaMaxima: .zero)
            #expect(await chamar(e, "open_remix", aberturaHouse).contains("running"))
            let t = try #require(e.trabalho)
            _ = try await t.tarefa.value
            #expect(e.bancada == nil)
            if cancelar {
                #expect(await chamar(e, "cancel_remix").contains("cancelled"))
            } else {
                await e.encerrarTrabalho()
            }
            #expect(e.pendenciaDoRemix == nil)
            #expect(try await b.repositorio.listar().map(\.id) == antes)
            #expect(b.apagados.mudar { $0 } == b.criados.mudar { $0 })
        }
    }

    @Test("o Claude encerra durante a abertura, espera a ferramenta e não deixa projeto nem vínculo")
    func encerrarDuranteAbertura() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, _, base) = try await b.montar()
        let antes = try await b.repositorio.listar().map(\.id)
        let (inicio, sinal) = AsyncStream<Void>.makeStream()
        let remixador = try b.remixador(set.id) { _, _, _, _ in
            sinal.yield()
            try await Task.sleep(for: .seconds(30))
            throw CancellationError()
        }
        let e = b.executor(set, analises, base, remixador, esperaMaxima: .seconds(60))
        let sessao = SessaoDJDoClaudeCode(executor: e, limites: OrcamentoV2().doSet, aoParar: { _ in }, aoAtivar: {}, aoInformar: { _ in })
        let chamada = Task {
            defer { sinal.finish() }
            return await sessao.chamar(nome: "open_remix", argumentos: aberturaHouse, idDoUso: nil)
        }
        for await _ in inicio { break }
        await sessao.encerrar(cancelar: true)
        guard case .resultado(_, true) = await chamada.value else {
            Issue.record("A abertura deveria ter sido cancelada")
            return
        }
        #expect(e.pendenciaDoRemix == nil)
        #expect(try await b.repositorio.listar().map(\.id) == antes)
        #expect(b.criados.mudar { $0.count } == 1)
        #expect(b.apagados.mudar { $0 } == b.criados.mudar { $0 })
    }

    @Test("com limite de espera, o trabalho longo devolve running; um segundo é recusado, wait_remix espera e cancelar para o job")
    func espera() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let (set, analises, _, base) = try await b.montar()
        let cancelado = Protegido(false)
        let remixador = try b.remixador(set.id) { _, _, _, _ in
            do { try await Task.sleep(for: .seconds(60)) } catch { cancelado.mudar { $0 = true }; throw error }
            throw CancellationError()
        }
        let e = b.executor(set, analises, base, remixador, esperaMaxima: .milliseconds(200))
        #expect(await chamar(e, "create_remix", pedidoHouse).contains("running"))
        #expect(await chamar(e, "create_remix", pedidoHouse).contains("um trabalho de cada vez"))
        #expect(await chamar(e, "propose_plan", ["summary": "ok"]).contains("wait_remix"))
        #expect(await chamar(e, "wait_remix").contains("running"))
        // no Claude Code, a ferramenta em curso segue contando como atividade, e o fim da sessão cancela o trabalho
        let sinais = Protegido(0)
        let sessao = SessaoDJDoClaudeCode(executor: e, limites: OrcamentoV2().doSet, pulso: .milliseconds(20), aoParar: { _ in },
                                          aoAtivar: { sinais.mudar { $0 += 1 } }, aoInformar: { _ in })
        guard case .resultado(let texto, _) = await sessao.chamar(nome: "wait_remix", argumentos: [:], idDoUso: nil) else {
            Issue.record("wait_remix não está nas ferramentas da sessão")
            return
        }
        #expect(texto.contains("running") && sinais.mudar { $0 } > 3)
        await sessao.encerrar(cancelar: true)
        #expect(cancelado.mudar { $0 })
        #expect(await chamar(e, "wait_remix").contains("error"))
        #expect(e.workingPlan == base)
    }

    @Test("sem recursos a lista é a de sempre; a espera só é declarada com limite, e nenhum enum sai vazio")
    func declaracoes() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        let plano = MixPlan(tracks: [], transitions: [])
        #expect(AutoMixDJToolExecutor(plan: plano).declaracoes == AutoMixDJToolExecutor.declarations)
        let recursos = RecursosDoDJ(biblioteca: [AutoMixLibraryItem(filename: "a.wav", relativePath: "audio/a.wav")], remixador: try b.remixador(UUID()))
        let livre = AutoMixDJToolExecutor(plan: plano, recursos: recursos).declaracoes
        let comLimite = AutoMixDJToolExecutor(plan: plano, recursos: recursos, esperaMaxima: .seconds(1)).declaracoes
        #expect(livre.contains { $0.nome == "remix_registrar_plano" } && livre.contains { $0.nome == "remix_buscar_sons" })
        #expect(!livre.contains { $0.nome == "wait_remix" } && comLimite.contains { $0.nome == "wait_remix" })
        #expect(Set(comLimite.map(\.nome)).count == comLimite.count)
        for d in comLimite { #expect(!EscritorJSON.escrever(d.parametros ?? [:], indentacao: nil).contains(#""enum": []"#), "\(d.nome)") }
    }

    @Test("add_track e remove_track remontam o set, e um set antigo abre com os remixes permitidos")
    func biblioteca() async throws {
        let b = try BancadaDoSet()
        defer { b.apagar() }
        var (set, analises, _, base) = try await b.montar()
        let c = AutoMixLibraryItem(filename: "c.wav", relativePath: "audio/c.wav")
        set.library.append(c)
        analises[c.id] = try makeSyntheticAnalysis(file: b.sets.pasta(de: set.id).appending(path: c.relativePath).path, bpm: 125,
                                                   key: try MusicalKey.parse("9A"), beats: 256)
        base.master.targetLUFS = -10
        let e = b.executor(set, analises, base, nil)
        #expect(await chamar(e, "remove_track", ["index": 0]).contains("pelo menos 2"))
        #expect(await chamar(e, "add_track", ["library_index": 2, "position": 1]).contains(#""ok""#))
        #expect(e.workingPlan.tracks.count == 3 && e.workingPlan.tracks[1].file.hasSuffix("c.wav") && e.workingPlan.master.targetLUFS == -10)
        #expect(await chamar(e, "add_track", ["library_index": 2]).contains("já está no set"))
        #expect(await chamar(e, "remove_track", ["index": 0]).contains(#""ok""#))
        #expect(e.workingPlan.tracks.count == 2)
        #expect(try JSONDecoder().decode(OpcoesDoSet.self, from: Data(#"{"allowLoops":false}"#.utf8)) == OpcoesDoSet(allowLoops: false))
    }
}

private extension JSONValor {
    var comoObjeto: ObjetoJSON? { if case .objeto(let o) = self { o } else { nil } }
}
