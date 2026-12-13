import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.9 (design de 09/12/2026, Frente E3): `saturacao`, o primeiro campo do formato 2 na raiz do plano, que só a F-SAT-NEURAL honra:
// `perfil` calor, fita ou clube, `drive` de 0 a 1 e `buses` uma lista não vazia, sem repetição, de bateria, baixo e master; todos opcionais. O
// schema de obter_schema_plano só o mostra com a flag; no job, o pipeline manda ao motor a pasta dos modelos instalados.

/// O primeiro plano base do corpus da validação (2.8), com a análise dele.
private func base() throws -> (analise: Analise, plano: JSONValor) {
    let bases = try #require(LeitorJSON.ler(Referencias.texto("planejamento/validacao_bases.json")).objeto)
    let bloco = try #require(bases.pares.first)
    let plano = try #require(bloco.valor["planos"]?.objeto?.pares.first?.valor)
    return (try AnalisesDeReferencia.carregar(bloco.chave), plano)
}

/// O plano com `valor` em `saturacao`, na raiz.
private func comSaturacao(_ plano: JSONValor, _ valor: JSONValor) throws -> JSONValor {
    guard case .objeto(var objeto) = plano else { throw ErroDeModelo("plano sem objeto") }
    objeto["saturacao"] = valor
    return .objeto(objeto)
}

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo saturacao do formato 2, na raiz do plano (tarefa 47.9)")
struct SaturacaoDoPlanoTests {
    @Test("o catálogo do formato 2 tem a saturacao no nível da raiz, honrada pela F-SAT-NEURAL; grave, breque e groove seguem nas seções")
    func noCatalogo() throws {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb"])
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "saturacao" })
        #expect(campo.flag == "F-SAT-NEURAL" && campo.nivel == .raiz)
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .raiz }.map(\.nome) == ["saturacao", "master", "reverb"])
        #expect(CampoDoFormato2.catalogo.filter { $0.nivel == .secao }.map(\.nome) == ["grave", "breque", "groove", "bateria_pecas"])
    }

    @Test("valores válidos validam como o plano sem o campo, com e sem a flag: as três chaves nos limites, objeto vazio e nulos")
    func valoresValidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        #expect(semCampo.ok, "\(semCampo.erros)")
        let validos: [JSONValor] = [
            .nulo,
            objeto(("perfil", .texto("fita")), ("drive", .real(0.45)), ("buses", .textos(["bateria", "master"]))),
            objeto(("perfil", .texto("calor")), ("drive", .inteiro(0))), objeto(("perfil", .texto("clube")), ("drive", .inteiro(1))),
            objeto(("buses", .textos(["baixo"]))), objeto(("buses", .textos(["master", "baixo", "bateria"]))), objeto(),
            objeto(("perfil", .nulo), ("drive", .nulo), ("buses", .nulo), ("bypass_below_hz", .nulo)),
            objeto(("bypass_below_hz", .inteiro(0))),
            objeto(("bypass_below_hz", .real(120))),
            objeto(("bypass_below_hz", .inteiro(30))),
            objeto(("bypass_below_hz", .inteiro(250))),
        ]
        for valor in validos {
            #expect(validarPlano(try comSaturacao(plano, valor), analise: analise, stems: todos) == semCampo, "\(valor)")
            #expect(validarPlano(try comSaturacao(plano, valor), analise: analise, stems: todos, flags: ["F-SAT-NEURAL"]) == semCampo, "\(valor)")
        }
    }

    @Test("valores inválidos dão um erro a mais cada, com a mensagem do motor e sem o prefixo de seção")
    func valoresInvalidos() throws {
        let (analise, plano) = try base()
        let todos = try AnalisesDeReferencia.conjunto("todos")
        let semCampo = validarPlano(plano, analise: analise, stems: todos)
        let buses = "saturacao.buses deve ser uma lista não vazia, sem repetição, de bateria, baixo e master."
        let casos: [(JSONValor, String)] = [
            (.texto("fita"), "saturacao deve ser um objeto com 'perfil', 'drive', 'buses' e opcionalmente 'bypass_below_hz'."),
            (.lista([]), "saturacao deve ser um objeto com 'perfil', 'drive', 'buses' e opcionalmente 'bypass_below_hz'."),
            (objeto(("perfil", .texto("valvula"))), "saturacao.perfil deve ser um de calor, fita, clube."),
            (objeto(("perfil", .inteiro(1))), "saturacao.perfil deve ser um de calor, fita, clube."),
            (objeto(("drive", .real(1.2))), "saturacao.drive deve ser um número entre 0 e 1."),
            (objeto(("drive", .real(-0.1))), "saturacao.drive deve ser um número entre 0 e 1."),
            (objeto(("drive", .booleano(true))), "saturacao.drive deve ser um número entre 0 e 1."),
            (objeto(("drive", .texto("0.3"))), "saturacao.drive deve ser um número entre 0 e 1."),
            (objeto(("buses", .lista([]))), buses), (objeto(("buses", .textos(["bateria", "bateria"]))), buses),
            (objeto(("buses", .textos(["vocal"]))), buses), (objeto(("buses", .texto("master"))), buses),
            (objeto(("buses", .lista([.inteiro(1)]))), buses),
            (objeto(("bypass_below_hz", .real(20))), "saturacao.bypass_below_hz deve ser 0 ou um número entre 30 e 250."),
            (objeto(("bypass_below_hz", .real(300))), "saturacao.bypass_below_hz deve ser 0 ou um número entre 30 e 250."),
            (objeto(("bypass_below_hz", .booleano(true))), "saturacao.bypass_below_hz deve ser 0 ou um número entre 30 e 250."),
            (objeto(("cor", .texto("quente"))), "saturacao só aceita 'perfil', 'drive', 'buses' e 'bypass_below_hz' (recebi 'cor')."),
        ]
        for (valor, mensagem) in casos {
            let r = validarPlano(try comSaturacao(plano, valor), analise: analise, stems: todos)
            #expect(r.erros == semCampo.erros + [mensagem], "\(valor): \(r.erros)")
            #expect(r.avisos == semCampo.avisos, "\(valor)")
        }
        // na seção, `saturacao` não é campo do formato 2: fica ignorada, como qualquer chave desconhecida
        guard case .objeto(var o) = plano, case .lista(var secoes)? = o["secoes"], case .objeto(var secao) = secoes[0] else {
            throw ErroDeModelo("plano sem seções")
        }
        secao["saturacao"] = .texto("qualquer coisa")
        secoes[0] = .objeto(secao)
        o["secoes"] = .lista(secoes)
        #expect(validarPlano(.objeto(o), analise: analise, stems: todos) == semCampo)
    }

    @Test("o leitor guarda a saturacao da raiz e o escritor a grava no fim, com \"formato\": 2 na frente; ida e volta iguais; nula é como ausente")
    func leitorEEscritor() throws {
        let (_, plano) = try base()
        let valor = objeto(("perfil", .texto("clube")), ("drive", .real(0.6)))
        let lido = try Plano(json: try comSaturacao(plano, valor))
        #expect(lido.camposDaRaiz["saturacao"] == valor && lido.secoes.allSatisfy { $0.camposDoFormato2["saturacao"] == nil })
        let escrito = lido.paraDict()
        #expect(escrito.objeto?.chaves.first == "formato" && escrito.objeto?.chaves.last == "saturacao")
        #expect(try Plano(json: escrito) == lido)
        let semCampo = try Plano(json: plano)
        #expect(try Plano(json: try comSaturacao(plano, .nulo)) == semCampo)
        #expect(semCampo.paraDict()["saturacao"] == nil)
    }

    @Test("o schema de obter_schema_plano: sem a flag, sem a saturacao; com ela, a saturacao nas propriedades da raiz, com os limites e o padrão na descrição")
    func schema() throws {
        let (analise, _) = try base()
        func valor(_ schema: JSONValor, _ caminho: [String]) -> JSONValor? {
            caminho.reduce(Optional(schema)) { atual, chave in if case .objeto(let o)? = atual { o[chave] } else { nil } }
        }
        let sem = SchemaDoFormato2.para(analise, stems: nil, flags: [])
        let com = SchemaDoFormato2.para(analise, stems: nil, flags: ["F-SAT-NEURAL"])
        #expect(valor(sem, ["properties", "saturacao"]) == nil)
        let saturacao = try #require(valor(com, ["properties", "saturacao"]))
        #expect(valor(saturacao, ["properties", "perfil", "enum"]) == .textos(["calor", "fita", "clube"]))
        #expect(valor(saturacao, ["properties", "drive", "maximum"]) == .inteiro(1))
        #expect(valor(saturacao, ["properties", "buses", "items", "enum"]) == .textos(["bateria", "baixo", "master"]))
        #expect(valor(saturacao, ["properties", "buses", "uniqueItems"]) == .booleano(true))
        #expect(valor(saturacao, ["additionalProperties"]) == .booleano(false))
        if case .texto(let d)? = valor(saturacao, ["description"]) {
            #expect(d.contains("F-SAT-NEURAL") && d.contains("0.35") && d.contains("fita"))
        } else {
            Issue.record("a saturacao sem descrição")
        }
        #expect(valor(com, ["properties", "secoes", "items", "properties", "saturacao"]) == nil)
        func semONo(_ s: JSONValor) -> JSONValor {
            guard case .objeto(var props)? = valor(s, ["properties"]) else { return s }
            props["saturacao"] = nil
            return s.atualizando(["properties"]) { _ in .objeto(props) }
        }
        #expect(semONo(com) == sem)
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
