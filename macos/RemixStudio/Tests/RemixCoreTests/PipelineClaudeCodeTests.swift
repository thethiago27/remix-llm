import Foundation
import Testing
@testable import RemixCore

// Tarefa 45.6: o pipeline com o planejador Claude pelo Claude Code, offline: a música de teste, o motor nativo e o `claude` simulado no lugar do
// processo real. O mesmo caminho do `.geminiV2` (detalhes em cache, sessão, lint, verificador, revisão, versão do plano e o `sessao-llm.jsonl`),
// com a origem `claude-code`, sem transporte e com o apelido do modelo; a conferência do `claude` antes da separação; e o `.claudeCode` nunca
// toca na chave do Gemini.

/// Um cofre que conta as leituras da chave do Gemini: o planejador Claude não pode fazer nenhuma.
private final class CofreQueConta: CofreDeChaves, @unchecked Sendable {
    private let trava = NSLock()
    private var leituras = 0
    var vezes: Int { trava.withLock { leituras } }
    func chaveGemini() throws -> String { trava.withLock { leituras += 1 }; return "chave-que-nao-deve-ser-lida" }
    func salvarChaveGemini(_ chave: String) throws {}
    func removerChaveGemini() throws {}
    func importarDeArquivoEnv(_ url: URL) throws -> Bool { false }
}

private final class RegistroDoJob: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    private var conferencias = 0
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let t, _), .log(let t): trava.withLock { itens.append(t) }
        case .progresso: break
        }
    }
    func conferiu() { trava.withLock { conferencias += 1 } }
    var linhas: [String] { trava.withLock { itens } }
    var vezesConferido: Int { trava.withLock { conferencias } }
}

private struct BancadaClaude {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
    let cofre = CofreQueConta()
    let registro = RegistroDoJob()

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipeline-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
    }

    func pipeline(_ simulado: ClaudeCodeSimulado, limiares: Limiares? = nil, conferencia: (@Sendable () async throws -> Void)? = nil) -> Pipeline {
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let registro = self.registro
        return Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: cofre, pesos: pesos, limiares: limiares,
                        fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
                        fabricaDoClaudeCode: { opcoes, ferramentas, log, progresso in
                            PlanejadorClaudeCode(modelo: opcoes.modeloClaude, esforco: opcoes.esforcoClaude, orcamento: opcoes.orcamentoV2, ferramentas: ferramentas,
                                                 executavel: URL(fileURLWithPath: "/simulado/claude"), executor: simulado,
                                                 ambiente: ["PATH": "/usr/bin:/bin"], aoRegistrarLog: log, aoProgredir: progresso)
                        },
                        conferenciaDoClaudeCode: { _ in
                            registro.conferiu()
                            try await conferencia?()
                        })
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }
}

private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob, registro: RegistroDoJob) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { registro.anotar(e) } }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

private func preparar(_ bancada: BancadaClaude, _ pipeline: Pipeline) async throws -> (projeto: Projeto, plano: JSONValor) {
    let projeto = try await bancada.repositorio.criar(nome: "Música de teste")
    _ = try await executar(pipeline, .musicaDeTeste, projeto.id, OpcoesDoJob(), registro: RegistroDoJob())
    let analisado = try await executar(pipeline, .analisar, projeto.id, OpcoesDoJob(), registro: RegistroDoJob())
    let analise = try #require(analisado.analise), stems = try #require(analisado.stems)
    return (projeto, try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(analise, stems: stems))
}

private func opcoesDoClaude() -> OpcoesDoJob {
    var o = OpcoesDoJob()
    o.planejador = .claudeCode
    o.modeloClaude = .sonnet
    o.esforcoClaude = .high
    o.exportarMIDI = false
    return o
}

