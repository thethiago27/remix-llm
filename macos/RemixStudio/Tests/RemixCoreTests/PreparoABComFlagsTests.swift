import Foundation
import Synchronization
import Testing
@testable import RemixCore

// O A/B das flags (34.3 a 36.16 e 43.2): a mesma versão do plano renderizada sem flags na linha de base e com as flags na candidata. O job
// `prepararAB` confere as flags antes de renderizar, renderiza a candidata sempre de novo (as constantes das flags mudam a cada build), exige que
// as flags pedidas fiquem efetivas e recusa a sessão quando o trecho sai igual nos dois lados. Com flags, o render recebe os detalhes da análise,
// para as flags que os leem não ficarem de fora (Error Scenario 21).

private struct Ambiente {
    let raiz: URL
    let repositorio: RepositorioDeProjetosEmDisco
    let armazem: ArmazemAB
    let pipeline: Pipeline

    init(pesosDeSaturacao: Pipeline.FornecedorDosPesosDeSaturacao? = nil, pesosDeSaturacaoV3: Pipeline.FornecedorDosPesosDeSaturacao? = nil) {
        raiz = FileManager.default.temporaryDirectory.appendingPathComponent("preparo-ab-flags-\(UUID().uuidString)", isDirectory: true)
        repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        armazem = ArmazemAB(raiz: raiz.appendingPathComponent("AB", isDirectory: true))
        pipeline = Pipeline(motor: MotorNativo(threads: 4, cacheDeCompassosMB: 512), repositorio: repositorio,
                            caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true)), cofre: CofreDeChavesEmMemoria(),
                            pesos: GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao()),
                            armazemAB: armazem, pesosDeSaturacao: pesosDeSaturacao, pesosDeSaturacaoV3: pesosDeSaturacaoV3)
    }

    func rodar(_ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> ResultadoDoJob {
        let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
        let leitor = Task { for await _ in fluxo {} }
        defer { continuacao.finish() }
        let r = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
        continuacao.finish()
        await leitor.value
        return r
    }

    /// A música de teste com o plano das regras house (versão 1).
    func projetoComPlanoHouse() async throws -> Projeto.ID {
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await rodar(.musicaDeTeste, projeto.id)
        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.estilo = "house"
        _ = try await rodar(.planejar, projeto.id, opcoes)
        return projeto.id
    }

    func pedido(_ projeto: Projeto.ID, candidata flags: Set<FlagDoMotor.ID>) -> OpcoesDoJob {
        var opcoes = OpcoesDoJob()
        opcoes.pedidoAB = PedidoDeVersoesAB(tipo: .preferencia, semente: 11,
                                            musicas: [MusicaDeVersoesAB(projeto: projeto, rotulo: "Música de teste", linhaDeBase: 1, candidata: 1)],
                                            rotuloDaLinhaDeBase: "regras house", rotuloDaCandidata: "regras house", repeticoes: 2, controles: 1,
                                            flagsDaCandidata: flags)
        return opcoes
    }

    func limpar() { try? FileManager.default.removeItem(at: raiz) }
}

@Suite("Preparo do A/B das flags (Q2 a Q5)", .serialized)
struct PreparoABComFlagsTests {
    @Test("a mesma versão do plano, sem flags contra com a flag: a origem da candidata leva a flag, a linha de base é reaproveitada e a candidata é renderizada de novo a cada preparo")
    func candidataComFlag() async throws {
        let ambiente = Ambiente()
        defer { ambiente.limpar() }
        let projeto = try await ambiente.projetoComPlanoHouse()
        let opcoes = ambiente.pedido(projeto, candidata: ["F-BREQUE-COM-CAUDA"])

        let primeiro = try await ambiente.rodar(.prepararAB, projeto, opcoes)
        let sessao = try await ambiente.armazem.carregar(try #require(primeiro.sessaoAB))
        let base = sessao.estimulos[0], candidata = sessao.estimulos[1]
        #expect(base.origem == OrigemAB(flags: [], plano: "regras house"))
        #expect(candidata.origem == OrigemAB(flags: ["F-BREQUE-COM-CAUDA"], plano: "regras house"))
        #expect(candidata.origem.descricao == "F-BREQUE-COM-CAUDA, plano regras house")
        #expect(base.versaoDoPlano == 1 && candidata.versaoDoPlano == 1)
        #expect(sessao.comparacao.linhaDeBase == base.origem && sessao.comparacao.candidata == candidata.origem)
        #expect(abs(base.trecho.duracaoS - candidata.trecho.duracaoS) < 1e-9)

        let renders = try await ambiente.repositorio.carregar(projeto).renders
        #expect(renders.filter { $0.flagsEfetivas.isEmpty }.count == 1)
        #expect(renders.filter { $0.flagsEfetivas == ["F-BREQUE-COM-CAUDA"] }.count == 1)

        _ = try await ambiente.rodar(.prepararAB, projeto, opcoes)
        let depois = try await ambiente.repositorio.carregar(projeto).renders
        #expect(depois.filter { $0.flagsEfetivas.isEmpty }.count == 1, "a linha de base sem flags devia ser reaproveitada")
        #expect(depois.filter { $0.flagsEfetivas == ["F-BREQUE-COM-CAUDA"] }.count == 2, "a candidata com flags devia ser renderizada de novo")
    }

    @Test("uma flag que não muda o trecho (a F-CHOPS-LIMITE num plano house sem chops) recusa a sessão e diz em que músicas os trechos saem iguais")
    func trechoIgualRecusa() async throws {
        let ambiente = Ambiente()
        defer { ambiente.limpar() }
        let projeto = try await ambiente.projetoComPlanoHouse()
        await #expect(throws: ErroDePreparoAB.trechosIguais(musicas: ["Música de teste"])) {
            try await ambiente.rodar(.prepararAB, projeto, ambiente.pedido(projeto, candidata: ["F-CHOPS-LIMITE"]))
        }
        #expect(await ambiente.armazem.listar().isEmpty)
    }

