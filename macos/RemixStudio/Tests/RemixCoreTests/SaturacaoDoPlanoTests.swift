import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.9 (design de 09/12/2026, Frente E3): `saturacao`, o primeiro campo do formato 2 na raiz do plano, que só a F-SAT-NEURAL honra:
// `perfil` calor, fita ou clube, `drive` de 0 a 1 e `buses` uma lista não vazia, sem repetição, de bateria, baixo e master; todos opcionais. O
// schema de obter_schema_plano só o mostra com a flag; no job, o pipeline manda ao motor a pasta dos modelos instalados.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo saturacao do formato 2, na raiz do plano (tarefa 47.9)")
struct SaturacaoDoPlanoTests {
    @Test("o catálogo do formato 2 tem a saturacao no nível da raiz, honrada pela F-SAT-NEURAL; breque segue nas seções")
    func noCatalogo() throws {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["breque", "saturacao", "master", "bateria_pecas", "reverb", "loops", "batidas", "volumes"])
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "saturacao" })
        #expect(campo.flag == "F-SAT-NEURAL" && campo.nivel == .raiz)
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .raiz }.map(\.nome) == ["saturacao", "master", "reverb"])
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .secao }.map(\.nome) == ["breque", "bateria_pecas", "loops", "batidas", "volumes"])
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

// MARK: - A versão dos pesos, resolvida uma vez por job (tarefa C4 do plano da WaveNet v3, 26/12/2026)

/// Quantas vezes o pipeline pediu os pesos.
private final class Pedidos: @unchecked Sendable {
    private let trava = NSLock()
    private var n = 0
    func anotar() { trava.withLock { n += 1 } }
    var total: Int { trava.withLock { n } }
}

/// Uma pasta temporária com o pacote v3 sintético (o modelo com estado dos testes, com os metadados do exportador) e a pasta dos modelos do app.
private struct BancadaDaV3 {
    let raiz: URL
    var modelos: URL { raiz.appendingPathComponent("Modelos", isDirectory: true) }

    init() throws {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("sat-v3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
    }

    func apagar() { try? FileManager.default.removeItem(at: raiz) }

    /// `perfis`: a pasta de cada modelo e os metadados dele (`pesos`, `variante`, `perfil`); sem metadados, o modelo fica como o de um pacote v2.
    func pacote(_ perfis: [String: [String: String]?] = Self.completo) throws -> URL {
        let pasta = raiz.appendingPathComponent("pacote-\(UUID().uuidString)/sat-bnns-v3", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        for (perfil, metadados) in perfis {
            let modelo = pasta.appendingPathComponent("\(perfil).mlmodelc", isDirectory: true)
            try FileManager.default.copyItem(at: Referencias.versionada("saturacao-neural-v2/stateful-v2.mlmodelc"), to: modelo)
            guard let metadados else { continue }
            let url = modelo.appendingPathComponent("metadata.json")
            var lista = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
            lista[0]["userDefinedMetadata"] = metadados
            try JSONSerialization.data(withJSONObject: lista).write(to: url)
        }
        return pasta
    }

    static func metadados(_ perfil: String, variante: String = "longa") -> [String: String] {
        ["pesos": "sat-bnns-v3", "variante": variante, "perfil": perfil]
    }
    static let completo: [String: [String: String]?] = ["calor": metadados("calor"), "fita": metadados("fita"), "clube": metadados("clube")]

    /// Zipa o pacote e o instala na pasta dos modelos, como o download faria; devolve o descritor dele.
    func instalar(_ pacote: URL) async throws -> PesoDoModelo {
        let zip = raiz.appendingPathComponent("\(UUID().uuidString).zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", pacote.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        let bytes = try Data(contentsOf: zip)
        let descritor = PesoDoModelo(arquivo: "sat-bnns-v3.mlmodelc.zip", tamanho: Int64(bytes.count),
                                     sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
                                     base: URL(string: "https://sem-rede.teste/")!, pastaDoModelo: "sat-bnns-v3")
        _ = try await GerenciadorDePesos(peso: descritor, pasta: modelos, sessao: RedeDesligada.sessao()).usarArquivoLocal(zip)
        return descritor
    }

    /// Um pipeline com a v3 do descritor e, no fluxo de sempre, `legado`.
    func pipeline(v3 descritor: PesoDoModelo?, legado: URL?, pedidos: Pedidos = Pedidos()) -> Pipeline {
        let modelos = self.modelos
        return Pipeline(motor: MotorNativo(threads: 4, cacheDeCompassosMB: 256),
                        repositorio: RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true)),
                        caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true)), cofre: CofreDeChavesEmMemoria(),
                        pesos: GerenciadorDePesos(pasta: modelos, sessao: RedeDesligada.sessao()), pesosDeSaturacao: { legado },
                        pesosDeSaturacaoV3: { pedidos.anotar(); return try await ModelosOpcionais.saturacaoV3Instalada(descritor: descritor, pasta: modelos) })
    }
}

