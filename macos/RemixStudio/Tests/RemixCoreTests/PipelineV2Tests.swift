import Foundation
import Testing
@testable import RemixCore

// Tarefa 40.5 (Componente 6, Requisitos 39.5, 40.2, 42.3 e 42.5): o pipeline com o planejador v2, offline: a música de teste, o motor nativo e um
// roteiro de turnos no lugar do Gemini. O .geminiV2 calcula os detalhes da análise em cache antes de planejar, monta as ferramentas com o motor e os
// stems do job, roda o verificador e, com o relatório reprovado e orçamento, a revisão pelo v2; o job traz o lint, o relatório e o registro da sessão.
// O modo Automático usa o v2 desde 24/12/2026.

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

/// O planejador clássico falso: devolve o plano dado e conta as chamadas.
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

@Suite("Pipeline com o planejador v2 (40.5)", .serialized)
struct PipelineV2Tests {
    @Test("o modo Automático usa o v2 com a chave, porque só ele escolhe loops; o clássico só roda quando escolhido")
    func automaticoNoV2() async throws {
        let bancada = try BancadaV2()
        defer { bancada.apagar() }
        let semPipeline = bancada.pipeline()
        let (projeto, _, _, plano) = try await preparar(bancada, semPipeline)
        let pipeline = bancada.pipeline(classico: plano)
        bancada.roteiro.definir([Turnos.chamadas([("registrar_plano", ["plano_json": .texto(EscritorJSON.escrever(plano))])], numero: 1),
                                 Turnos.texto("Pronto", numero: 2)])
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .automatico
        let doV2 = try await executar(pipeline, .planejar, projeto.id, opcoes)
        #expect(doV2.plano == plano && doV2.sessaoV2 != nil)
        #expect(bancada.roteiro.chamadosClassico == 0 && bancada.roteiro.criadosV2 == 1)

        opcoes.planejador = .gemini
        let doClassico = try await executar(pipeline, .planejar, projeto.id, opcoes)
        #expect(doClassico.plano == plano && doClassico.sessaoV2 == nil)
        #expect(bancada.roteiro.chamadosClassico == 1 && bancada.roteiro.criadosV2 == 1)
        #expect(try await bancada.repositorio.carregar(projeto.id).versoesDoPlano.last?.origem == .gemini)
    }
}
