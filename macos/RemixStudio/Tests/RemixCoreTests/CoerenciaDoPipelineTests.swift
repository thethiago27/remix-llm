import Foundation
import Testing
@testable import RemixCore

// Quatro incoerências do pipeline entre o planejamento do v2, a verificação, os re-renders e o master Atmos, offline (a música de teste, o
// motor nativo e um roteiro de turnos no lugar do Gemini):
// 1. com a F-GRADE-NEURAL, a grade entra nos detalhes do v2: as prévias e o verificador do agente medem a mesma grade do render final;
// 2. o verificador lê os detalhes que o render recebeu, também sem o v2: com verificar e flags, o V-ATRASO-DA-GRADE roda;
// 3. com o v2, a harmonia é carregada para os re-renders, porque a revisão do v2 pode ligar `harmonia_original`;
// 4. um diretor espacial que não carrega deixa o master Atmos no palco determinístico, com o aviso, em vez de derrubar o job.

private final class Linhas: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let t, _), .log(let t): trava.withLock { itens.append(t) }
        case .progresso: break
        }
    }
    var todas: [String] { trava.withLock { itens } }
}

/// Os turnos do roteiro do v2, em ordem, para todas as sessões do job; guarda as ferramentas que o pipeline montou para cada planejador.
private final class RoteiroDoV2: @unchecked Sendable {
    private let trava = NSLock()
    private var turnos: [TurnoDoModelo] = []
    private var indice = 0
    private var vistas: [FerramentasV2] = []
    func definir(_ t: [TurnoDoModelo]) { trava.withLock { turnos = t; indice = 0 } }
    func proximo() -> TurnoDoModelo {
        trava.withLock {
            defer { indice += 1 }
            return indice < turnos.count ? turnos[indice] : Turnos.texto("Encerrado.", numero: indice + 1)
        }
    }
    func guardar(_ f: FerramentasV2) { trava.withLock { vistas.append(f) } }
    var ferramentas: [FerramentasV2] { trava.withLock { vistas } }
}

private struct BancadaDeCoerencia {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let pesos: GerenciadorDePesos
    let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
    let roteiro = RoteiroDoV2()
    let transporte: TransporteRoteirizado
    static let chave = "chave-da-coerencia-do-pipeline"

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("coerencia-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let roteiro = self.roteiro
        transporte = TransporteRoteirizado { _, _ in roteiro.proximo() }
    }

    func pipeline(limiares: Limiares? = nil, modeloDeGrade: (any ModeloDeGrade)? = nil,
                  diretorEspacial: Pipeline.FornecedorDoDiretorEspacial? = nil) -> Pipeline {
        let roteiro = self.roteiro, transporte = self.transporte
        return Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), pesos: pesos,
                        limiares: limiares,
                        fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
                        fabricaDoGeminiV2: { opcoes, ferramentas, log, progresso in
                            roteiro.guardar(ferramentas)
                            return try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, transporte: transporte,
                                                          cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), guardarNoServidor: opcoes.guardarNoServidor,
                                                          orcamento: opcoes.orcamentoV2, ferramentas: ferramentas, aoRegistrarLog: log, aoProgredir: progresso)
                        },
                        modeloDeGrade: { modeloDeGrade },
                        diretorEspacial: diretorEspacial)
    }

    /// A pasta do render do job; o teste a apaga no fim (~40 MB por render: o disco é pequeno).
    func pasta(_ resultado: ResultadoDoJob, _ projeto: UUID) throws -> URL {
        repositorio.pasta(de: projeto).appendingPathComponent(try #require(resultado.render).pasta, isDirectory: true)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }
}

private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob(),
                      linhas: Linhas = Linhas()) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { linhas.anotar(e) } }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

