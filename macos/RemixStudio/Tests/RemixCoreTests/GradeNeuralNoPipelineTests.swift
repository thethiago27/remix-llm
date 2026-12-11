import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.8 (design de 09/12/2026, Frente C2): a grade neural no job. Com a F-GRADE-NEURAL, o pipeline roda o modelo instalado (aqui, um de
// mentira que conhece os compassos da análise), guarda a grade no cache ao lado dos detalhes e manda os detalhes com `grade_neural` ao render;
// sem o modelo, os detalhes vão sem ela e o motor desliga a flag com o aviso.

/// Um modelo de mentira: downbeat (logit 4) no quadro de um tempo depois de cada início de compasso da análise e beat em cada tempo; -6 no
/// resto. Conta as janelas que rodou; a janela `w` começa onde o `AnalisadorDeGrade.iniciosDasJanelas` diz, com os quadros da música
/// estimados pela duração da análise (um quadro a mais ou a menos só mexe na última janela, dentro da tolerância do alinhamento). Os testes
/// da coerência do pipeline (`CoerenciaDoPipelineTests`) também o usam.
final class ModeloQueConheceAAnalise: ModeloDeGrade, @unchecked Sendable {
    let identificador = "mentira-do-pipeline"
    private let trava = NSLock()
    private var janelas = 0
    private let downbeats: Set<Int>
    private let beats: Set<Int>
    private let inicios: [Int]

    init(_ analise: Analise) {
        var d = Set<Int>(), b = Set<Int>()
        for k in 0..<(analise.iniciosCompasso.count - 1) {
            let tempo = (analise.iniciosCompasso[k + 1] - analise.iniciosCompasso[k]) / 4
            d.insert(Int(((analise.iniciosCompasso[k] + tempo) * 50).rounded()))
            for j in 0..<4 { b.insert(Int(((analise.iniciosCompasso[k] + Double(j) * tempo) * 50).rounded())) }
        }
        downbeats = d
        beats = b
        inicios = AnalisadorDeGrade.iniciosDasJanelas(quadros: LogMelDoBeatThis.quadros(amostras: Int((analise.duracao * 22_050).rounded())))
    }

    var rodadas: Int { trava.withLock { janelas } }

    func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float]) {
        let w = trava.withLock { defer { janelas += 1 }; return janelas }
        let quadros = (0..<1500).map { inicios[min(w, inicios.count - 1)] + $0 }
        return (quadros.map { beats.contains($0) ? 4 : -6 }, quadros.map { downbeats.contains($0) ? 4 : -6 })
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

private func comAFlag() -> OpcoesDoJob {
    var opcoes = OpcoesDoJob()
    opcoes.planejador = .regras
    opcoes.estilo = "house"
    opcoes.bpmAlvo = 124
    opcoes.flags = ["F-GRADE-NEURAL"]
    return opcoes
}

@Suite("A grade neural no pipeline (tarefa 47.8)", .serialized)
struct GradeNeuralNoPipelineTests {
    @Test("com o modelo, a grade vai ao render (a flag efetiva, sem aviso) e fica no cache; o segundo job a lê de lá sem rodar o modelo; sem o modelo, a flag sai com o aviso dos pesos")
    func noJob() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("grade-neural-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
        func pipeline(_ modelo: (any ModeloDeGrade)?) -> Pipeline {
            Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos, modeloDeGrade: { modelo })
        }
        let semModelo = pipeline(nil)
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await executar(semModelo, .musicaDeTeste, projeto.id)
        let analise = try #require(try await executar(semModelo, .analisar, projeto.id).analise)

        func renderJSON(_ r: ResultadoDoJob) throws -> ObjetoJSON {
            let render = try #require(r.render)
            let pasta = repositorio.pasta(de: projeto.id).appendingPathComponent(render.pasta, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: pasta) }  // ~40 MB por render: o disco é pequeno
            guard case .objeto(let o) = try LeitorJSON.ler(String(contentsOf: pasta.appendingPathComponent("render.json"), encoding: .utf8)) else {
                throw ErroDeModelo("render.json sem objeto")
            }
            return o
        }

        // sem o modelo: o motor desliga a flag com o aviso dos pesos
        let anotacoesSem = Anotacoes()
        let sem = try renderJSON(try await executar(semModelo, .completo, projeto.id, comAFlag(), anotacoes: anotacoesSem))
        #expect(sem["flags_efetivas"] == [] && sem["avisos"] == ["Flag F-GRADE-NEURAL ignorada: pesos do modelo de grade não instalados."], "\(sem["avisos"] as Any)")
        #expect(anotacoesSem.logs.contains("Modelo de grade neural não instalado: a F-GRADE-NEURAL fica de fora."), "\(anotacoesSem.logs)")

        // com o modelo: a grade vai ao render e ao cache
        let modelo = ModeloQueConheceAAnalise(analise)
        let comModelo = pipeline(modelo)
        let anotacoes = Anotacoes()
        let com = try renderJSON(try await executar(comModelo, .completo, projeto.id, comAFlag(), anotacoes: anotacoes))
        #expect(com["flags_efetivas"] == ["F-GRADE-NEURAL"] && com["avisos"] == [], "\(com["avisos"] as Any)")
        #expect(anotacoes.logs.contains { $0.hasPrefix("Grade neural: tempo 1 deslocado 1 tempo(s), confiança") }, "\(anotacoes.logs)")
        let rodadas = modelo.rodadas
        #expect(rodadas > 0)
        let guardadas = try FileManager.default.contentsOfDirectory(atPath: caches.pastaDeDetalhes.path).filter { $0.hasSuffix("_grade-neural.json") }
        #expect(guardadas.count == 1, "\(guardadas)")

        // o segundo job lê a grade do cache
        let deNovo = Anotacoes()
        _ = try renderJSON(try await executar(comModelo, .completo, projeto.id, comAFlag(), anotacoes: deNovo))
        #expect(modelo.rodadas == rodadas && deNovo.logs.contains("Grade neural reaproveitada do cache em disco."), "\(deNovo.logs)")
    }

    @Test("o cache da grade neural: a assinatura muda com o modelo e com o mix; um arquivo corrompido é como nenhum; os detalhes ganham a grade sem perder o resto")
    func cache() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("cache-grade-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let mix = pasta.appendingPathComponent("mix.wav"), outro = pasta.appendingPathComponent("outro.wav")
        try Data(repeating: 1, count: 1000).write(to: mix)
        try Data(repeating: 2, count: 1000).write(to: outro)
        let cache = CacheDaGradeNeural(pasta: pasta)
        let a = try CacheDaGradeNeural.assinatura(mix: mix, modelo: "m1")
        let comOutroModelo = try CacheDaGradeNeural.assinatura(mix: mix, modelo: "m2"), comOutroMix = try CacheDaGradeNeural.assinatura(mix: outro, modelo: "m1")
        #expect(a != comOutroModelo && a != comOutroMix)
        let grade = GradeNeural(modelo: "m1", iniciosCompasso: [0.5, 2.5, 4.5], bpm: 120, deslocamentoTempos: 2, confiancaDownbeat: 0.8)
        let arquivo = try cache.gravar(grade, mix: mix)
        let lida = try cache.ler(mix: mix, modelo: "m1"), deOutroModelo = try cache.ler(mix: mix, modelo: "m2")
        #expect(lida == grade && deOutroModelo == nil)
        try Data("{".utf8).write(to: arquivo)
        #expect(try cache.ler(mix: mix, modelo: "m1") == nil)

        let analise = try PlanosDeLint.analise()
        let detalhes = try DetalhesSinteticos().detalhes(para: analise)
        let com = try detalhes.comGradeNeural(grade)
        #expect(com.gradeNeural == grade && detalhes.gradeNeural == nil)
        #expect(com.blocos == detalhes.blocos && com.baixo == detalhes.baixo && com.margemDoTom == detalhes.margemDoTom)
    }
}
