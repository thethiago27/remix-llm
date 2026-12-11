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

/// Toda requisição falha como sem rede, e cada uma é contada: o pipeline não pode usar a rede sem a confirmação do usuário.
final class RedeDesligada: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) private static var contagem = 0
    private static let trava = NSLock()
    static var pedidos: Int { trava.lock(); defer { trava.unlock() }; return contagem }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.trava.lock(); Self.contagem += 1; Self.trava.unlock()
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    static func sessao() -> URLSession {
        let configuracao = URLSessionConfiguration.ephemeral
        configuracao.protocolClasses = [RedeDesligada.self]
        return URLSession(configuration: configuracao)
    }
}

/// Um projeto num repositório temporário, com os caches e os pesos também temporários (sem rede). Apaga tudo no fim.
private struct Bancada {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let pesos: GerenciadorDePesos
    let motor: MotorNativo

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
    }

    func pipeline(cofre: any CofreDeChaves = CofreDeChavesEmMemoria(), gemini: GeminiFalso? = nil, limiteDeMemoriaMB: Int? = nil,
                  limiares: Limiares? = nil) -> Pipeline {
        Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: cofre, pesos: pesos, limiteDeMemoriaMB: limiteDeMemoriaMB,
                 limiares: limiares, fabricaDoGemini: { _, _ in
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
            #expect(Set(render.arquivos) == ["remix.wav", "arranjo.mid", "plano.json", "relatorio.json", "render.json", "metricas-v2.json"])
            let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
            let amostras = try #require(resumo["comprimento_amostras"]?.comoDoublePython)
            let tamanho = try FileManager.default.attributesOfItem(atPath: pasta.appendingPathComponent("remix.wav").path)[.size] as? Int
            #expect(tamanho == 44 + Int(amostras) * 2 * 3, "remix.wav (PCM_24 estéreo) com outro comprimento (\(estilo))")
            let midi = try Data(contentsOf: pasta.appendingPathComponent("arranjo.mid"))
            #expect(midi == (try Data(contentsOf: Referencias.versionada("midi/sintetica/regras_\(estilo).mid"))), "MIDI (\(estilo))")
            let salvo = try await bancada.repositorio.carregar(projeto.id)
            #expect(salvo.renders.last?.job == render.job && salvo.renders.last?.perfil == "v2")
            #expect(salvo.versoesDoPlano.last?.origem == .regras && salvo.versaoAtual == render.versaoDoPlano)
            try FileManager.default.removeItem(at: pasta)  // ~40 MB por render: o disco é pequeno
        }
    }

    @Test("Propriedade 25 (31.1, B2): o render do pipeline pede \"v2\" e grava o metricas-v2.json ao lado do render.json; reabrir o projeto devolve o mesmo projeto, e um job cancelado não deixa render nem arquivo parcial")
    func metricasV2NoProjeto() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        let r = try await executar(pipeline, .completo, projeto.id, regras("house"))
        let render = try #require(r.render)
        #expect(render.arquivos.contains("render.json") && render.arquivos.contains("metricas-v2.json"))
        let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
        let gravado = try String(contentsOf: pasta.appendingPathComponent("metricas-v2.json"), encoding: .utf8)
        let v2 = try MetricasV2(texto: gravado)
        #expect(v2.texto == (try #require(r.metricasV2)).texto, "o arquivo difere do que o motor devolveu")
        #expect(v2.numero("lufs_integrado") != nil && !v2.secoes.isEmpty)
        // as métricas v1 e o render.json seguem como sempre: o "v2" só acrescenta o arquivo
        guard case .objeto(let renderJSON) = try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("render.json"), encoding: .utf8)) else {
            Issue.record("o render.json não é um objeto")
            return
        }
        #expect(renderJSON["metricas"] != nil)
        // salvar e reabrir devolve o mesmo projeto, com o arquivo listado no render
        let aberto = try await bancada.repositorio.carregar(projeto.id)
        try await bancada.repositorio.salvar(aberto)
        #expect(try await bancada.repositorio.carregar(projeto.id) == aberto)
        #expect(aberto.renders.last == render)
        try FileManager.default.removeItem(at: pasta)  // ~40 MB por render: o disco é pequeno

        // cancelado antes de gravar: nenhum render novo no projeto e nenhum arquivo parcial em renders/
        let rendersAntes = aberto.renders
        let tarefa = Task { try await executar(pipeline, .renderizar, projeto.id) }
        tarefa.cancel()
        _ = try? await tarefa.value
        let depois = try await bancada.repositorio.carregar(projeto.id)
        let pastaDosRenders = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent("renders", isDirectory: true)
        let pastas = ((try? FileManager.default.contentsOfDirectory(atPath: pastaDosRenders.path)) ?? []).filter { !$0.hasPrefix(".") }
        #expect(depois.renders == rendersAntes || depois.renders.count == rendersAntes.count + 1, "renders: \(depois.renders.count)")
        for nome in pastas where !depois.renders.contains(where: { $0.pasta == "renders/\(nome)" }) {
            let arquivos = (try? FileManager.default.contentsOfDirectory(atPath: pastaDosRenders.appendingPathComponent(nome).path)) ?? []
            #expect(!arquivos.contains("metricas-v2.json") || arquivos.contains("render.json"), "pasta de render sem registro e com o metricas-v2.json solto: \(nome) \(arquivos)")
        }
    }

    @Test("48.8: os buses pedidos ao motor: nada sem stems nem Atmos, os 7 padrão com os stems, os 9 slots espaciais com o Atmos, e os dois juntos sem repetir o fx, com os padrão primeiro")
    func busesDoRender() {
        var opcoes = OpcoesDoJob()
        opcoes.exportarStems = false
        opcoes.exportarAtmos = false
        #expect(Pipeline.busesDoRender(opcoes).isEmpty)
        opcoes.exportarStems = true
        #expect(Pipeline.busesDoRender(opcoes) == Pipeline.buses)
        opcoes.exportarAtmos = true
        let ambos = Pipeline.busesDoRender(opcoes)
        #expect(Set(ambos) == Set(Pipeline.buses).union(ContratoEspacial.slots) && ambos.count == Set(ambos).count, "\(ambos)")
        #expect(Array(ambos.prefix(Pipeline.buses.count)) == Pipeline.buses)
        opcoes.exportarStems = false
        #expect(Pipeline.busesDoRender(opcoes) == ContratoEspacial.slots)
    }

    @Test("48.8: com o Atmos e os stems, o render grava o atmos_adm.wav válido, o atmos.json e o sidecar (o palco determinístico, com o aviso, sem o modelo instalado na pasta dos modelos do pipeline), os stems só com os 7 buses padrão, e o remix.wav igual byte a byte ao do render sem o Atmos")
    func masterAtmosNoRender() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = regras("house")
        opcoes.exportarMIDI = false
        let semAtmos = try #require(try await executar(pipeline, .completo, projeto.id, opcoes).render)
        #expect(!semAtmos.arquivos.contains(MasterAtmos.nomeDoWAV))
        opcoes.exportarAtmos = true
        opcoes.exportarStems = true
        let eventos = Eventos()
        let comAtmos = try #require(try await executar(pipeline, .renderizar, projeto.id, opcoes, eventos: eventos).render)
        let pastaSem = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(semAtmos.pasta, isDirectory: true)
        let pastaCom = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(comAtmos.pasta, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pastaSem); try? FileManager.default.removeItem(at: pastaCom) }
        #expect(Set([MasterAtmos.nomeDoWAV, MasterAtmos.nomeDoRelatorio, MasterAtmos.nomeDoSidecar]).isSubset(of: Set(comAtmos.arquivos)))
        // os stems são só dos buses padrão que tocam (o house das regras não tem chops nem sintes), nenhum sub-bus espacial
        let stems = Set(comAtmos.arquivos.filter { $0.hasPrefix("stems/") })
        #expect(!stems.isEmpty && stems.isSubset(of: Set(Pipeline.buses.map { "stems/\($0).wav" })), "\(stems)")
        #expect(eventos.logs.contains(MasterAtmos.avisoDoFallback))
        // o master não muda com os sub-buses espaciais pedidos
        let remixSem = try Data(contentsOf: pastaSem.appendingPathComponent("remix.wav"))
        #expect(remixSem == (try Data(contentsOf: pastaCom.appendingPathComponent("remix.wav"))))
        // o atmos.json do fallback e o ADM BWF no validador estrito
        guard case .objeto(let json) = try LeitorJSON.ler(String(contentsOf: pastaCom.appendingPathComponent(MasterAtmos.nomeDoRelatorio), encoding: .utf8)) else {
            Issue.record("atmos.json sem objeto")
            return
        }
        #expect(json["modelo"] == .texto(DiretorEspacialFallback().identificador))
        let v = try ValidadorADMBWF.validar(pastaCom.appendingPathComponent(MasterAtmos.nomeDoWAV), ganhoLimitado: (json["limitado_por"] ?? .nulo) != .nulo)
        #expect(v.ok, "\(v.problemas)")
        // as opções vão para o projeto.json, e o projeto antigo (sem a chave) abre com o Atmos desligado
        var salvas = opcoes.paraProjeto
        #expect(salvas.exportarAtmos == true && OpcoesDoJob(salvas).exportarAtmos)
        salvas.exportarAtmos = nil
        #expect(!OpcoesDoJob(salvas).exportarAtmos)
    }

    @Test("33.7: com verificar, o portão suave reprovado é reparado em até 2 rodadas; cada rodada aceita reduz a dívida e vira a versão \"reparo\" com as edições, e o render sai com o verificador.json")
    func verificacaoComReparo() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        // só o build mais alto que o drop reprova (limiar validado e baixo demais); os outros portões suaves seguem "a validar"
        let limiares = try limiaresComMudancas(["L-BUILD-MAIOR-QUE-DROP-LU": (valor: -100, status: "validado em teste")])
        let pipeline = bancada.pipeline(limiares: limiares)
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.planoManual = try planoDoPython("completo_house").plano
        opcoes.verificar = true
        let eventos = Eventos()
        let r = try await executar(pipeline, .renderizar, projeto.id, opcoes, eventos: eventos)
        let relatorio = try #require(r.relatorioDoVerificador)
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        let reparos = salvo.versoesDoPlano.filter { $0.origem == .reparo }
        #expect((1...LacoDeVerificacao.rodadasMaximas).contains(relatorio.rodadasDeReparo) && !reparos.isEmpty, "\(relatorio) \(eventos.logs)")
        #expect(reparos.first?.reparos == [ReparoAplicado(portao: "V-BUILD-MAIS-ALTO", edicao: "/secoes/2/fx: -sirene")], "\(reparos.map(\.reparos))")
        #expect(reparos.count <= relatorio.rodadasDeReparo && relatorio.reparosAplicados == reparos.flatMap(\.reparos))
        #expect(reparos.allSatisfy { $0.planejador == "verificador" })
        #expect(r.versaoDoPlano == reparos.last?.numero && r.render?.versaoDoPlano == reparos.last?.numero)
        let entregue = try Plano(json: try #require(r.plano)), original = try Plano(json: try #require(opcoes.planoManual))
        #expect(!entregue.secoes[2].fx.contains(.sirene) && entregue.bpm == original.bpm && entregue.totalCompassos == original.totalCompassos)
        #expect(entregue.secoes.map(\.fonte) == original.secoes.map(\.fonte) && entregue.secoes.map(\.nome) == original.secoes.map(\.nome))
        #expect(relatorio.portoes.contains { $0.id == "V-BUILD-MAIS-ALTO" && $0.reprova }, "o limiar de -100 segue reprovando")
        let render = try #require(r.render)
        let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
        let gravado = try RelatorioDoVerificador(json: try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("verificador.json"), encoding: .utf8)))
        #expect(render.arquivos.contains("verificador.json") && gravado.reparosAplicados == relatorio.reparosAplicados)
        #expect(eventos.logs.contains { $0.hasPrefix("Reparo (V-BUILD-MAIS-ALTO): /secoes/2/fx: -sirene") })
        try FileManager.default.removeItem(at: pasta)
    }

    @Test("33.7: com verificar, um portão duro reprovado termina o job com o erro, o log guarda o plano e as opções, e nenhum render novo é registrado")
    func verificacaoComPortaoDuro() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        // toda seção com voz fica "sem voz" com o piso de +100 LUFS: a primeira é a 2 (verso)
        let pipeline = bancada.pipeline(limiares: try limiaresComMudancas(["L-VOZ-MIN-LUFS": (valor: 100, status: nil)]))
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)
        var opcoes = OpcoesDoJob()
        opcoes.planoManual = try planoDoPython("completo_house").plano
        opcoes.verificar = true
        let antes = try await bancada.repositorio.carregar(projeto.id)
        let eventos = Eventos()
        do {
            try await executar(pipeline, .renderizar, projeto.id, opcoes, eventos: eventos)
            Issue.record("o job terminou sem erro")
        } catch let erro as ErroDoVerificador {
            #expect(erro.localizedDescription == "O render reprovou num portão duro (V-VOZ-AUSENTE, seção 2).")
        }
        #expect(eventos.logs.contains { $0.hasPrefix("Plano do render reprovado: {") } && eventos.logs.contains { $0.hasPrefix("Opções do render reprovado: ") })
        let depois = try await bancada.repositorio.carregar(projeto.id)
        #expect(depois.renders == antes.renders, "o render reprovado não pode ser entregue")
    }

    @Test("33.2, perfil único desde a R9: as flags do job ficam no render.json, no render e na versão do plano, sem \"perfil\"; flag fora do catálogo para o job antes de planejar")
    func flagsDoJob() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.projetoComMusicaDeTeste(pipeline)

        let r = try await executar(pipeline, .completo, projeto.id, regras("house"))
        let render = try #require(r.render)
        #expect(render.perfil == "v2" && render.flagsEfetivas.isEmpty)
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        let versao = try #require(salvo.versoesDoPlano.last)
        #expect(versao.numero == render.versaoDoPlano && versao.flagsEfetivas.isEmpty)
        let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
        let renderJSON = try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("render.json"), encoding: .utf8))
        #expect(renderJSON.objeto?["perfil"] == nil && renderJSON.objeto?["flags_efetivas"]?.lista == [] && renderJSON.objeto?["avisos"]?.lista == [])
        try FileManager.default.removeItem(at: pasta)  // ~40 MB por render: o disco é pequeno

        // uma flag fora do catálogo para o job antes da separação e do planejamento: nenhuma versão nova e nenhum render novo
        var desconhecida = regras("house")
        desconhecida.flags = ["F-NAO-EXISTE"]
        let antes = try await bancada.repositorio.carregar(projeto.id)
        let eventos = Eventos()
        await #expect(throws: ErroDoMotor.entrada("Flag desconhecida: F-NAO-EXISTE.")) {
            try await executar(pipeline, .completo, projeto.id, desconhecida, eventos: eventos)
        }
        let depois = try await bancada.repositorio.carregar(projeto.id)
        #expect(depois.versoesDoPlano == antes.versoesDoPlano && depois.renders == antes.renders)
        #expect(!eventos.logs.contains { $0.hasPrefix("Montando plano") || $0.hasPrefix("Analisando") }, "o job andou antes de conferir as flags: \(eventos.logs)")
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

    @Test("separar: stems prontos e dos caches primeiro; sem eles, a separação nativa, que só baixa os pesos depois da confirmação")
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
        let antes = RedeDesligada.pedidos
        let erro = await #expect(throws: ErroDoPipeline.downloadDosPesosNaoConfirmado) { try await executar(pipeline, .separar, semStems.id) }
        #expect(erro?.errorDescription == "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?")
        #expect(RedeDesligada.pedidos == antes, "sem a confirmação, nenhuma requisição")
        var confirmado = OpcoesDoJob()
        confirmado.permitirDownloadDosPesos = true
        let semRede = await #expect(throws: ErroDosPesos.semConexao) { try await executar(pipeline, .separar, semStems.id, confirmado) }
        #expect(semRede?.errorDescription == "Sem conexão para baixar os pesos. Use stems prontos ou tente de novo.")
        #expect(RedeDesligada.pedidos > antes, "com a confirmação, o pipeline tenta baixar")
        #expect(await bancada.pesos.situacao() == .ausente)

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

    @Test("com os pesos verificados, separar grava os 4 stems em float32 em htdemucs-cpp/<chave>, reaproveita o cache e \"Separar de novo\" separa outra vez",
          .enabled(if: FileManager.default.fileExists(atPath: Referencias.locais.appendingPathComponent("pesos/ggml-model-htdemucs-4s-f16.bin").path)))
    func separacaoNativa() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        _ = try await bancada.pesos.usarArquivoLocal(Referencias.locais.appendingPathComponent("pesos/ggml-model-htdemucs-4s-f16.bin"))
        let pipeline = bancada.pipeline()
        // 6 s do refrão da música de teste como a música de um projeto sem stems
        let (mixCompleto, _) = try await bancada.motor.gerarMusicaDeTeste()
        let trecho = bancada.raiz.appendingPathComponent("trecho.wav")
        try await bancada.motor.gravarWAV(try mixCompleto.recorte(inicio: 50, fim: 56), em: trecho, bits: 16)
        let projeto = try await bancada.repositorio.criar(nome: "trecho")
        _ = try await bancada.repositorio.importarMusica(trecho, em: projeto.id)
        let chave = try #require(try await bancada.repositorio.carregar(projeto.id).musica?.chave)
        let pedidos = RedeDesligada.pedidos

        var opcoes = OpcoesDoJob()
        opcoes.separacao = OpcoesDaSeparacao(segmentos: 2)
        let eventos = Eventos()
        let r = try await executar(pipeline, .separar, projeto.id, opcoes, eventos: eventos)
        #expect(r.stems == ["vocals", "drums", "bass", "other"])
        #expect(eventos.logs.contains("Separando stems com Demucs (pode levar alguns minutos na CPU)..."))
        #expect(eventos.fracoes.allSatisfy { $0 <= 0.35 || $0 == 1.0 }, "o progresso da separação saiu da faixa de 5–35%")
        let pasta = bancada.caches.pastaStemsNativos(chave: chave)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pasta.path)) == ["drums.wav", "bass.wav", "other.wav", "vocals.wav"])
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pasta.deletingLastPathComponent().path)) == [chave], "sobrou uma pasta temporária")
        let vocal = try await bancada.motor.decodificar(pasta.appendingPathComponent("vocals.wav"))
        #expect(vocal.canais == 2 && vocal.taxa == 44100 && vocal.amostras == 6 * 44100)
        let bytes = try FileManager.default.attributesOfItem(atPath: pasta.appendingPathComponent("vocals.wav").path)[.size] as? Int
        #expect(bytes.map { $0 > 6 * 44100 * 2 * 4 } == true, "o stem não está em float32 (\(bytes ?? 0) bytes)")

        let doCache = Eventos()
        _ = try await executar(pipeline, .separar, projeto.id, opcoes, eventos: doCache)
        #expect(doCache.logs.contains("Usando os stems do cache (htdemucs-cpp)..."))
        #expect(!doCache.logs.contains("Separando stems com Demucs (pode levar alguns minutos na CPU)..."))

        opcoes.separarDeNovo = true
        let deNovo = Eventos()
        _ = try await executar(pipeline, .separar, projeto.id, opcoes, eventos: deNovo)
        #expect(deNovo.logs.contains("Separando stems com Demucs (pode levar alguns minutos na CPU)..."))
        #expect(RedeDesligada.pedidos == pedidos, "a separação com os pesos presentes usou a rede")
    }

    @Test("o separador nativo sem pesos verificados não separa nem cria pasta; a pasta de stems prontos exige vocals.wav")
    func separadores() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let musica = bancada.raiz.appendingPathComponent("curta.wav")
        let audio = try AudioNativo.construir(canais: 2, amostras: 44100, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(sin(Double(i) * 0.03)) * 0.2 } }
        try await bancada.motor.gravarWAV(audio, em: musica, bits: 16)
        let nativo = SeparadorNativo(motor: bancada.motor, caches: bancada.caches, pesos: bancada.pesos)
        #expect(nativo.identificador == "htdemucs-cpp")
        let erro = await #expect(throws: PesosNaoVerificados.self) { _ = try await nativo.separar(musica) }
        #expect(erro?.errorDescription == "Baixar os pesos do htdemucs, 84 MB, do Hugging Face?")
        #expect(!FileManager.default.fileExists(atPath: bancada.caches.pastaDeStems.path), "a separação sem pesos criou pastas nos caches")

        let pasta = bancada.raiz.appendingPathComponent("prontos", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let prontos = PastaDeStems(pasta: pasta)
        #expect(prontos.identificador == "pasta")
        let falta = await #expect(throws: ErroDeStemsProntos.self) { _ = try await prontos.separar(musica) }
        #expect(falta?.errorDescription == "Falta \(pasta.appendingPathComponent("vocals.wav").path) (drums.wav é opcional)")
        try await bancada.motor.gravarWAV(audio, em: pasta.appendingPathComponent("vocals.wav"), bits: 16)
        try await bancada.motor.gravarWAV(audio, em: pasta.appendingPathComponent("instrumental.wav"), bits: 16)
        let stems = try await prontos.separar(musica)
        #expect(stems.disponiveis() == ["vocals", "instrumental"] && stems.tem("vocals") && !stems.tem("drums"))
    }

    @Test("stems prontos só com vocals.wav e instrumental.wav (o caso do UVR): a análise usa o instrumental e a harmonia sai do HPSS dele")
    func stemsProntosDoUVR() async throws {
        let bancada = try Bancada()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let teste = try await bancada.projetoComMusicaDeTeste(pipeline)
        let pastaDoTeste = bancada.repositorio.pasta(de: teste.id)
        // instrumental = drums + bass + other da música de teste, como o UVR entrega ao lado do vocal
        let (_, stems) = try await bancada.motor.gerarMusicaDeTeste()
        let instrumental = try AudioNativo.construir(canais: 1, amostras: stems.drums.amostras, taxa: stems.drums.taxa) { _, b in
            let d = stems.drums.copiarCanal(0), ba = stems.bass.copiarCanal(0), o = stems.other.copiarCanal(0)
            for i in b.indices { b[i] = d[i] + ba[i] + o[i] }
        }
        let uvr = try await bancada.repositorio.criar(nome: "uvr")
        _ = try await bancada.repositorio.importarMusica(pastaDoTeste.appendingPathComponent("fonte/musica_teste.wav"), em: uvr.id)
        let pastaDeStems = bancada.repositorio.pasta(de: uvr.id).appendingPathComponent("stems", isDirectory: true)
        try FileManager.default.createDirectory(at: pastaDeStems, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: pastaDoTeste.appendingPathComponent("stems/vocals.wav"), to: pastaDeStems.appendingPathComponent("vocals.wav"))
        try await bancada.motor.gravarWAV(instrumental, em: pastaDeStems.appendingPathComponent("instrumental.wav"), bits: 16)
        var opcoes = regras("house")
        opcoes.separador = .stemsProntos
        let r = try await executar(pipeline, .completo, uvr.id, opcoes)
        #expect(r.stems == ["vocals", "instrumental"])
        #expect(r.render != nil)
        #expect(FileManager.default.fileExists(atPath: pastaDeStems.appendingPathComponent("harmonia.wav").path), "a harmonia do HPSS não foi gravada")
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