/// Um projeto com a música de teste e a análise dela.
private func preparar(_ bancada: BancadaDeCoerencia, _ pipeline: Pipeline) async throws -> (projeto: Projeto, analise: Analise, stems: Set<String>) {
    let projeto = try await bancada.repositorio.criar(nome: "Música de teste")
    _ = try await executar(pipeline, .musicaDeTeste, projeto.id)
    let analisado = try await executar(pipeline, .analisar, projeto.id)
    return (projeto, try #require(analisado.analise), try #require(analisado.stems))
}

private func opcoesDoV2() -> OpcoesDoJob {
    var o = OpcoesDoJob()
    o.planejador = .geminiV2
    o.modelo = "gemini-4-hydrogen"
    o.exportarMIDI = false
    return o
}

private func opcoesDasRegras() -> OpcoesDoJob {
    var o = OpcoesDoJob()
    o.planejador = .regras
    o.estilo = "house"
    o.bpmAlvo = 124
    o.exportarMIDI = false
    return o
}

/// Os limiares do bundle com um limiar trocado.
private func limiares(trocando id: String, valor: Double, status: String? = nil) throws -> Limiares {
    let url = try #require(Limiares.urlDoBundle)
    var raiz = try #require(try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)).objeto)
    var achou = false
    let lista = try #require(raiz["limiares"]?.lista).map { e -> JSONValor in
        guard e["id"] == .texto(id) else { return e }
        achou = true
        let comValor = e.comChave("valor", .real(valor))
        return status.map { comValor.comChave("status", .texto($0)) } ?? comValor
    }
    #expect(achou, "o limiar \(id) não está no limiares.json")
    raiz["limiares"] = .lista(lista)
    return try Limiares(json: .objeto(raiz))
}

/// O plano com `harmonia_original` dado por seção.
private func comHarmoniaOriginal(_ plano: JSONValor, _ liga: (Int) -> Bool) throws -> JSONValor {
    let secoes = try #require(plano["secoes"]?.lista)
    return plano.comChave("secoes", .lista(secoes.enumerated().map { $0.element.comChave("harmonia_original", .booleano(liga($0.offset))) }))
}

private func objetoJSON(_ url: URL) throws -> ObjetoJSON {
    try #require(try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)).objeto)
}

