import Foundation
import Testing
@testable import RemixCore

/// Um planejador LLM falso: devolve o plano dado em `planejar` e, em `revisar`, o plano revisado ou o erro dado. Conta as chamadas.
private final class GeminiFalso: PlanejadorRevisor, @unchecked Sendable {
    private let trava = NSLock()
    private let plano: JSONValor
    private let revisao: Result<JSONValor, any Error>
    private var chamadas: [String] = []

    init(plano: JSONValor, revisao: Result<JSONValor, any Error> = .failure(ErroGemini.rede("sem rede no teste"))) {
        self.plano = plano
        self.revisao = revisao
    }

    var registro: [String] { trava.lock(); defer { trava.unlock() }; return chamadas }
    private func anotar(_ item: String) { trava.lock(); chamadas.append(item); trava.unlock() }

    func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor {
        anotar("planejar: \(pedido)")
        return plano
    }

    func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor {
        anotar("revisar")
        return try revisao.get()
    }
}

/// Um projeto num repositório temporário, com os caches também temporários. Apaga tudo no fim.
private struct Bancada {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let motor: MotorNativo

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
    }

    func pipeline(cofre: any CofreDeChaves = CofreDeChavesEmMemoria(), gemini: GeminiFalso? = nil, limiteDeMemoriaMB: Int? = nil) -> Pipeline {
        Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: cofre, limiteDeMemoriaMB: limiteDeMemoriaMB,
                 fabricaDoGemini: { _, _ in
                     guard let gemini else { throw ErroGemini.semChave }
                     return PlanejadorLLM(planejador: gemini, rotulo: "gemini-falso", modelo: "gemini-falso")
                 })
    }

    /// Um projeto com a música de teste (mix e 4 stems), como o botão "Música de teste".
    func projetoComMusicaDeTeste(_ pipeline: Pipeline) async throws -> Projeto {
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await executar(pipeline, .musicaDeTeste, projeto.id)
        return try await repositorio.carregar(projeto.id)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }
}

private final class Eventos: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [EventoDoJob] = []
    func anotar(_ e: EventoDoJob) { trava.lock(); itens.append(e); trava.unlock() }
    var logs: [String] {
        trava.lock(); defer { trava.unlock() }
        return itens.compactMap { e in
            switch e {
            case .etapa(let texto, _), .log(let texto): texto
            case .progresso: nil
            }
        }
    }
    var fracoes: [Double] {
        trava.lock(); defer { trava.unlock() }
        return itens.map { e in
            switch e {
            case .etapa(_, let f), .progresso(let f): f
            case .log: -1
            }
        }.filter { $0 >= 0 }
    }
}

@discardableResult
private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob(),
                      eventos: Eventos = Eventos()) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { eventos.anotar(e) } }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

private func planoDoPython(_ nome: String) throws -> (plano: JSONValor, resumo: ObjetoJSON) {
    let texto = try Referencias.texto("render/sintetica/\(nome).json")
    guard case .objeto(let objeto) = try LeitorJSON.ler(texto), let plano = objeto["plano"] else { throw ErroDeModelo("fixture \(nome) sem plano") }
    return (plano, objeto)
}

private func regras(_ estilo: String) -> OpcoesDoJob {
    var opcoes = OpcoesDoJob()
    opcoes.planejador = .regras
    opcoes.estilo = estilo
    opcoes.bpmAlvo = 124
    return opcoes
}

@Suite("Pipeline (Componente 6, _rodar_pipeline)", .serialized)
struct PipelineTests {
    @Test("música sintética: as regras nos 6 estilos dão o plano, o render, a crítica e o MIDI do Python, e o render fica no projeto")
    func regrasNosSeisEstilos() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        #expect(projeto.musica?.arquivo == "fonte/musica_teste.wav")
        #expect(Set(projeto.stemsProntos) == ["stems/drums.wav", "stems/bass.wav", "stems/other.wav", "stems/vocals.wav"])

