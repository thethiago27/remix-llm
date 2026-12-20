import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// A caracterização do `Pipeline.executar`: uma sequência fixa de jobs na música de teste (o motor nativo, um roteiro no lugar do Gemini v2 e
// um planejador clássico falso) que passa por todos os ramos do job: separar, analisar, planejar, renderizar com a versão atual e com o plano
// editado (no preview parcial e inválido), o completo com o verificador, os reparos, o Atmos, a revisão do v2 (recusada e com erro) e a
// revisão clássica da crítica (aceita e com erro). Com `REMIX_CARACTERIZACAO` apontando uma pasta, cada job grava ali os eventos, o resumo
// do resultado e os arquivos do render, e o fim grava o `projeto.json`, normalizados, para comparar duas versões do código com `diff -r`.
// Leva uns 3 minutos: só roda com `REMIX_CARACTERIZACAO` ou com `REMIX_TESTES_LENTOS=1`.

private final class EventosAnotados: @unchecked Sendable {
    private let trava = NSLock()
    private var itens: [String] = []
    func anotar(_ e: EventoDoJob) {
        switch e {
        case .etapa(let t, let f): trava.withLock { itens.append("etapa \(String(format: "%.3f", f)): \(t)") }
        case .log(let t): trava.withLock { itens.append("log: \(t)") }
        case .progresso: break
        }
    }
    var todas: [String] { trava.withLock { itens } }
}

/// Os turnos do roteiro do v2, em ordem, para todas as sessões do job.
private final class RoteiroDaCaracterizacao: @unchecked Sendable {
    private let trava = NSLock()
    private var turnos: [TurnoDoModelo] = []
    private var indice = 0
    func definir(_ t: [TurnoDoModelo]) { trava.withLock { turnos = t; indice = 0 } }
    func proximo() -> TurnoDoModelo {
        trava.withLock {
            defer { indice += 1 }
            return indice < turnos.count ? turnos[indice] : Turnos.texto("Encerrado.", numero: indice + 1)
        }
    }
}

/// O planejador clássico do job, no lugar do Gemini: devolve o plano dado e, na revisão, o plano revisado ou o erro.
private struct PlanejadorClassicoFalso: PlanejadorRevisor {
    let plano: JSONValor
    let revisado: JSONValor?

    func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor { plano }

    func revisar(_ analise: Analise, pedido: String, planoAtual: JSONValor, relatorio: JSONValor, stems: Set<String>?) async throws -> JSONValor {
        guard let revisado else { throw PlanoInvalido(erros: ["a revisão falsa não devolveu plano"]) }
        return revisado
    }
}

private final class PlanoDoClassico: @unchecked Sendable {
    private let trava = NSLock()
    private var atual: PlanejadorClassicoFalso?
    func definir(_ p: PlanejadorClassicoFalso) { trava.withLock { atual = p } }
    var planejador: PlanejadorClassicoFalso? { trava.withLock { atual } }
}

