import Foundation
import Testing
@testable import RemixCore

private final class CofreGeminiSentinela: CofreDeChaves, @unchecked Sendable {
    private let trava = NSLock()
    private var leituras = 0
    var vezes: Int { trava.withLock { leituras } }
    func chaveGemini() throws -> String { trava.withLock { leituras += 1 }; return "chave-gemini-nao-lida" }
    func salvarChaveGemini(_ chave: String) throws {}
    func removerChaveGemini() throws {}
    func importarDeArquivoEnv(_ url: URL) throws -> Bool { false }
}

private final class TransporteMetaDoPipeline: TransporteMeta, @unchecked Sendable {
    private let trava = NSLock()
    private var turnos: [TurnoDoModelo]
    private var modelosRecebidos: [String] = []
    private var indice = 0

    init(turnos: [TurnoDoModelo]) { self.turnos = turnos }

    func enviar(_ requisicao: RequisicaoMeta, chave: String) async throws -> TurnoDoModelo {
        trava.withLock {
            modelosRecebidos.append(requisicao.modelo)
            let i = indice
            indice += 1
            if i < turnos.count { return turnos[i] }
            return TurnoDoModelo(idDaInteracao: "resp_\(i)", passosBrutos: [], texto: "Fim.")
        }
    }

    func testarChave(_ chave: String) async throws {}
    func contarTokens(_ texto: String, modelo: String, chave: String) async throws -> Int { 10 }
    var modelos: [String] { trava.withLock { modelosRecebidos } }
}

private func executarPipeline(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await _ in fluxo {} }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

@Suite("Pipeline com o planejador Meta (Muse Wonder + Muse Ember)", .serialized)
struct PipelineMetaTests {
    @Test("Gerar remix completo com Meta: grava origem meta, transporte responses, modelo muse-wonder-1.0, Diagnóstico 'Meta' e nunca lê chave do Gemini")
    func completoComMeta() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-meta-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: raiz) }

        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let cofreGemini = CofreGeminiSentinela()
        let cofreMeta = CofreDeChavesMetaEmMemoria(chaveInicial: "LLM_pipeline_meta_123")
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())

        // 1. Cria música de teste e analisa para ter um plano válido de referência
        let pipelinePrep = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: cofreGemini, cofreMeta: cofreMeta, pesos: pesos,
                                    fabricaDoTranscritor: { TranscritorFalso(disponivel: false) })
        let projeto = try await repositorio.criar(nome: "Teste Meta")
        _ = try await executarPipeline(pipelinePrep, .musicaDeTeste, projeto.id, OpcoesDoJob())
        let analisado = try await executarPipeline(pipelinePrep, .analisar, projeto.id, OpcoesDoJob())
        let analise = try #require(analisado.analise)
        let stems = try #require(analisado.stems)
        let plano = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: stems)
        let planoTexto = BancadaDeFerramentas.textoDoPlano(plano)

        let transporte = TransporteMetaDoPipeline(turnos: [
            TurnoDoModelo(
                idDaInteracao: "resp_1",
                passosBrutos: [["type": "function_call", "call_id": "c1", "name": "registrar_plano", "arguments": .texto(EscritorJSON.escrever(["plano_json": planoTexto], indentacao: nil))]],
                chamadas: [ChamadaDeFuncao(id: "c1", nome: "registrar_plano", argumentos: ["plano_json": planoTexto])]
            ),
            TurnoDoModelo(
                idDaInteracao: "resp_2",
                passosBrutos: [["type": "function_call", "call_id": "c2", "name": "verificar_plano", "arguments": "{}"]],
                chamadas: [ChamadaDeFuncao(id: "c2", nome: "verificar_plano", argumentos: .objeto(ObjetoJSON()))]
            ),
        ])

        let pipeline = Pipeline(
            motor: motor,
            repositorio: repositorio,
            caches: caches,
            cofre: cofreGemini,
            cofreMeta: cofreMeta,
            pesos: pesos,
            fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
            fabricaDoMeta: { opcoes, ferramentas, log, progresso in
                try PlanejadorMeta(
                    modeloPrincipal: opcoes.modeloMeta,
                    esforcoPrincipal: opcoes.esforcoMeta,
                    modeloRevisao: opcoes.modeloRevisaoMeta,
                    esforcoRevisao: opcoes.esforcoRevisaoMeta,
                    transporte: transporte,
                    cofre: cofreMeta,
                    orcamento: opcoes.orcamentoV2,
                    ferramentas: ferramentas,
                    aoRegistrarLog: log,
                    aoProgredir: progresso
                )
            }
        )

        var opcoes = OpcoesDoJob()
        opcoes.planejador = .meta
        opcoes.exportarMIDI = false
        AjustesDaQualidade().aplicar(em: &opcoes)

        let r = try await executarPipeline(pipeline, .completo, projeto.id, opcoes)
        let sessao = try #require(r.sessaoV2)
        #expect(sessao.motivoDaParada == .verificado)
        #expect(sessao.provedor == "meta")
        #expect(cofreGemini.vezes == 0)
        #expect(transporte.modelos == ["muse-wonder-1.0", "muse-wonder-1.0"])

        let salvo = try await repositorio.carregar(projeto.id)
        let versao = try #require(salvo.versoesDoPlano.last)
        #expect(versao.origem == .meta)
        #expect(versao.planejador == "meta")
        #expect(versao.transporte == "responses")
        #expect(versao.modelo == "muse-wonder-1.0")

        let resumo = ResumoDaSessaoV2(sessao, papel: .planejamento)
        #expect(resumo.nomeDoPlanejador == "Meta")
        #expect(resumo.provedor == "meta")
    }
}
