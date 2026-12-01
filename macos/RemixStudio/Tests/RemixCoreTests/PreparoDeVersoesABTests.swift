import Foundation
import Testing
@testable import RemixCore

// Tarefa 31.2: o preparo do A/B como job (`AcaoDoJob.prepararAB`), só com versões de plano sem flags (o perfil v1 saiu na R9). O job renderiza pelo `MotorNativo`, um por vez, as
// versões que faltam, e entrega a `PreparoAB` os trechos do mesmo papel (o último build e o começo do drop, ou o break) com a mesma duração nos dois lados.

private func plano(bpm: Double, _ secoes: [(String, Int)]) -> Plano {
    Plano(bpm: bpm, secoes: secoes.map { SecaoDoPlano(nome: $0.0, compassos: $0.1) })
}

private func compasso(_ bpm: Double) -> Double { 240 / bpm }

@Suite("Trechos de um A/B entre versões de plano (tarefa 31.2)")
struct TrechosDeVersoesABTests {
    @Test("o mesmo plano dá o mesmo trecho nos dois lados: o último build (2 compassos) e o começo do drop (8), contados da primeira seção drop")
    func mesmoPlano() throws {
        let p = plano(bpm: 124, [("intro", 8), ("build_1", 4), ("drop_1", 16), ("breque", 4), ("drop_2", 16)])
        let (base, candidata) = try TrechosDeVersoesAB.calcular(linhaDeBase: p, candidata: p, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(base == candidata)
        let inicioDoDrop = 12 * compasso(124)
        #expect(abs(base.inicioS - (inicioDoDrop - 2 * compasso(124))) < 1e-9)
        #expect(abs(base.duracaoS - 10 * compasso(124)) < 1e-9)
    }

    @Test("com planos de BPM diferentes os dois trechos têm a mesma duração, cada um contado do drop do próprio plano")
    func bpmsDiferentes() throws {
        let a = plano(bpm: 124, [("intro", 8), ("build_1", 4), ("drop_1", 16)])
        let b = plano(bpm: 128, [("intro", 4), ("build_1", 8), ("drop_1", 16)])
        let (base, candidata) = try TrechosDeVersoesAB.calcular(linhaDeBase: a, candidata: b, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(abs(base.duracaoS - candidata.duracaoS) < 1e-9)
        #expect(abs(base.duracaoS - (2 * compasso(128) + 8 * compasso(128))) < 1e-9, "o mais curto dos dois: \(base.duracaoS)")
        #expect(abs(base.fimS - (12 * compasso(124) + 8 * compasso(128))) < 1e-9, "o drop do plano A começa no compasso 12 dele")
        #expect(abs(candidata.fimS - (12 * compasso(128) + 8 * compasso(128))) < 1e-9)
    }

    @Test("um build mais curto que o pedido, ou um drop mais curto, encurta os dois lados")
    func secoesCurtas() throws {
        let a = plano(bpm: 120, [("intro", 8), ("build_1", 1), ("drop_1", 4)])
        let b = plano(bpm: 120, [("intro", 8), ("build_1", 4), ("drop_1", 16)])
        let (base, candidata) = try TrechosDeVersoesAB.calcular(linhaDeBase: a, candidata: b, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(abs(base.duracaoS - 5 * compasso(120)) < 1e-9 && abs(candidata.duracaoS - 5 * compasso(120)) < 1e-9)
    }

    @Test("sem drop nos dois planos o trecho é o break; sem drop nem break o pedido é recusado; com drop num lado e break no outro o papel é o break")
    func papeis() throws {
        let comBreak = plano(bpm: 124, [("intro", 8), ("breque_1", 4), ("final", 8)])
        let (base, candidata) = try TrechosDeVersoesAB.calcular(linhaDeBase: comBreak, candidata: comBreak, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(base == candidata)
        #expect(abs(base.inicioS - (8 - 2) * compasso(124)) < 1e-9 && abs(base.duracaoS - (2 + 4) * compasso(124)) < 1e-9, "\(base)")

        let semNada = plano(bpm: 124, [("intro", 8), ("verso", 8)])
        #expect(throws: ErroDePreparoAB.self) { try TrechosDeVersoesAB.calcular(linhaDeBase: semNada, candidata: comBreak, compassosDoBuild: 2, compassosDoDrop: 8) }
        #expect(throws: ErroDePreparoAB.self) { try TrechosDeVersoesAB.calcular(linhaDeBase: comBreak, candidata: semNada, compassosDoBuild: 2, compassosDoDrop: 8) }

        let comDrop = plano(bpm: 124, [("intro", 8), ("drop_1", 8), ("breque_1", 4)])
        // o break do plano com drop começa no compasso 16, e o do outro no 8; os dois trechos têm 2 compassos de build e 4 do break
        let (misto, outro) = try TrechosDeVersoesAB.calcular(linhaDeBase: comDrop, candidata: comBreak, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(abs(misto.inicioS - 14 * compasso(124)) < 1e-9 && abs(outro.inicioS - 6 * compasso(124)) < 1e-9, "\(misto) \(outro)")
        #expect(abs(misto.duracaoS - 6 * compasso(124)) < 1e-9 && abs(outro.duracaoS - 6 * compasso(124)) < 1e-9)
    }

    @Test("a primeira seção não conta como drop: um plano que começa no drop usa o próximo")
    func primeiraSecao() throws {
        let p = plano(bpm: 124, [("drop_0", 8), ("verso", 4), ("drop_1", 8)])
        let (base, _) = try TrechosDeVersoesAB.calcular(linhaDeBase: p, candidata: p, compassosDoBuild: 2, compassosDoDrop: 8)
        #expect(abs(base.inicioS - (12 - 2) * compasso(124)) < 1e-9, "\(base)")
    }
}

@Suite("Preparo do A/B como job (tarefa 31.2)", .serialized)
struct PreparoDeVersoesABJobTests {
    @Test("o job renderiza só as versões de plano que faltam, sem flags, e grava uma sessão com trechos do mesmo papel e a mesma duração; rodar de novo não renderiza de novo")
    func renderizaOQueFalta() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("preparo-ab-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let armazem = ArmazemAB(raiz: raiz.appendingPathComponent("AB", isDirectory: true))
        let pipeline = Pipeline(motor: MotorNativo(threads: 4, cacheDeCompassosMB: 512), repositorio: repositorio,
                                caches: GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true)), cofre: CofreDeChavesEmMemoria(),
                                pesos: GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao()),
                                armazemAB: armazem)
        func rodar(_ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> ResultadoDoJob {
            let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
            let leitor = Task { for await _ in fluxo {} }
            defer { continuacao.finish() }
            let r = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
            continuacao.finish()
            await leitor.value
            return r
        }
        let projeto = try await repositorio.criar(nome: "Música de teste")
        _ = try await rodar(.musicaDeTeste, projeto.id)
        for estilo in ["house", "garage"] {
            var opcoes = OpcoesDoJob()
            opcoes.planejador = .regras
            opcoes.estilo = estilo
            _ = try await rodar(.planejar, projeto.id, opcoes)
        }
        #expect(try await repositorio.carregar(projeto.id).versoesDoPlano.map(\.numero) == [1, 2])

        var opcoes = OpcoesDoJob()
        opcoes.pedidoAB = PedidoDeVersoesAB(tipo: .preferencia, semente: 7,
                                            musicas: [MusicaDeVersoesAB(projeto: projeto.id, rotulo: "Música de teste", linhaDeBase: 1, candidata: 2)],
                                            rotuloDaLinhaDeBase: "regras house", rotuloDaCandidata: "regras garage", repeticoes: 2, controles: 1)
        let primeiro = try await rodar(.prepararAB, projeto.id, opcoes)
        let id = try #require(primeiro.sessaoAB)
        let sessao = try await armazem.carregar(id)
        #expect(sessao.tipo == .preferencia && sessao.semente == 7 && sessao.estimulos.count == 2)
        let base = sessao.estimulos[0], candidata = sessao.estimulos[1]
        #expect(base.origem == OrigemAB(flags: [], plano: "regras house") && candidata.origem == OrigemAB(flags: [], plano: "regras garage"))
        #expect(base.origem.descricao == "sem flags, plano regras house")
        #expect(base.versaoDoPlano == 1 && candidata.versaoDoPlano == 2)
        #expect(abs(base.trecho.duracaoS - candidata.trecho.duracaoS) < 1e-9 && base.trecho.duracaoS >= PreparoAB.duracaoMinimaS)
        #expect(abs(base.lufsIgualado - candidata.lufsIgualado) <= PreparoAB.toleranciaLU)
        #expect(sessao.estimulos.allSatisfy { $0.ganhoDB <= 0 })

        let depois = try await repositorio.carregar(projeto.id)
        #expect(depois.renders.map(\.versaoDoPlano).sorted() == [1, 2] && depois.renders.allSatisfy { $0.perfil == "v2" && $0.flagsEfetivas.isEmpty && $0.secoes.isEmpty })

        let segundo = try await rodar(.prepararAB, projeto.id, opcoes)
        #expect(segundo.sessaoAB != nil && segundo.sessaoAB != id)
        #expect(try await repositorio.carregar(projeto.id).renders == depois.renders, "a segunda rodada renderizou de novo uma versão que já tinha render sem flags")
        #expect(await armazem.listar().count == 2)
    }
}