    @Test("flag fora do catálogo e os dois lados iguais são recusados antes de qualquer render")
    func recusasAntesDoRender() async throws {
        let ambiente = Ambiente()
        defer { ambiente.limpar() }
        let projeto = try await ambiente.projetoComPlanoHouse()
        await #expect(throws: ErroDoMotor.entrada("Flag desconhecida: F-NAO-EXISTE.")) {
            try await ambiente.rodar(.prepararAB, projeto, ambiente.pedido(projeto, candidata: ["F-NAO-EXISTE"]))
        }
        await #expect(throws: ErroDePreparoAB.self) {
            try await ambiente.rodar(.prepararAB, projeto, ambiente.pedido(projeto, candidata: []))
        }
        #expect(try await ambiente.repositorio.carregar(projeto).renders.isEmpty)
    }

    @Test("v2 contra v3: se os pesos da v3 faltam, o lado B recuaria para a v2, e o preparo recusa com o aviso, que fica no render.json; com o pacote, a sessão sai com as duas origens")
    func ladoBRecuou() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("ab-v3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let v3 = Mutex<URL?>(nil)
        let ambiente = Ambiente(pesosDeSaturacao: { Referencias.versionada("saturacao-neural") }, pesosDeSaturacaoV3: { v3.withLock { $0 } })
        defer { ambiente.limpar() }
        let projeto = try await ambiente.projetoComPlanoHouse()
        var opcoes = ambiente.pedido(projeto, candidata: ["F-SAT-NEURAL", "F-SAT-NEURAL-V3"])
        opcoes.pedidoAB?.flagsDaLinhaDeBase = ["F-SAT-NEURAL"]

        let aviso = "Flag F-SAT-NEURAL-V3 ignorada: pesos sat-bnns-v3 não instalados."
        await #expect(throws: ErroDePreparoAB.flagsIgnoradas(musica: "Música de teste", avisos: [aviso])) {
            try await ambiente.rodar(.prepararAB, projeto, opcoes)
        }
        #expect(await ambiente.armazem.listar().isEmpty)
        let ultimo = try #require(try await ambiente.repositorio.carregar(projeto).renders.last)
        let json = ambiente.repositorio.pasta(de: projeto).appendingPathComponent(ultimo.pasta).appendingPathComponent("render.json")
        #expect(try LeitorJSON.ler(String(contentsOf: json, encoding: .utf8)).objeto?["avisos"] == .lista([.texto(aviso)]))

        let pacote = try PacoteDaSaturacaoV3.criar(em: pasta)
        v3.withLock { $0 = pacote }
        let sessao = try await ambiente.armazem.carregar(try #require(try await ambiente.rodar(.prepararAB, projeto, opcoes).sessaoAB))
        #expect(sessao.estimulos[0].origem == OrigemAB(flags: ["F-SAT-NEURAL"], plano: "regras house"))
        #expect(sessao.estimulos[1].origem == OrigemAB(flags: ["F-SAT-NEURAL", "F-SAT-NEURAL-V3"], plano: "regras house"))
    }

    @Test("com flags, o render do job recebe os detalhes da análise: as duas flags que os leem ficam efetivas, sem o aviso de que foram ignoradas")
    func flagsQueLeemOsDetalhes() async throws {
        let ambiente = Ambiente()
        defer { ambiente.limpar() }
        let projeto = try await ambiente.projetoComPlanoHouse()
        var opcoes = OpcoesDoJob()
        opcoes.flags = ["F-TOM-CONFIANCA", "F-AFINACAO-REFERENCIA"]
        let resultado = try await ambiente.rodar(.renderizar, projeto, opcoes)
        let render = try #require(resultado.render)
        #expect(Set(render.flagsEfetivas) == opcoes.flags, "efetivas: \(render.flagsEfetivas); avisos: \(resultado.avisos)")
        #expect(!resultado.avisos.contains { $0.contains("ignorada") }, "\(resultado.avisos)")
        #expect(render.arquivos.contains("arranjo.mid"))
    }
}