@Suite("A versão dos pesos de saturação, resolvida por job (C4)", .serialized)
struct SaturacaoNeuralNoPipelineTestsV3 {
    private let v2 = URL(fileURLWithPath: "/modelos/sat-bnns-v2", isDirectory: true)
    private let asDuas: Set<FlagDoMotor.ID> = ["F-SAT-NEURAL", "F-SAT-NEURAL-V3", "F-PALETA-2"]

    @Test("sem a flag v3, o job nem pergunta pela v3, mesmo instalada: o padrão segue o sat-bnns-v2")
    func v3NuncaEntraSemFlag() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let descritor = try await bancada.instalar(bancada.pacote()), pedidos = Pedidos()
        let pipeline = bancada.pipeline(v3: descritor, legado: v2, pedidos: pedidos)
        let resolucao = try await pipeline.pesosDeSaturacaoDoJob(["F-SAT-NEURAL"], log: nil)
        #expect(resolucao.pasta == v2 && resolucao.identificador == "sat-bnns-v2")
        #expect(resolucao.flagsEfetivas == ["F-SAT-NEURAL"] && resolucao.avisos.isEmpty)
        // a v3 sozinha também não pede pesos: ela depende da F-SAT-NEURAL
        #expect(try await pipeline.pesosDeSaturacaoDoJob(["F-SAT-NEURAL-V3"], log: nil).pasta == nil)
        #expect(pedidos.total == 0)
    }

    @Test("com as duas flags e o pacote conferido, o job usa a v3", arguments: ["base", "longa"])
    func v3Conferida(variante: String) async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let perfis = ["calor", "fita", "clube"].reduce(into: [String: [String: String]?]()) { $0[$1] = BancadaDaV3.metadados($1, variante: variante) }
        let descritor = try await bancada.instalar(bancada.pacote(perfis))
        let resolucao = try await bancada.pipeline(v3: descritor, legado: v2).pesosDeSaturacaoDoJob(asDuas, log: nil)
        #expect(resolucao.pasta?.lastPathComponent == "sat-bnns-v3" && resolucao.identificador == "sat-bnns-v3")
        #expect(resolucao.flagsEfetivas == asDuas && resolucao.avisos.isEmpty)
    }

    /// A v3 cai com o motivo no aviso, a flag dela sai, as outras ficam e o job segue com a v2.
    private func exigirQueda(_ bancada: BancadaDaV3, _ descritor: PesoDoModelo?, _ motivo: String) async throws {
        let anotacoes = Anotacoes()
        let resolucao = try await bancada.pipeline(v3: descritor, legado: v2).pesosDeSaturacaoDoJob(asDuas) { anotacoes.anotar(.log($0)) }
        #expect(resolucao.pasta == v2 && resolucao.identificador == "sat-bnns-v2")
        #expect(resolucao.flagsEfetivas == ["F-SAT-NEURAL", "F-PALETA-2"])
        #expect(resolucao.avisos == ["Flag F-SAT-NEURAL-V3 ignorada: \(motivo)."])
        #expect(anotacoes.logs == ["Saturação v3 indisponível (\(motivo)): o job segue com a sat-bnns-v2."])
    }

    @Test("falta o perfil clube: a v3 inteira fica de fora, sem misturar perfis de duas versões")
    func faltaPerfilClube() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let descritor = try await bancada.instalar(bancada.pacote(["calor": BancadaDaV3.metadados("calor"), "fita": BancadaDaV3.metadados("fita")]))
        try await exigirQueda(bancada, descritor, "o pacote sat-bnns-v3 não tem o perfil clube")
    }

    @Test("pesos de outra versão, de outro perfil ou de outra variante dentro do pacote: a v3 fica de fora")
    func pesosTrocados() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        var perfis = BancadaDaV3.completo
        perfis["fita"] = .some(nil)
        try await exigirQueda(bancada, try await bancada.instalar(bancada.pacote(perfis)), "o modelo fita não é da sat-bnns-v3")
        perfis["fita"] = BancadaDaV3.metadados("calor")
        try await exigirQueda(bancada, try await bancada.instalar(bancada.pacote(perfis)), "o modelo fita não é da sat-bnns-v3")
        perfis["fita"] = BancadaDaV3.metadados("fita", variante: "base")
        try await exigirQueda(bancada, try await bancada.instalar(bancada.pacote(perfis)), "o pacote sat-bnns-v3 mistura as variantes base e longa")
    }

    @Test("o zip adulterado depois de instalado: a v3 fica de fora, sem baixar outro")
    func arquivoAdulterado() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let descritor = try await bancada.instalar(bancada.pacote())
        let zip = bancada.modelos.appendingPathComponent(descritor.arquivo)
        var bytes = try Data(contentsOf: zip)
        bytes[bytes.count / 2] ^= 0xFF
        try bytes.write(to: zip)
        try await exigirQueda(bancada, descritor, "o sat-bnns-v3.mlmodelc.zip instalado não confere (SHA-256)")
    }

    @Test("sem a v3 instalada ou publicada, o job segue com o que houver no fluxo de sempre: a v2 ou a v1")
    func legadoDisponivel() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        try await exigirQueda(bancada, nil, "pesos sat-bnns-v3 não instalados")
        let v1 = URL(fileURLWithPath: "/modelos/sat-bnns-v1", isDirectory: true)
        let resolucao = try await bancada.pipeline(v3: nil, legado: v1).pesosDeSaturacaoDoJob(asDuas, log: nil)
        #expect(resolucao.pasta == v1 && resolucao.identificador == "sat-bnns-v1")
    }

    @Test("sem pesos nenhuns: a v3 cai com o aviso dela, e a F-SAT-NEURAL vai ao motor, que a desliga com o de sempre")
    func semPesos() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let anotacoes = Anotacoes()
        let resolucao = try await bancada.pipeline(v3: nil, legado: nil).pesosDeSaturacaoDoJob(asDuas) { anotacoes.anotar(.log($0)) }
        #expect(resolucao.pasta == nil && resolucao.identificador == nil)
        #expect(resolucao.flagsEfetivas == ["F-SAT-NEURAL", "F-PALETA-2"])
        #expect(resolucao.avisos == ["Flag F-SAT-NEURAL-V3 ignorada: pesos sat-bnns-v3 não instalados."])
        #expect(anotacoes.logs == ["Saturação v3 indisponível (pesos sat-bnns-v3 não instalados): o job segue sem ela.",
                                   "Modelos de saturação neural não instalados: a F-SAT-NEURAL fica de fora."])
    }

    /// Um job do planejador v2 (um plano das regras, por um roteiro) até o render, com os pesos de `pasta`. `aoPlanejar` roda depois do preparo
    /// das ferramentas e antes da primeira prévia.
    private func jobDoV2(_ bancada: BancadaDaV3, pesos pasta: URL, pedidos: Pedidos, anotacoes: Anotacoes,
                         aoPlanejar: @escaping @Sendable () throws -> Void = {}) async throws -> (resultado: ResultadoDoJob, renderJSON: ObjetoJSON) {
        let repositorio = RepositorioDeProjetosEmDisco(raiz: bancada.raiz.appendingPathComponent("Projetos", isDirectory: true))
        let roteiro = RoteiroDeTurnos(), chave = "chave-da-saturacao"
        let transporte = TransporteRoteirizado { _, _ in roteiro.proximo() }
        let pipeline = Pipeline(
            motor: MotorNativo(threads: 4, cacheDeCompassosMB: 256), repositorio: repositorio,
            caches: GerenciadorDeCaches(raiz: bancada.raiz.appendingPathComponent("Caches", isDirectory: true)),
            cofre: CofreDeChavesEmMemoria(chaveInicial: chave), pesos: GerenciadorDePesos(pasta: bancada.modelos, sessao: RedeDesligada.sessao()),
            fabricaDoTranscritor: { TranscritorFalso(disponivel: false) },
            fabricaDoGeminiV2: { opcoes, ferramentas, log, progresso in
                try aoPlanejar()
                return try PlanejadorGeminiV2(modelo: opcoes.modelo, nivel: opcoes.nivel, transporte: transporte,
                                              cofre: CofreDeChavesEmMemoria(chaveInicial: chave), guardarNoServidor: opcoes.guardarNoServidor,
                                              orcamento: opcoes.orcamentoV2, ferramentas: ferramentas, aoRegistrarLog: log, aoProgredir: progresso)
            },
            pesosDeSaturacao: { pedidos.anotar(); return pasta })
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await executar(pipeline, .musicaDeTeste, projeto.id)
        let analisado = try await executar(pipeline, .analisar, projeto.id)
        let plano = try PlanejadorPorRegras(bpmAlvo: 124, estilo: "house").planejar(try #require(analisado.analise), stems: try #require(analisado.stems))
        let texto = JSONValor.texto(EscritorJSON.escrever(plano, indentacao: nil))
        roteiro.definir([Turnos.chamadas([("registrar_plano", ["plano_json": texto])], numero: 1),
                         Turnos.chamadas([("previa_secoes", ["plano_json": texto, "secoes": "1"])], numero: 2), Turnos.texto("Pronto.", numero: 3)])
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .geminiV2
        opcoes.flags = ["F-SAT-NEURAL"]
        opcoes.exportarMIDI = false
        opcoes.verificar = false
        let resultado = try await executar(pipeline, .completo, projeto.id, opcoes, anotacoes: anotacoes)
        #expect(resultado.sessaoV2?.consumo.previas == 1, "o roteiro não fez a prévia")
        let render = repositorio.pasta(de: projeto.id).appendingPathComponent(try #require(resultado.render).pasta, isDirectory: true)
        let json = try LeitorJSON.ler(String(contentsOf: render.appendingPathComponent("render.json"), encoding: .utf8))
        return (resultado, try #require(json.objeto))
    }

    @Test("a prévia e o render do mesmo job usam a mesma resolução: os pesos são pedidos uma vez só, e a troca deles no meio do job vira aviso no log, no resultado e no render.json")
    func mesmaVersaAteORender() async throws {
        let bancada = try BancadaDaV3()
        defer { bancada.apagar() }
        let pasta = try bancada.pacote(), pedidos = Pedidos(), anotacoes = Anotacoes()
        let (resultado, json) = try await jobDoV2(bancada, pesos: pasta, pedidos: pedidos, anotacoes: anotacoes) {
            let mil = pasta.appendingPathComponent("clube.mlmodelc/model.mil")
            try (String(contentsOf: mil, encoding: .utf8) + "\n").write(to: mil, atomically: true, encoding: .utf8)
        }
        #expect(pedidos.total == 1, "o job pediu os pesos \(pedidos.total) vezes")
        #expect(json["flags_efetivas"] == ["F-SAT-NEURAL"])
        let aviso = "Os pesos de saturação mudaram durante o job: a prévia e o render podem ter usado versões diferentes."
        #expect(resultado.avisos.contains(aviso) && anotacoes.logs.contains("Aviso: \(aviso)"))
        #expect(json["avisos"]?.lista?.contains(.texto(aviso)) == true, "\(json["avisos"] as Any)")
    }

    @Test("os avisos a mais entram no render.json sem mexer no resto dele, e sem nenhum o texto do motor fica intacto")
    func avisosNoRenderJSON() throws {
        let render = ResultadoDoRender(
            master: try AudioNativo.construir(canais: 1, amostras: 1, taxa: 44100) { _, buffer in buffer[0] = 0 }, buses: [:], nomesDosBuses: [],
            fimMusical: 1, lufsAlvo: -9, marcos: [], metricas: nil, json: #"{"lufs_alvo": -9.0, "avisos": ["do motor"], "flags_efetivas": []}"#,
            metricasV2: nil, masterEstudio: nil, flagsEfetivas: [], avisos: ["do motor"], procedenciaDosSons: [:])
        #expect(render.comAvisos([]).json == render.json)
        let com = render.comAvisos(["da v3"])
        #expect(com.avisos == ["do motor", "da v3"])
        let json = try #require(try LeitorJSON.ler(com.json).objeto)
        #expect(json["avisos"] == ["do motor", "da v3"] && json["lufs_alvo"] == .real(-9) && json["flags_efetivas"] == [])
        #expect(json.pares.map { $0.0 } == ["lufs_alvo", "avisos", "flags_efetivas"])
    }
}

/// Os turnos do roteiro do v2, em ordem.
private final class RoteiroDeTurnos: @unchecked Sendable {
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