@Suite("Coerência do pipeline: v2, verificador, re-render e Atmos", .serialized)
struct CoerenciaDoPipelineTests {
    @Test("F-GRADE-NEURAL com o v2: a grade entra nos detalhes do planejamento (as prévias e a verificação do agente) uma vez só, antes do pedido do arranjo, e o render final usa a mesma")
    func gradeNeuralNoPlanejamentoDoV2() async throws {
        let bancada = try BancadaDeCoerencia()
        defer { bancada.apagar() }
        let (projeto, analise, stems) = try await preparar(bancada, bancada.pipeline())
        let modelo = ModeloQueConheceAAnalise(analise)
        let pipeline = bancada.pipeline(modeloDeGrade: modelo)
        let plano = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: stems)
        bancada.roteiro.definir([Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(plano)])], numero: 1),
                                 Turnos.texto("Pronto.", numero: 2)])
        var opcoes = opcoesDoV2()
        opcoes.flags = ["F-GRADE-NEURAL"]
        let linhas = Linhas()
        let r = try await executar(pipeline, .completo, projeto.id, opcoes, linhas: linhas)
        let pasta = try bancada.pasta(r, projeto.id)
        defer { try? FileManager.default.removeItem(at: pasta) }

        // o motor das ferramentas do agente (prévias e verificação) recebeu os detalhes com a grade
        let ferramentas = try #require(bancada.roteiro.ferramentas.first)
        let motorDoAgente = try #require(ferramentas.motor as? MotorDasFerramentasNativo)
        let gradeDoAgente = await motorDoAgente.opcoes.detalhes?.gradeNeural
        #expect(gradeDoAgente != nil, "as prévias do agente rodaram sem a grade neural")
        // a grade sai uma vez só, antes do pedido do arranjo; o render não a calcula de novo (nem do cache)
        let todas = linhas.todas
        let grade = todas.indices.filter { todas[$0].hasPrefix("Grade neural: tempo 1 deslocado") }
        let pedido = try #require(todas.firstIndex { $0.hasPrefix("Pedindo arranjo ao") })
        #expect(grade.count == 1 && grade.allSatisfy { $0 < pedido }, "\(todas)")
        #expect(!todas.contains("Grade neural reaproveitada do cache em disco."), "\(todas)")
        // o render final com a flag efetiva e sem aviso
        let render = try objetoJSON(pasta.appendingPathComponent("render.json"))
        #expect(render["flags_efetivas"] == ["F-GRADE-NEURAL"] && render["avisos"] == [], "\(render["avisos"] as Any)")
    }

    @Test("sem o v2, com verificar e flags, o verificador lê os detalhes que o render recebeu: o V-ATRASO-DA-GRADE roda (como aviso, no limiar a validar)")
    func verificadorComOsDetalhesDoRender() async throws {
        let bancada = try BancadaDeCoerencia()
        defer { bancada.apagar() }
        // um limiar negativo faz qualquer atraso num bloco com contraste estourá-lo; o status fica "a validar", para o portão só avisar
        let pipeline = bancada.pipeline(limiares: try limiares(trocando: "L-GRADE-ATRASO-MAX-MS", valor: -1))
        let (projeto, analise, _) = try await preparar(bancada, pipeline)
        var opcoes = opcoesDasRegras()
        opcoes.verificar = true
        opcoes.flags = ["F-GRADE-NEURAL"]  // sem o modelo o motor desliga a flag, mas os detalhes vão ao render
        let r = try await executar(pipeline, .completo, projeto.id, opcoes)
        let pasta = try bancada.pasta(r, projeto.id)
        defer { try? FileManager.default.removeItem(at: pasta) }

        // a precondição: os detalhes da música de teste têm um bloco com contraste numa seção de origem do plano
        let guardados = try FileManager.default.contentsOfDirectory(atPath: bancada.caches.pastaDeDetalhes.path)
            .filter { $0.hasSuffix(".json") && !$0.hasSuffix("_grade-neural.json") }
        let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: bancada.caches.pastaDeDetalhes.appendingPathComponent(try #require(guardados.first)),
                                                           encoding: .utf8))
        let plano = try Plano(json: try #require(r.plano))
        let secoesComContraste = plano.secoes.indices.filter { i in
            guard let fonte = analise.secao(plano.secoes[i].fonte) else { return false }
            let compassos = fonte.compassoInicio...(fonte.compassoInicio + max(fonte.compassos, 1) - 1)
            return detalhes.blocos.contains { $0.contraste >= Verificador.contrasteMinimoDaGrade && $0.compassos.overlaps(compassos) }
        }
        try #require(!secoesComContraste.isEmpty, "a música de teste não tem bloco com contraste: o portão não teria o que medir")
        let relatorio = try #require(r.relatorioDoVerificador)
        let atrasos = relatorio.portoes.filter { $0.id == "V-ATRASO-DA-GRADE" }
        #expect(atrasos.map(\.secoes) == secoesComContraste.map { [$0 + 1] } && atrasos.allSatisfy { !$0.reprova }, "\(relatorio.portoes.map(\.id))")
        let gravado = try RelatorioDoVerificador(json: try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("verificador.json"), encoding: .utf8)))
        #expect(gravado.portoes.contains { $0.id == "V-ATRASO-DA-GRADE" })
    }

    @Test("com o v2, a revisão que liga harmonia_original num plano que não a usava re-renderiza com o stem da harmonia, em vez de cair no erro do motor")
    func harmoniaNaRevisaoDoV2() async throws {
        let bancada = try BancadaDeCoerencia()
        defer { bancada.apagar() }
        // o portão suave das emendas reprova qualquer render, para o pipeline chamar a revisão do v2
        let pipeline = bancada.pipeline(limiares: try limiares(trocando: "L-EMENDA-QUEDA-MAX-DB", valor: 0.01, status: "teste de reprovação"))
        let (projeto, analise, stems) = try await preparar(bancada, pipeline)
        let regras = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: stems)
        // a revisão liga a harmonia original na primeira seção com fonte (sem fonte, a validação a recusa)
        let secoesDasRegras = try #require(regras["secoes"]?.lista)
        let comFonte = try #require(secoesDasRegras.firstIndex { s in
            if case .texto(let fonte)? = s["fonte"] { return !fonte.isEmpty }
            return false
        })
        let inicial = try comHarmoniaOriginal(regras) { _ in false }
        let revisado = try comHarmoniaOriginal(regras) { $0 == comFonte }
        let validacao = validarPlano(revisado, analise: analise, stems: stems, flags: [])
        try #require(validacao.ok, "\(validacao.erros)")
        bancada.roteiro.definir([
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(inicial)])], numero: 1), Turnos.texto("Pronto.", numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": BancadaDeFerramentas.textoDoPlano(revisado)])], numero: 3), Turnos.texto("Revisado.", numero: 4),
        ])
        let linhas = Linhas()
        let r = try await executar(pipeline, .completo, projeto.id, opcoesDoV2(), linhas: linhas)
        let pasta = try bancada.pasta(r, projeto.id)
        defer { try? FileManager.default.removeItem(at: pasta) }

        #expect(r.plano.map { $0 == inicial || $0 == revisado } == true)
        let revisao = try #require(r.revisaoV2)
        #expect(revisao.plano == revisado)
        // o re-render da revisão rodou: ela foi aceita, ou ignorada pela dívida, nunca pelo erro do render sem o stem
        let todas = linhas.todas
        #expect(!todas.contains { $0.hasPrefix("Revisão automática ignorada") }, "\(todas.filter { $0.hasPrefix("Revisão") })")
        let aceita = try await bancada.repositorio.carregar(projeto.id).versoesDoPlano.last?.origem == .revisao
        #expect(aceita || todas.contains("Revisão do v2 ignorada (não reduziu a dívida do verificador sem portão duro); mantido o render anterior."))
    }

    @Test("o diretor espacial que não carrega: o job segue com o palco Atmos determinístico e o aviso no log; o cancelamento passa adiante")
    func atmosComDiretorQueNaoCarrega() async throws {
        let bancada = try BancadaDeCoerencia()
        defer { bancada.apagar() }
        let quebrado = bancada.pipeline(diretorEspacial: { throw ErroDeModelo("modelo do diretor corrompido") })
        let (projeto, _, _) = try await preparar(bancada, quebrado)
        var opcoes = opcoesDasRegras()
        opcoes.exportarAtmos = true
        let linhas = Linhas()
        let r = try await executar(quebrado, .completo, projeto.id, opcoes, linhas: linhas)
        let pasta = try bancada.pasta(r, projeto.id)
        defer { try? FileManager.default.removeItem(at: pasta) }

        let render = try #require(r.render)
        #expect(Set(["remix.wav", MasterAtmos.nomeDoWAV, MasterAtmos.nomeDoRelatorio, MasterAtmos.nomeDoSidecar]).isSubset(of: Set(render.arquivos)))
        #expect(linhas.todas.contains("Diretor espacial neural indisponível (modelo do diretor corrompido): usando palco Atmos determinístico."),
                "\(linhas.todas)")
        let atmos = try objetoJSON(pasta.appendingPathComponent(MasterAtmos.nomeDoRelatorio))
        #expect(atmos["modelo"] == .texto(DiretorEspacialFallback().identificador))
        let v = try ValidadorADMBWF.validar(pasta.appendingPathComponent(MasterAtmos.nomeDoWAV), ganhoLimitado: (atmos["limitado_por"] ?? .nulo) != .nulo)
        #expect(v.ok, "\(v.problemas)")

        // o cancelamento no carregamento do diretor cancela o job, sem render novo no projeto
        let rendersAntes = try await bancada.repositorio.carregar(projeto.id).renders
        let cancelado = bancada.pipeline(diretorEspacial: { throw CancellationError() })
        await #expect(throws: CancellationError.self) { try await executar(cancelado, .renderizar, projeto.id, opcoes) }
        #expect(try await bancada.repositorio.carregar(projeto.id).renders == rendersAntes)
    }
}
