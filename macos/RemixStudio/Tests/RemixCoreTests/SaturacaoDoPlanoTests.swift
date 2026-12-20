import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.9 (design de 09/12/2026, Frente E3): `saturacao`, o primeiro campo do formato 2 na raiz do plano, que só a F-SAT-NEURAL honra:
// `perfil` calor, fita ou clube, `drive` de 0 a 1 e `buses` uma lista não vazia, sem repetição, de bateria, baixo e master; todos opcionais. O
// schema de obter_schema_plano só o mostra com a flag; no job, o pipeline manda ao motor a pasta dos modelos instalados.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo saturacao do formato 2, na raiz do plano (tarefa 47.9)")
struct SaturacaoDoPlanoTests {
    @Test("o catálogo do formato 2 tem a saturacao no nível da raiz, honrada pela F-SAT-NEURAL; grave, breque e groove seguem nas seções")
    func noCatalogo() throws {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb", "loops", "timbres"])
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "saturacao" })
        #expect(campo.flag == "F-SAT-NEURAL" && campo.nivel == .raiz)
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .raiz }.map(\.nome) == ["saturacao", "master", "reverb", "timbres"])
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .secao }.map(\.nome) == ["grave", "breque", "groove", "bateria_pecas", "loops"])
    }
}

private final class Anotacoes: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let texto, _), .log(let texto): trava.withLock { itens.append(texto) }
        case .progresso: break
        }
    }
    var logs: [String] { trava.withLock { itens } }
}

private func executar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob(),
                      anotacoes: Anotacoes = Anotacoes()) async throws -> ResultadoDoJob {
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { anotacoes.anotar(e) } }
    defer { continuacao.finish() }
    let resultado = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
    continuacao.finish()
    await leitor.value
    return resultado
}

@Suite("A saturação neural no pipeline (tarefa 47.9)", .serialized)
struct SaturacaoNeuralNoPipelineTests {
    @Test("com os modelos instalados, o render recebe a pasta e a F-SAT-NEURAL vale, sem aviso; sem eles, o log diz e o motor a desliga com o aviso dos pesos")
    func noJob() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("sat-neural-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
        func pipeline(_ pasta: URL?) -> Pipeline {
            Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos, pesosDeSaturacao: { pasta })
        }
        let semPesos = pipeline(nil)
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await executar(semPesos, .musicaDeTeste, projeto.id)
        _ = try await executar(semPesos, .analisar, projeto.id)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.estilo = "house"
        opcoes.bpmAlvo = 124
        opcoes.flags = ["F-SAT-NEURAL"]

        func renderJSON(_ r: ResultadoDoJob) throws -> ObjetoJSON {
            let render = try #require(r.render)
            let pasta = repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: pasta) }  // ~40 MB por render: o disco é pequeno
            guard case .objeto(let o) = try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("render.json"), encoding: .utf8)) else {
                throw ErroDeModelo("render.json sem objeto")
            }
            return o
        }

        let anotacoesSem = Anotacoes()
        let sem = try renderJSON(try await executar(semPesos, .completo, projeto.id, opcoes, anotacoes: anotacoesSem))
        #expect(sem["flags_efetivas"] == [] && sem["avisos"] == ["Flag F-SAT-NEURAL ignorada: pesos de saturação neural não instalados."],
                "\(sem["avisos"] as Any)")
        #expect(anotacoesSem.logs.contains("Modelos de saturação neural não instalados: a F-SAT-NEURAL fica de fora."), "\(anotacoesSem.logs)")

        let com = try renderJSON(try await executar(pipeline(Referencias.versionada("saturacao-neural")), .completo, projeto.id, opcoes))
        #expect(com["flags_efetivas"] == ["F-SAT-NEURAL"] && com["avisos"] == [], "\(com["avisos"] as Any)")

        // sem a flag, o fornecedor nem é chamado
        let semFlag = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos,
                               pesosDeSaturacao: { Issue.record("o pipeline pediu os pesos sem a flag"); return nil })
        opcoes.flags = []
        let anotacoes = Anotacoes()
        _ = try renderJSON(try await executar(semFlag, .completo, projeto.id, opcoes, anotacoes: anotacoes))
        #expect(!anotacoes.logs.contains { $0.contains("saturação neural") })
    }
}
