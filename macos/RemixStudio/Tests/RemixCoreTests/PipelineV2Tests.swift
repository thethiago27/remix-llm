import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.5 (Componente 6, Requisitos 39.5, 40.2, 42.3 e 42.5): o pipeline com o planejador v2, offline: a música de teste, o motor nativo e um
// roteiro de turnos no lugar do Gemini. O .geminiV2 calcula os detalhes da análise em cache antes de planejar, monta as ferramentas com o motor e os
// stems do job, roda o verificador e, com o relatório reprovado e orçamento, a revisão pelo v2; o job traz o lint, o relatório e o registro da sessão.
// O modo Automático continua no clássico.

/// Os turnos do roteiro, em ordem, para todas as sessões do job (a do plano e a da revisão); `definir` recomeça do primeiro.
private final class Roteiro: @unchecked Sendable {
    private let trava = NSLock()
    private var turnos: [TurnoDoModelo] = []
    private var indice = 0
    private var v2Criados = 0
    private var classicos = 0
    func definir(_ t: [TurnoDoModelo]) { trava.withLock { turnos = t; indice = 0 } }
    func proximo() -> TurnoDoModelo {
        trava.withLock {
            defer { indice += 1 }
            return indice < turnos.count ? turnos[indice] : Turnos.texto("Encerrado.", numero: indice + 1)
        }
    }
    func contarV2() { trava.withLock { v2Criados += 1 } }
    func contarClassico() { trava.withLock { classicos += 1 } }
    var criadosV2: Int { trava.withLock { v2Criados } }
    var chamadosClassico: Int { trava.withLock { classicos } }
}

private final class LogDoJob: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let t, _), .log(let t): trava.withLock { itens.append(t) }
        case .progresso: break
        }
    }
    var linhas: [String] { trava.withLock { itens } }
}

/// O planejador clássico falso do modo Automático: devolve o plano dado e conta as chamadas.
private struct ClassicoFalso: PlanejadorRevisor {
    let plano: JSONValor
    let roteiro: Roteiro
    func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor { roteiro.contarClassico(); return plano }
    func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor { plano }
}

private struct BancadaV2 {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
    let roteiro = Roteiro()
    let transporte: TransporteRoteirizado
    static let chave = "chave-do-pipeline-v2"

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-v2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let roteiro = self.roteiro
        transporte = TransporteRoteirizado { _, _ in roteiro.proximo() }
    }

    func pipeline(limiares: Limiares? = nil, classico: JSONValor = [:]) -> Pipeline {
        let roteiro = self.roteiro, transporte = self.transporte
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        return Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), pesos: pesos,
                        limiares: limiares,
                        fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
                        fabricaDoGemini: { _, _ in PlanejadorLLM(planejador: ClassicoFalso(plano: classico, roteiro: roteiro), rotulo: "clássico falso", modelo: "falso") },
                        fabricaDoGeminiV2: { opcoes, ferramentas, log, progresso in
                            roteiro.contarV2()
                            return try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, transporte: transporte,
                                                          cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), guardarNoServidor: opcoes.guardarNoServidor,
                                                          orcamento: opcoes.orcamentoV2, ferramentas: ferramentas, aoRegistrarLog: log, aoProgredir: progresso)
                        })
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }
}

private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob, log: LogDoJob = LogDoJob()) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { log.anotar(e) } }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

/// Um projeto com a música de teste e a análise dela; devolve o plano das regras (house) dessa análise, válido para o roteiro.
private func preparar(_ bancada: BancadaV2, _ pipeline: Pipeline) async throws -> (projeto: Projeto, analise: Analise, stems: Set<String>, plano: JSONValor) {
    let projeto = try await bancada.repositorio.criar(nome: "Música de teste")
    _ = try await executar(pipeline, .musicaDeTeste, projeto.id, OpcoesDoJob())
    let analisado = try await executar(pipeline, .analisar, projeto.id, OpcoesDoJob())
    let analise = try #require(analisado.analise), stems = try #require(analisado.stems)
    let plano = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: stems)
    return (projeto, analise, stems, plano)
}

private func opcoesDoV2() -> OpcoesDoJob {
    var o = OpcoesDoJob()
    o.planejador = .geminiV2
    o.modelo = "gemini-4-hydrogen"
    o.exportarMIDI = true
    return o
}