        for estilo in ["house", "funk", "garage", "big_room", "brazilian_bass", "piano_house"] {
            let (planoEsperado, resumo) = try planoDoPython("regras_\(estilo)")
            let eventos = Eventos()
            let r = try await executar(pipeline, .completo, projeto.id, regras(estilo), eventos: eventos)
            #expect(r.plano == planoEsperado, "plano das regras (\(estilo)) diferente do Python")
            #expect(eventos.logs.contains("Montando plano determinístico (preset '\(estilo)', 124 BPM)..."))
            #expect(eventos.logs.last == "Remix pronto!")
            #expect(eventos.fracoes == eventos.fracoes.sorted(), "o progresso andou para trás (\(estilo))")

            let marcos = try #require(resumo["marcos"]?.lista)
            #expect(r.marcos.map(\.nome) == marcos.compactMap { $0.objeto?["nome"]?.texto })
            #expect(zip(r.marcos.map(\.inicioS), marcos.compactMap { $0.objeto?["inicio_s"]?.comoDoublePython }).allSatisfy { abs($0 - $1) < 1e-9 })
            let relatorio = try #require(r.relatorio)
            let critica = try #require(resumo["critica"]?.objeto)
            #expect(relatorio.problemas == (critica["problemas"]?.lista ?? []).compactMap(\.texto), "crítica (\(estilo))")
            #expect(relatorio.resumoTexto() == resumo["critica_resumo_texto"]?.texto, "texto da crítica (\(estilo))")

            let render = try #require(r.render)
            #expect(Set(render.arquivos) == ["remix.wav", "arranjo.mid", "plano.json", "relatorio.json", "render.json"])
            let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
            let amostras = try #require(resumo["comprimento_amostras"]?.comoDoublePython)
            let tamanho = try FileManager.default.attributesOfItem(atPath: pasta.appendingPathComponent("remix.wav").path)[.size] as? Int
            #expect(tamanho == 44 + Int(amostras) * 2 * 3, "remix.wav (PCM_24 estéreo) com outro comprimento (\(estilo))")
            let midi = try Data(contentsOf: pasta.appendingPathComponent("arranjo.mid"))
            #expect(midi == (try Data(contentsOf: Referencias.versionada("midi/sintetica/regras_\(estilo).mid"))), "MIDI (\(estilo))")
            let salvo = try await bancada.repositorio.carregar(projeto.id)
            #expect(salvo.renders.last?.job == render.job && salvo.renders.last?.perfil == "v1")
            #expect(salvo.versoesDoPlano.last?.origem == .regras && salvo.versaoAtual == render.versaoDoPlano)
            try FileManager.default.removeItem(at: pasta)  // ~40 MB por render: o disco é pequeno
        }
    }

    @Test("o planejador automático usa o Gemini quando há chave e as regras quando não há; planejar para no plano validado")
    func planejadorAutomatico() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let semChave = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(semChave)

        let porRegras = try await executar(semChave, .planejar, projeto.id)
        #expect(porRegras.plano == (try planoDoPython("regras_house").plano))
        #expect(porRegras.render == nil)

        let (planoGemini, _) = try planoDoPython("completo_house")
        let gemini = GeminiFalso(plano: planoGemini)
        var opcoes = OpcoesDoJob()
        opcoes.promptExtra = "mais grave"
        let eventos = Eventos()
        let comChave = bancada.pipeline(cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-de-teste"), gemini: gemini)
        let r = try await executar(comChave, .planejar, projeto.id, opcoes, eventos: eventos)
        #expect(r.plano == planoGemini)
        #expect(gemini.registro == ["planejar: " + montarPedido(opcoes.pedido, extra: "mais grave")])
        #expect(eventos.logs.contains("Pedindo arranjo ao Gemini (gemini-falso)..."))
        #expect(eventos.logs.last == "Plano pronto! Você pode revisá-lo/editá-lo ou clicar em Renderizar.")
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        #expect(salvo.versoesDoPlano.map(\.origem) == [.regras, .gemini])
        #expect(salvo.versoesDoPlano.last?.modelo == "gemini-falso")
    }

    @Test("um plano do LLM reprovado vira 'O LLM não conseguiu gerar um plano válido:' com os erros, e nada é salvo")
    func planoDoLLMReprovado() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline(cofre: CofreDeChavesEmMemoria(chaveInicial: "x"), gemini: GeminiFalso(plano: ["secoes": []]))
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        do {
            try await executar(pipeline, .completo, projeto.id)
            Issue.record("devia falhar")
        } catch {
            #expect(error.localizedDescription.hasPrefix("O LLM não conseguiu gerar um plano válido:\n- "))
        }
        #expect(try await bancada.repositorio.carregar(projeto.id).versoesDoPlano.isEmpty)
    }

    @Test("a revisão só roda com LLM e relatório não ok; se falha, o render inicial fica e o log diz por quê")
    func revisao() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let (planoInicial, resumo) = try planoDoPython("regras_house")
        #expect(resumo["critica_ok"] == .booleano(false))
        let gemini = GeminiFalso(plano: planoInicial, revisao: .failure(ErroGemini.rede("tempo esgotado")))
        let pipeline = bancada.pipeline(cofre: CofreDeChavesEmMemoria(chaveInicial: "x"), gemini: gemini)
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.revisar = true
        opcoes.exportarMIDI = false
        let eventos = Eventos()
        let r = try await executar(pipeline, .completo, projeto.id, opcoes, eventos: eventos)
        #expect(gemini.registro.last == "revisar")
        #expect(eventos.logs.contains("Revisando plano com gemini-falso a partir da crítica..."))
        #expect(eventos.logs.contains("Revisão automática ignorada (Falha de rede ao falar com o Gemini: tempo esgotado); mantido render inicial."))
        #expect(r.plano == planoInicial && r.relatorio?.ok == false)
        #expect(try await bancada.repositorio.carregar(projeto.id).versoesDoPlano.map(\.origem) == [.gemini])

        // com as regras não há revisão, mesmo pedida
        var comRegras = regras("house")
        comRegras.revisar = true
        comRegras.secoes = "1"
        let antes = gemini.registro.count
        let semRevisao = Eventos()
        try await executar(pipeline, .completo, projeto.id, comRegras, eventos: semRevisao)
        #expect(gemini.registro.count == antes)
        #expect(!semRevisao.logs.contains { $0.hasPrefix("Revisando plano") })
    }

    @Test("renderizar usa o plano do editor (validado antes do motor) ou a versão atual, e o preview parcial filtra as seções")
    func renderizar() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)

        var invalido = OpcoesDoJob()
        invalido.planoManual = ["bpm": 124, "secoes": []]
        do {
            try await executar(pipeline, .renderizar, projeto.id, invalido)
            Issue.record("o plano editado inválido chegou ao motor")
        } catch let erro as ErroDoPipeline {
            guard case .planoEditadoInvalido(let erros) = erro else { Issue.record("era \(erro)"); return }
            #expect(!erros.isEmpty)
        }
        #expect(try await bancada.repositorio.carregar(projeto.id).renders.isEmpty)

        var editado = OpcoesDoJob()
        editado.planoManual = try planoDoPython("completo_house").plano
        editado.secoes = "1,2"
        editado.exportarMIDI = false
        let eventos = Eventos()
        let r = try await executar(pipeline, .renderizar, projeto.id, editado, eventos: eventos)
        #expect(eventos.logs.contains("Validando plano editado..."))
        #expect(eventos.logs.contains { $0.hasPrefix("Preview parcial: 2/") })
        #expect(r.render?.secoes == "1,2" && r.marcos.count == 2)

        var atual = OpcoesDoJob()
        atual.secoes = "1"
        atual.exportarMIDI = false
        let deNovo = Eventos()
        try await executar(pipeline, .renderizar, projeto.id, atual, eventos: deNovo)
        #expect(deNovo.logs.contains("Usando plano atual do projeto..."))
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        #expect(salvo.versoesDoPlano.map(\.origem) == [.edicao])
        #expect(salvo.renders.count == 2 && salvo.renders.allSatisfy { $0.versaoDoPlano == 1 })
    }

    @Test("acima do limite de memória o job para antes do render e sugere o preview parcial")
    func memoria() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline(limiteDeMemoriaMB: 1)
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        do {
            try await executar(pipeline, .completo, projeto.id, regras("house"))
            Issue.record("devia faltar memória")
        } catch {
            #expect(error.localizedDescription.hasPrefix("Memória insuficiente"))
            #expect(error.localizedDescription.contains("preview parcial"))
        }
    }

    @Test("até a Fase 6, separar só aceita stems prontos e stems importados do Python")
    func separar() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let comStems = try await bancada.projetoComMusicaDeTeste(pipeline)
        let r = try await executar(pipeline, .separar, comStems.id)
        #expect(r.stems == ["vocals", "drums", "bass", "other"])

        let semStems = try await bancada.repositorio.criar(nome: "sem stems")
        let musica = bancada.repositorio.pasta(de: comStems.id).appendingPathComponent("fonte/musica_teste.wav")
        _ = try await bancada.repositorio.importarMusica(musica, em: semStems.id)
        await #expect(throws: ErroDoPipeline.separacaoIndisponivel) { try await executar(pipeline, .separar, semStems.id) }

        var prontos = OpcoesDoJob()
        prontos.separador = .stemsProntos
        do {
            try await executar(pipeline, .analisar, semStems.id, prontos)
            Issue.record("devia faltar vocals.wav")
        } catch {
            #expect(error.localizedDescription.hasPrefix("Falta "))
            #expect(error.localizedDescription.hasSuffix("/vocals.wav (drums.wav é opcional)"))
        }

        let semMusica = try await bancada.repositorio.criar(nome: "vazio")
        await #expect(throws: ErroDoPipeline.semMusica) { try await executar(pipeline, .analisar, semMusica.id) }
    }

    @Test("base e harmonia da análise, de onde vem a harmonia do render e quando ela é carregada")
    func escolhasDeStems() throws {
        #expect(Pipeline.baseDaAnalise(["vocals", "bass", "instrumental"]) == "bass")
        #expect(Pipeline.baseDaAnalise(["vocals", "instrumental"]) == "instrumental")
        #expect(Pipeline.baseDaAnalise(["vocals"]) == nil)
        #expect(Pipeline.harmoniaDaAnalise(["vocals", "other", "instrumental"]) == "other")
        #expect(Pipeline.harmoniaDaAnalise(["vocals", "instrumental"]) == "instrumental")
        #expect(Pipeline.fonteDaHarmonia(["vocals", "harmonia", "other"]) == .arquivo("harmonia"))
        #expect(Pipeline.fonteDaHarmonia(["vocals", "other", "instrumental"]) == .arquivo("other"))
        #expect(Pipeline.fonteDaHarmonia(["vocals", "instrumental"]) == .hpssDoInstrumental)
        #expect(Pipeline.fonteDaHarmonia(["vocals", "drums"]) == nil)

        var plano = try Plano(json: try planoDoPython("regras_house").plano)
        #expect(Pipeline.precisaDaHarmonia(plano, revisaoComLLM: false), "os drops do template house usam harmonia_original")
        for i in plano.secoes.indices { plano.secoes[i].harmoniaOriginal = false }
        #expect(!Pipeline.precisaDaHarmonia(plano, revisaoComLLM: false))
        #expect(Pipeline.precisaDaHarmonia(plano, revisaoComLLM: true))
        plano.secoes[0].harmoniaOriginal = true
        #expect(Pipeline.precisaDaHarmonia(plano, revisaoComLLM: false))
    }

    @Test("os samples do kit vão para 44.100 Hz e mantêm os canais; os que faltam ficam com o kit sintetizado")
    func samples() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pasta = bancada.raiz.appendingPathComponent("samples", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let kick = try AudioNativo.construir(canais: 1, amostras: 2205, taxa: 22050) { _, b in for i in b.indices { b[i] = Float(i % 50) / 50 } }
        try await bancada.motor.gravarWAV(kick, em: pasta.appendingPathComponent("kick.wav"), bits: 16)
        let carregados = try await bancada.pipeline().carregarSamples(em: pasta)
        #expect(carregados.count == 4)
        #expect(carregados[0]?.taxa == 44100 && carregados[0]?.canais == 1 && carregados[0]?.amostras == 4410)
        #expect(carregados[1] == nil && carregados[2] == nil && carregados[3] == nil)
    }
}