private struct BancadaDaCaracterizacao {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let caches: GerenciadorDeCaches
    let pesos: GerenciadorDePesos
    let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 512)
    let roteiro = RoteiroDaCaracterizacao()
    let classico = PlanoDoClassico()
    let saida: URL?
    static let chave = "chave-da-caracterizacao-do-pipeline"

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("caracterizacao-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        saida = ProcessInfo.processInfo.environment["REMIX_CARACTERIZACAO"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let saida { try FileManager.default.createDirectory(at: saida, withIntermediateDirectories: true) }
    }

    func pipeline(limiares: Limiares? = nil) -> Pipeline {
        let roteiro = self.roteiro, classico = self.classico
        let transporte = TransporteRoteirizado { _, _ in roteiro.proximo() }
        return Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), pesos: pesos,
                        limiares: limiares,
                        fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
                        fabricaDoGemini: { _, _ in
                            guard let falso = classico.planejador else { throw PlanoInvalido(erros: ["sem planejador clássico no roteiro"]) }
                            return PlanejadorLLM(planejador: falso, rotulo: "clássico falso [teste]", modelo: "gemini-falso")
                        },
                        fabricaDoGeminiV2: { opcoes, ferramentas, log, progresso in
                            try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, transporte: transporte,
                                                   cofre: CofreDeChavesEmMemoria(chaveInicial: Self.chave), guardarNoServidor: opcoes.guardarNoServidor,
                                                   orcamento: opcoes.orcamentoV2, ferramentas: ferramentas, aoRegistrarLog: log, aoProgredir: progresso)
                        },
                        diretorEspacial: { nil })
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }

    /// Os caminhos da pasta temporária, os ids dos renders, as datas e os tempos saem iguais em toda execução.
    func normalizar(_ texto: String) -> String {
        var t = texto.replacingOccurrences(of: raiz.path, with: "<RAIZ>")
        t = t.replacingOccurrences(of: raiz.resolvingSymlinksInPath().path, with: "<RAIZ>")
        for (padrao, troca) in [(#"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}"#, "<UUID>"),
                                (#"\b[0-9a-f]{16}\b"#, "<JOB>"),
                                (#"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z"#, "<DATA>"),
                                (#""tempo_ms": \d+"#, #""tempo_ms": 0"#)] {
            t = t.replacingOccurrences(of: padrao, with: troca, options: .regularExpression)
        }
        return t
    }

    func gravar(_ nome: String, _ texto: String) throws {
        guard let saida else { return }
        try Data(normalizar(texto).utf8).write(to: saida.appendingPathComponent(nome))
    }
}

private func sha256(_ url: URL) throws -> String {
    SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
}

/// Roda o job e devolve o resultado (ou o erro) com os eventos.
private func rodar(_ pipeline: Pipeline, _ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob) async -> (Result<ResultadoDoJob, any Error>, [String]) {
    let anotados = EventosAnotados()
    let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
    let leitor = Task { for await e in fluxo { anotados.anotar(e) } }
    let resultado: Result<ResultadoDoJob, any Error>
    do { resultado = .success(try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)) }
    catch { resultado = .failure(error) }
    continuacao.finish()
    await leitor.value
    return (resultado, anotados.todas)
}

/// O resumo do job e os arquivos do render (o texto dos JSONs e o SHA-256 dos binários), e apaga a pasta do render (o disco é pequeno).
private func registrar(_ bancada: BancadaDaCaracterizacao, _ nome: String, _ projeto: UUID,
                       _ saida: (Result<ResultadoDoJob, any Error>, [String])) throws -> ResultadoDoJob? {
    var linhas = ["# \(nome)", "", "## eventos"] + saida.1
    var devolvido: ResultadoDoJob?
    switch saida.0 {
    case .failure(let erro):
        linhas += ["", "## erro", "\(type(of: erro)): \(Pipeline.descrever(erro))"]
    case .success(let r):
        devolvido = r
        linhas += ["", "## resultado",
                   "stems: \(r.stems.map { $0.sorted().joined(separator: ",") } ?? "nil")",
                   "analise: \(r.analise.map { "bpm \($0.bpm), \($0.secoes.count) seções" } ?? "nil")",
                   "versaoDoPlano: \(r.versaoDoPlano.map(String.init) ?? "nil")",
                   "avisos: \(r.avisos)",
                   "lint: \(r.lint.map(\.regra))",
                   "sessaoV2: \(r.sessaoV2.map { "\($0.motivoDaParada.rawValue) registro \($0.registro) modelo \($0.consumo.chamadasDeModelo)" } ?? "nil")",
                   "revisaoV2: \(r.revisaoV2.map { "\($0.motivoDaParada.rawValue) registro \($0.registro)" } ?? "nil")",
                   "skillsForaDoCatalogo: \(r.skillsForaDoCatalogo.count)",
                   "letra: \(r.letra == nil ? "nil" : "sim")",
                   "relatorio: \(r.relatorio.map { "ok \($0.ok), problemas \($0.problemas)" } ?? "nil")",
                   "verificador: \(r.relatorioDoVerificador.map { rel in rel.portoes.map { "\($0.id)\($0.secoes) \($0.reprova ? "reprova" : "avisa")" } } ?? [])",
                   "metricasV2: \(r.metricasV2 == nil ? "nil" : "sim")",
                   "masterEstudio: \(r.masterEstudio == nil ? "nil" : "sim")",
                   "marcos: \(r.marcos.map(\.nome))",
                   "duracaoS: \(r.duracaoS.map { String($0) } ?? "nil")",
                   "projeto: \(r.projeto.map { "versão atual \($0.versaoAtual.map(String.init) ?? "nil"), \($0.versoesDoPlano.count) versões, \($0.renders.count) renders" } ?? "nil")",
                   "plano: \(r.plano.map { EscritorJSON.escrever($0, indentacao: nil) } ?? "nil")"]
        if let render = r.render {
            let pasta = bancada.repositorio.pasta(de: projeto).appendingPathComponent(render.pasta, isDirectory: true)
            linhas += ["", "## render", "versaoDoPlano: \(render.versaoDoPlano)", "secoes: \(render.secoes)", "arquivos: \(render.arquivos)",
                       "flagsEfetivas: \(render.flagsEfetivas)"]
            for arquivo in render.arquivos {
                let url = pasta.appendingPathComponent(arquivo)
                if arquivo.hasSuffix(".json") || arquivo.hasSuffix(".jsonl") {
                    linhas += ["", "### \(arquivo)", try String(contentsOf: url, encoding: .utf8)]
                } else if arquivo == MasterAtmos.nomeDoWAV {
                    // o ADM BWF muda a cada gravação (a data no cabeçalho): só o tamanho
                    linhas += ["", "### \(arquivo)", "bytes \(try FileManager.default.attributesOfItem(atPath: url.path)[.size] ?? 0)"]
                } else {
                    linhas += ["", "### \(arquivo)", "sha256 \(try sha256(url))"]
                }
            }
            try? FileManager.default.removeItem(at: pasta)
        }
    }
    try bancada.gravar("\(nome).txt", linhas.joined(separator: "\n") + "\n")
    return devolvido
}

/// Os limiares do bundle com um limiar trocado.
private func limiares(trocando id: String, valor: Double, status: String) throws -> Limiares {
    let url = try #require(Limiares.urlDoBundle)
    var raiz = try #require(try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8)).objeto)
    let lista = try #require(raiz["limiares"]?.lista).map { e -> JSONValor in
        e["id"] == .texto(id) ? e.comChave("valor", .real(valor)).comChave("status", .texto(status)) : e
    }
    raiz["limiares"] = .lista(lista)
    return try Limiares(json: .objeto(raiz))
}

/// O plano com o nome de cada seção trocado por um que é drop e break ao mesmo tempo: a crítica sempre reprova o drop que não supera o break.
private func comDropsEBreaks(_ plano: JSONValor) throws -> JSONValor {
    var raiz = try #require(plano.objeto)
    let secoes = try #require(raiz["secoes"]?.lista).enumerated().map { i, s in s.comChave("nome", .texto("drop break \(i + 1)")) }
    raiz["secoes"] = .lista(secoes)
    return .objeto(raiz)
}

/// O plano só com as primeiras seções.
private func comSecoes(_ plano: JSONValor, primeiras n: Int) throws -> JSONValor {
    var raiz = try #require(plano.objeto)
    raiz["secoes"] = .lista(Array(try #require(raiz["secoes"]?.lista).prefix(n)))
    return .objeto(raiz)
}

private func opcoesDasRegras() -> OpcoesDoJob {
    var o = OpcoesDoJob()
    o.planejador = .regras
    o.estilo = "house"
    o.bpmAlvo = 124
    o.exportarMIDI = false
    o.letraParaOPlanejador = false
    return o
}

@Suite("Caracterização do pipeline: todos os ramos do job (REMIX_CARACTERIZACAO ou REMIX_TESTES_LENTOS=1)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["REMIX_CARACTERIZACAO"] != nil
                    || ProcessInfo.processInfo.environment["REMIX_TESTES_LENTOS"] == "1"))
struct CaracterizacaoDoPipelineTests {
    @Test("a sequência fixa de jobs passa por separar, analisar, planejar, renderizar, verificar, reparar, revisar e gravar")
    func sequenciaFixa() async throws {
        let bancada = try BancadaDaCaracterizacao()
        defer { bancada.apagar() }
        let pipeline = bancada.pipeline()
        let projeto = try await bancada.repositorio.criar(nome: "Música de teste")
        let id = projeto.id

        _ = try registrar(bancada, "01-musica-de-teste", id, await rodar(pipeline, .musicaDeTeste, id, OpcoesDoJob()))
        _ = try registrar(bancada, "02-separar", id, await rodar(pipeline, .separar, id, opcoesDasRegras()))
        _ = try registrar(bancada, "03-analisar", id, await rodar(pipeline, .analisar, id, opcoesDasRegras()))
        let planejado = try #require(try registrar(bancada, "04-planejar-regras", id, await rodar(pipeline, .planejar, id, opcoesDasRegras())))
        let planoDasRegras = try #require(planejado.plano)

        _ = try registrar(bancada, "05-renderizar-versao-atual", id, await rodar(pipeline, .renderizar, id, opcoesDasRegras()))

        var parcial = opcoesDasRegras()
        parcial.planoManual = planoDasRegras
        parcial.secoes = "1,2"
        parcial.verificar = true
        _ = try registrar(bancada, "06-renderizar-manual-parcial", id, await rodar(pipeline, .renderizar, id, parcial))

        var completo = opcoesDasRegras()
        completo.verificar = true
        completo.exportarMIDI = true
        completo.exportarStems = true
        completo.exportarAtmos = true
        _ = try registrar(bancada, "07-completo-regras-verificar-midi-stems-atmos", id, await rodar(pipeline, .completo, id, completo))

        // o v2 com um portão suave que sempre reprova: os reparos não o resolvem, e a revisão do v2 roda depois deles
        let reprovando = bancada.pipeline(limiares: try limiares(trocando: "L-CHOQUE-MAX", valor: 0.000_001, status: "validado"))
        let planoJSON = EscritorJSON.escrever(planoDasRegras, indentacao: nil)
        var v2 = opcoesDasRegras()
        v2.planejador = .geminiV2
        v2.verificar = true
        bancada.roteiro.definir([
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(planoJSON)])], numero: 1),
            Turnos.texto("Plano registrado.", numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(planoJSON)])], numero: 3),
            Turnos.texto("Revisão registrada.", numero: 4),
        ])
        _ = try registrar(bancada, "08-completo-v2-revisao-recusada", id, await rodar(reprovando, .completo, id, v2))

        bancada.roteiro.definir([
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(planoJSON)])], numero: 1),
            Turnos.texto("Plano registrado.", numero: 2),
            Turnos.texto("Sem revisão.", numero: 3),
        ])
        _ = try registrar(bancada, "09-completo-v2-revisao-sem-plano", id, await rodar(reprovando, .completo, id, v2))

        // a revisão com só as duas primeiras seções, onde o choque não aparece: a dívida cai, e a revisão fica
        let curto = EscritorJSON.escrever(try comSecoes(planoDasRegras, primeiras: 2), indentacao: nil)
        bancada.roteiro.definir([
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(planoJSON)])], numero: 1),
            Turnos.texto("Plano registrado.", numero: 2),
            Turnos.chamadas([("registrar_plano", ["plano_json": .texto(curto)])], numero: 3),
            Turnos.texto("Revisão registrada.", numero: 4),
        ])
        _ = try registrar(bancada, "09b-completo-v2-revisao-aceita", id, await rodar(reprovando, .completo, id, v2))

        // o clássico com a crítica que sempre reprova: a revisão aceita e a revisão com erro
        let reprovado = try comDropsEBreaks(planoDasRegras)
        var classico = opcoesDasRegras()
        classico.planejador = .gemini
        classico.revisar = true
        bancada.classico.definir(PlanejadorClassicoFalso(plano: reprovado, revisado: planoDasRegras))
        _ = try registrar(bancada, "10-completo-classico-revisao-aceita", id, await rodar(pipeline, .completo, id, classico))
        bancada.classico.definir(PlanejadorClassicoFalso(plano: reprovado, revisado: nil))
        _ = try registrar(bancada, "11-completo-classico-revisao-com-erro", id, await rodar(pipeline, .completo, id, classico))

        var invalido = opcoesDasRegras()
        invalido.planoManual = ["secoes": []]
        _ = try registrar(bancada, "12-renderizar-manual-invalido", id, await rodar(pipeline, .renderizar, id, invalido))

        // o JSONEncoder não fixa a ordem das chaves: o projeto.json volta com elas ordenadas
        let lido = try JSONSerialization.jsonObject(with: Data(contentsOf: bancada.repositorio.pasta(de: id).appendingPathComponent("projeto.json")))
        let ordenado = try JSONSerialization.data(withJSONObject: lido, options: [.prettyPrinted, .sortedKeys])
        try bancada.gravar("13-projeto.json", String(decoding: ordenado, as: UTF8.self))
    }
}