@Suite("Pipeline com o planejador v2 (40.5)", .serialized)
struct PipelineV2Tests {
    @Test("Gerar remix completo com o v2: detalhes em cache, sessão com prévia e verificação, versão gemini-v2 com as skills, verificador, lint e sessao-llm.jsonl no render")
    func completoComV2() async throws {
        let bancada = try BancadaV2()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let (projeto, analise, stems, plano) = try await preparar(bancada, pipeline)
        let texto = BancadaDeFerramentas.textoDoPlano(plano)
        bancada.roteiro.definir([
            Turnos.chamadas([("inspecionar_analise", ["aspecto": "confianca"]), ("lint_musical", ["plano_json": texto])], numero: 1),
            Turnos.chamadas([("registrar_plano", ["plano_json": texto]), ("previa_secoes", ["plano_json": texto, "secoes": "1"])], numero: 2),
            Turnos.chamadas([("verificar_plano", [:])], numero: 3),
        ])
        let log = LogDoJob()
        let r = try await executar(pipeline, .completo, projeto.id, opcoesDoV2(), log: log)
        let sessao = try #require(r.sessaoV2)
        #expect(sessao.motivoDaParada == .verificado && sessao.consumo.previas == 1 && sessao.consumo.verificacoes == 1 && sessao.consumo.dentroDosLimites)
        #expect(r.plano == plano && r.relatorioDoVerificador != nil)
        // os detalhes foram calculados e guardados no cache, e o lint do job é o do plano entregue com eles (as regras com detalhes rodam)
        let guardados = try FileManager.default.contentsOfDirectory(atPath: bancada.caches.pastaDeDetalhes.path).filter { $0.hasSuffix(".json") }
        #expect(guardados.count == 1)
        let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: bancada.caches.pastaDeDetalhes.appendingPathComponent(try #require(guardados.first)),
                                                           encoding: .utf8))
        #expect(r.lint == lintMusical(plano, analise: analise, detalhes: detalhes, stems: stems, flags: [], limiares: try Limiares.doBundle()))
        // a versão do plano: origem gemini-v2, transporte e modelo, e as skills (o fluxo-do-produtor na frente)
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        let versao = try #require(salvo.versoesDoPlano.last)
        #expect(versao.origem == .geminiV2 && versao.planejador == "gemini-v2" && versao.transporte == "interactions" && versao.modelo == "gemini-4-hydrogen")
        #expect(versao.skills.first?.nome == CatalogoDeSkills.nomeDoFluxo)
        // os arquivos do render
        let render = try #require(r.render)
        #expect(Set(["verificador.json", "sessao-llm.jsonl", "lint.json", "arranjo.mid"]).isSubset(of: Set(render.arquivos)))
        let pasta = bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
        let jsonl = try String(contentsOf: pasta.appendingPathComponent("sessao-llm.jsonl"), encoding: .utf8)
        #expect(jsonl == ResumoDaSessaoV2.jsonl(sessao: sessao, revisao: nil) && jsonl.hasPrefix(sessao.jsonl) && !jsonl.contains(BancadaV2.chave))
        let linhas = jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
        #expect(linhas.filter { $0["tipo"] == "modelo" }.count == 3 && linhas.filter { $0["tipo"] == "ferramenta" }.count == 5)
        // tarefa 40.6: o resumo da sessão no fim, que o Diagnóstico lê ao reabrir o render
        #expect(linhas.last?["tipo"] == "resumo" && ResumoDaSessaoV2.ler(jsonl: jsonl) == [ResumoDaSessaoV2(sessao, papel: .planejamento)])
        let lint = try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("lint.json"), encoding: .utf8))
        #expect(lint == lintComoJSON(r.lint))
        // a instrução de sistema do v2 (com RAG local injetado) e a ferramenta buscar_conhecimento
        let primeira = try #require(bancada.transporte.requisicoes.first)
        let baseSistema = Prompts.sistemaV2(orcamento: .padrao, audio: false, catalogo: try CatalogoDeSkills.carregarDoBundle(), comBuscaRAG: true)
        #expect(primeira.instrucaoDeSistema.hasPrefix(baseSistema))
        #expect(primeira.instrucaoDeSistema.contains("## Conhecimento recuperado automaticamente (RAG local)"))
        #expect(!primeira.ferramentas.map(\.nome).contains("ouvir_previa"))
        #expect(primeira.ferramentas.map(\.nome).contains("previa_secoes") && primeira.ferramentas.map(\.nome).contains("buscar_conhecimento"))
        #expect(log.linhas.contains("Calculando os detalhes da análise para o planejador v2..."))
        #expect(log.linhas.contains { $0.hasPrefix("RAG local pronto:") })
        #expect(log.linhas.contains { $0.hasPrefix("RAG local:") })
        #expect(log.linhas.contains { $0.hasPrefix("Gemini v2: sessão encerrada (verificado)") })
        #expect(bancada.roteiro.criadosV2 == 1 && bancada.roteiro.chamadosClassico == 0)
        // os detalhes ficam em cache: um segundo job os reaproveita
        bancada.roteiro.definir([Turnos.chamadas([("registrar_plano", ["plano_json": texto])], numero: 1), Turnos.texto("Pronto.", numero: 2)])
        let log2 = LogDoJob()
        var soPlanejar = opcoesDoV2()
        soPlanejar.exportarMIDI = false
        let p = try await executar(pipeline, .planejar, projeto.id, soPlanejar, log: log2)
        #expect(log2.linhas.contains("Detalhes da análise reaproveitados do cache em disco.") && p.sessaoV2?.motivoDaParada == .semChamada && p.render == nil)
        try? FileManager.default.removeItem(at: pasta)
    }

    @Test("com um portão suave que reprova, o pipeline chama a revisão do v2 com o relatório do verificador e só fica com ela se a dívida cai")
    func revisaoPeloV2() async throws {
        // um limiar de portão suave fora do "a validar", para o verificador reprovar as emendas de qualquer render
        let url = try #require(Limiares.urlDoBundle)
        let lido = try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
        var raiz = try #require(lido.objeto)
        let lista = try #require(raiz["limiares"]?.lista).map { e -> JSONValor in
            guard e["id"] == "L-EMENDA-QUEDA-MAX-DB" else { return e }
            return e.comChave("status", "teste de reprovação").comChave("valor", 0.01)
        }
        raiz["limiares"] = .lista(lista)
        let limiares = try Limiares(json: .objeto(raiz))
        let bancada = try BancadaV2()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline(limiares: limiares)
        let (projeto, _, _, plano) = try await preparar(bancada, pipeline)
        let texto = BancadaDeFerramentas.textoDoPlano(plano)
        bancada.roteiro.definir([
            Turnos.chamadas([("registrar_plano", ["plano_json": texto])], numero: 1), Turnos.texto("Pronto.", numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": texto])], numero: 3), Turnos.texto("Revisado.", numero: 4),
        ])
        let log = LogDoJob()
        var opcoes = opcoesDoV2()
        opcoes.exportarMIDI = false
        let r = try await executar(pipeline, .completo, projeto.id, opcoes, log: log)
        let relatorio = try #require(r.relatorioDoVerificador)
        #expect(!relatorio.aprovado && relatorio.portoes.contains { $0.id == "V-EMENDAS" && $0.reprova })
        let revisao = try #require(r.revisaoV2)
        #expect(revisao.plano == plano)
        let pedidoDaRevisao = try #require(bancada.transporte.requisicoes.dropFirst(2).first)
        #expect(pedidoDaRevisao.entradas.first.flatMap { EscritorJSON.escrever($0, indentacao: nil) }?.contains("Relatório do verificador") == true)
        #expect(log.linhas.contains("Revisão do v2 ignorada (não reduziu a dívida do verificador sem portão duro); mantido o render anterior."))
        let render = try #require(r.render)
        let jsonl = try String(contentsOf: bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta).appendingPathComponent("sessao-llm.jsonl"),
                               encoding: .utf8)
        let sessao = try #require(r.sessaoV2)
        #expect(jsonl == ResumoDaSessaoV2.jsonl(sessao: sessao, revisao: revisao))
        #expect(ResumoDaSessaoV2.ler(jsonl: jsonl) == [ResumoDaSessaoV2(sessao, papel: .planejamento), ResumoDaSessaoV2(revisao, papel: .revisao)])
    }

    @Test("o modo Automático continua no clássico com a chave: o v2 só roda quando escolhido")
    func automaticoNoClassico() async throws {
        let bancada = try BancadaV2()
        defer { bancada.apagar() }
        let semPipeline = bancada.pipeline()
        let (projeto, _, _, plano) = try await preparar(bancada, semPipeline)
        let pipeline = bancada.pipeline(classico: plano)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .automatico
        let r = try await executar(pipeline, .planejar, projeto.id, opcoes)
        #expect(r.plano == plano && r.sessaoV2 == nil && r.lint.isEmpty)
        #expect(bancada.roteiro.chamadosClassico == 1 && bancada.roteiro.criadosV2 == 0)
        #expect(try await bancada.repositorio.carregar(projeto.id).versoesDoPlano.last?.origem == .gemini)
    }
}