@Suite("Pipeline com o planejador Claude Code (45.6)", .serialized)
struct PipelineClaudeCodeTests {
    @Test("Gerar remix completo com o Claude: a versão claude-code sem transporte e com o apelido do modelo, o verificador, o lint e o sessao-llm.jsonl; a chave do Gemini nunca é lida")
    func completoComClaude() async throws {
        let bancada = try BancadaClaude()
        defer { bancada.apagar() }
        let (projeto, plano) = try await preparar(bancada, bancada.pipeline(ClaudeCodeSimulado(passos: [])))
        let texto = BancadaDeFerramentas.textoDoPlano(plano)
        let simulado = ClaudeCodeSimulado(passos: [.chamadas([("registrar_plano", ["plano_json": texto]), ("previa_secoes", ["plano_json": texto, "secoes": "1"])]),
                                                   .chamadas([("verificar_plano", [:])])])
        let pipeline = bancada.pipeline(simulado)
        let r = try await executar(pipeline, .completo, projeto.id, opcoesDoClaude(), registro: bancada.registro)
        let sessao = try #require(r.sessaoV2)
        #expect(sessao.motivoDaParada == .verificado && sessao.consumo.previas == 1 && sessao.consumo.verificacoes == 1 && sessao.consumo.dentroDosLimites)
        #expect(r.plano == plano && r.relatorioDoVerificador != nil)
        // a versão do plano
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        let versao = try #require(salvo.versoesDoPlano.last)
        #expect(versao.origem == .claudeCode && versao.planejador == "claude-code" && versao.transporte == nil && versao.modelo == "sonnet")
        #expect(versao.skills.first?.nome == CatalogoDeSkills.nomeDoFluxo)
        // o render traz o registro do Claude, com o resumo da sessão no fim (o Diagnóstico lê)
        let render = try #require(r.render)
        #expect(Set(["verificador.json", "sessao-llm.jsonl", "lint.json"]).isSubset(of: Set(render.arquivos)))
        let jsonl = try String(contentsOf: bancada.repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta).appendingPathComponent("sessao-llm.jsonl"),
                               encoding: .utf8)
        let linhas = jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
        #expect(linhas.last?["tipo"] == "resumo" && ResumoDaSessaoV2.ler(jsonl: jsonl) == [ResumoDaSessaoV2(sessao, papel: .planejamento)])
        #expect(linhas.dropLast().allSatisfy { $0["provedor"] == "claude-code" })
        #expect(sessao.audioDesligado == PlanejadorClaudeCode.semAudio)
        // o argv, o pedido e a conferência
        #expect(simulado.registro.argv.firstIndex(of: "--model").map { simulado.registro.argv[$0 + 1] } == "sonnet")
        #expect(simulado.registro.argv.firstIndex(of: "--effort").map { simulado.registro.argv[$0 + 1] } == "high")
        #expect(simulado.registro.entrada.contains("remix house, 124 BPM, drop forte no refrão"))
        #expect(bancada.registro.vezesConferido == 1)
        #expect(bancada.registro.linhas.contains { $0.hasPrefix("Pedindo arranjo ao Claude Code (claude sonnet [effort=high])") })
        #expect(bancada.registro.linhas.contains { $0.hasPrefix("RAG local pronto:") })
        #expect(bancada.registro.linhas.contains { $0.hasPrefix("RAG local:") })
        #expect(simulado.registro.ferramentas.contains("buscar_conhecimento") && simulado.registro.ferramentas.count == 8)
        #expect(simulado.registro.sistema.contains("## Conhecimento recuperado automaticamente (RAG local)"))
        #expect(bancada.registro.linhas.contains { $0.hasPrefix("Claude Code: sessão encerrada (verificado)") })
        #expect(bancada.cofre.vezes == 0, "o planejador Claude não toca na chave do Gemini")
    }

    @Test("sem o claude ou sem login, o job falha antes de separar, analisar e renderizar")
    func conferenciaFalha() async throws {
        let bancada = try BancadaClaude()
        defer { bancada.apagar() }
        let (projeto, _) = try await preparar(bancada, bancada.pipeline(ClaudeCodeSimulado(passos: [])))
        let simulado = ClaudeCodeSimulado(passos: [.chamadas([("registrar_plano", ["plano_json": BancadaDoV2.base])])])
        for erro in [ErroDoClaudeCode.semLogin, .naoEncontrado(procurados: ["/opt/homebrew/bin/claude"]), .foraDaAssinatura("api_key")] {
            let pipeline = bancada.pipeline(simulado, conferencia: { throw erro })
            let registro = RegistroDoJob()
            await #expect(throws: erro) { _ = try await executar(pipeline, .completo, projeto.id, opcoesDoClaude(), registro: registro) }
            #expect(registro.linhas.isEmpty, "nenhuma etapa rodou antes da conferência")
        }
        #expect(simulado.registro.argv.isEmpty && bancada.cofre.vezes == 0)
        let salvo = try await bancada.repositorio.carregar(projeto.id)
        #expect(salvo.versoesDoPlano.isEmpty)
    }

    @Test("com um portão suave que reprova, o pipeline chama a revisão do Claude numa sessão nova com o orçamento que sobrou e o relatório do verificador")
    func revisaoPeloClaude() async throws {
        let url = try #require(Limiares.urlDoBundle)
        let lido = try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
        var raiz = try #require(lido.objeto)
        let lista = try #require(raiz["limiares"]?.lista).map { e -> JSONValor in
            guard e["id"] == "L-EMENDA-QUEDA-MAX-DB" else { return e }
            return e.comChave("status", "teste de reprovação").comChave("valor", 0.01)
        }
        raiz["limiares"] = .lista(lista)
        let limiares = try Limiares(json: .objeto(raiz))
        let bancada = try BancadaClaude()
        defer { bancada.apagar() }
        let (projeto, plano) = try await preparar(bancada, bancada.pipeline(ClaudeCodeSimulado(passos: []), limiares: limiares))
        let texto = BancadaDeFerramentas.textoDoPlano(plano)
        var simulado = ClaudeCodeSimulado(passos: [])
        simulado.passosPorSessao = [[.chamadas([("registrar_plano", ["plano_json": texto])]), .texto("Pronto.")],
                                    [.chamadas([("registrar_plano", ["plano_json": texto])]), .texto("Revisado.")]]
        let pipeline = bancada.pipeline(simulado, limiares: limiares)
        let r = try await executar(pipeline, .completo, projeto.id, opcoesDoClaude(), registro: bancada.registro)
        let relatorio = try #require(r.relatorioDoVerificador)
        #expect(!relatorio.aprovado && relatorio.portoes.contains { $0.id == "V-EMENDAS" && $0.reprova })
        let revisao = try #require(r.revisaoV2)
        #expect(revisao.plano == plano && revisao.audioDesligado == PlanejadorClaudeCode.semAudio)
        #expect(simulado.registro.sessoes == 2)
        let pedidos = simulado.registro.entradas
        #expect(pedidos.count == 2 && pedidos[1].contains("Relatório do verificador"))
        // o orçamento da revisão é o que sobrou da sessão do plano
        let usadas = try #require(r.sessaoV2).consumo.chamadasDeModelo
        #expect(simulado.registro.argv.firstIndex(of: "--max-turns").map { simulado.registro.argv[$0 + 1] } == String(OrcamentoV2.padrao.chamadasDeModelo - usadas))
        #expect(bancada.registro.linhas.contains("Revisão do v2 ignorada (não reduziu a dívida do verificador sem portão duro); mantido o render anterior."))
        #expect(bancada.registro.linhas.contains("Revisando o plano com o Claude Code a partir do verificador..."))
        #expect(bancada.cofre.vezes == 0)
    }
}
