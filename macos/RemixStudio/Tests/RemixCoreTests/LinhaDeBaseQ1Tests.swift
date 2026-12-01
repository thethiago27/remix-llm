import Foundation
import Testing
@testable import RemixCore

// Tarefas 31.3 e 31.4 (R5b): os 4 projetos da linha de base no armazém REAL do app (`~/Library/Application Support/RemixStudio/Projetos/`), os stems e a análise
// nativos de "Danceteria" e "I'm your girl right", os planos pelas regras (house a 124 BPM e um segundo preset), os renders v1 com "v2" e as sessões A/B novas.
// Escreve dados do usuário, então só roda com `REMIX_Q1_PARTE2=1`, um passo por vez (`--filter LinhaDeBaseQ1Tests/passo2Separar`), nunca na suíte normal.
// Cada passo pode rodar de novo sem duplicar nada: o passo 6 reaproveita a sessão que já atende o pedido (`sessaoExistente`, B2 da revisão do fecho da R5).
// Não toca nos projetos que já existiam nem nas sessões A/B que já existiam; não usa o Keychain nem a rede
// (os pesos são os que o app já tem em `Modelos/`, e sem eles o passo reprova em vez de baixar).

private let ligada = ProcessInfo.processInfo.environment["REMIX_Q1_PARTE2"] == "1"

enum LinhaDeBase {
    struct Musica {
        let pasta: String  // `.stems/referencias/<pasta>/` e a chave da música nos testes de referência
        let rotulo: String
        let arquivo: String  // o MP3, em `qualidade/entradas-2026-11-30/mp3/`
        let temJob: Bool  // tem plano e render do Python em `.stems/gui/jobs/`
        let chaveDeCacheDosStems: String?
    }

    static let musicas = [
        Musica(pasta: "guess", rotulo: "Guess", arquivo: "Guess_featuring_billie_eilish_-_Charli_XCX.mp3", temJob: true,
               chaveDeCacheDosStems: "Guess_featuring_billie_eilish_-_Charli_XCX_5cda6c05"),
        Musica(pasta: "hot-sexy", rotulo: "Hot & Sexy", arquivo: "Hot___Sexy_-_Zara_Larsson.mp3", temJob: true,
               chaveDeCacheDosStems: "Hot___Sexy_-_Zara_Larsson_47fb2952"),
        Musica(pasta: "danceteria", rotulo: "Danceteria", arquivo: "Danceteria_-_Madonna.mp3", temJob: false, chaveDeCacheDosStems: nil),
        Musica(pasta: "im-your-girl-right", rotulo: "I'm your girl right", arquivo: "I_m_your_girl_right_-_Tove_Lo.mp3", temJob: false, chaveDeCacheDosStems: nil),
    ]

    static let repositorioDoGit = Referencias.repositorio
    static let stemsDoPython = repositorioDoGit.appendingPathComponent(".stems", isDirectory: true)
    static let entradas = Referencias.locais.appendingPathComponent("qualidade/entradas-2026-11-30", isDirectory: true)
    static let semSirene = Referencias.locais.appendingPathComponent("qualidade/sem-sirene-2026-11-29", isDirectory: true)
    static let saida = repositorioDoGit.appendingPathComponent(".build/tmp/r5b", isDirectory: true)

    /// Os dois presets das regras da linha de base: o padrão (house) e o segundo, para o par da preferência (B5 da revisão).
    static let estiloDaBase = "house", estiloDoPar = "big_room", bpm = 124.0

    static func etiquetaDasRegras(_ estilo: String, semSirene: Bool) -> String { "regras \(estilo) \(Int(bpm)) BPM" + (semSirene ? " (sem sirene)" : "") }
    static let etiquetaDoPythonSemSirene = "python (sem sirene)"

    static func mp3(_ m: Musica) -> URL { entradas.appendingPathComponent("mp3/\(m.arquivo)") }

    /// Os stems do Python e a análise do Python não entram aqui: o app usa os nativos.
    static let repositorio = RepositorioDeProjetosEmDisco()
    static let caches = GerenciadorDeCaches()
    static let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
    static let armazemAB = ArmazemAB()
    static var pipeline: Pipeline {
        Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: GerenciadorDePesos(), armazemAB: armazemAB)
    }

    @discardableResult
    static func rodar(_ acao: AcaoDoJob, _ projeto: UUID, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> ResultadoDoJob {
        let (fluxo, continuacao) = AsyncStream<EventoDoJob>.makeStream()
        let leitor = Task {
            for await e in fluxo {
                if case .etapa(let texto, _) = e { print("Q1P2 \(acao.rawValue): \(texto)") }
            }
        }
        defer { continuacao.finish() }
        let r = try await pipeline.executar(acao, projeto: projeto, opcoes: opcoes, eventos: continuacao)
        continuacao.finish()
        await leitor.value
        return r
    }

    static func projeto(de m: Musica) async throws -> Projeto {
        let chave = try chaveDaMusica(mp3(m))
        return try #require(try await repositorio.listar().first { $0.musica?.chave == chave }, "\(m.rotulo): o projeto ainda não existe (rode o passo1Importar)")
    }

    static func versao(_ p: Projeto, _ etiqueta: String) -> Int? { p.versoesDoPlano.last { $0.planejador == etiqueta }?.numero }

    static func salvarResumo(_ nome: String, _ objeto: Any) throws {
        try FileManager.default.createDirectory(at: saida, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: objeto, options: [.prettyPrinted, .sortedKeys]).write(to: saida.appendingPathComponent(nome))
    }

    static func planoSemSirene(_ plano: JSONValor) -> JSONValor {
        plano.atualizando(["secoes"]) { secoes in
            guard case .lista(let lista) = secoes else { return secoes }
            return .lista(lista.map { secao in
                secao.atualizando(["fx"]) { fx in
                    guard case .lista(let efeitos) = fx else { return fx }
                    return .lista(efeitos.filter { $0 != .texto("sirene") })
                }
            })
        }
    }

    /// A cópia do plano do Python sem sirene, conferida pelo SHA-256 do manifesto de `qualidade/sem-sirene-2026-11-29/`.
    static func planoDoPythonSemSirene(_ m: Musica) throws -> JSONValor {
        let manifesto = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: semSirene.appendingPathComponent("manifesto.json"))) as? [String: Any])
        let relativo = "\(m.pasta)/plano_sem_sirene.json"
        let esperado = try #require(((manifesto["arquivos"] as? [String: [String: Any]])?[relativo])?["sha256"] as? String)
        let url = semSirene.appendingPathComponent(relativo)
        try #require(GerenciadorDePesos.sha256(de: url) == esperado, "\(relativo): o SHA-256 não é o do manifesto")
        return try LeitorJSON.ler(String(contentsOf: url, encoding: .utf8))
    }
}

@Suite("Q1, parte 2 (REMIX_Q1_PARTE2=1): linha de base no armazém do app", .serialized, .enabled(if: ligada))
struct LinhaDeBaseQ1Tests {
    typealias L = LinhaDeBase

    @Test("passo 1 (31.3): importa os jobs de 27/11 e cria os 4 projetos sem tocar nos que já existem")
    func passo1Importar() async throws {
        let antes = try await L.repositorio.listar()
        let analisar: ImportacaoPython.Analisador = { projeto in
            let r = try await L.rodar(.analisar, projeto.id)
            return (try #require(r.analise), try #require(r.stems))
        }
        let importacao = ImportacaoPython(stemsDoPython: L.stemsDoPython, repositorio: L.repositorio, caches: L.caches, analisar: analisar,
                                          compararTrecho: { _, _ in 0 })
        let r = try await importacao.importar()
        print("Q1P2 importação: projetos criados \(r.projetosCriados), jobs \(r.jobsImportados), stems copiados \(r.stemsCopiados), pulados \(r.pulados.map { "\($0.item): \($0.motivo)" })")
        #expect(r.pendentes.isEmpty, "jobs sem música: \(r.pendentes)")
        var criados: [String: String] = [:]
        for m in L.musicas {
            let p = try await L.projeto(de: m)
            criados[m.rotulo] = p.id.uuidString
            if m.temJob { #expect(p.renders.contains { $0.perfil == "python" && $0.rotulo == "Python (linha de base)" }, "\(m.rotulo): sem o render do Python") }
            #expect(!antes.contains { $0.id == p.id && $0.musica?.chave != p.musica?.chave })
        }
        try L.salvarResumo("projetos-criados.json", ["criados_agora": r.projetosCriados.map(\.uuidString), "projetos_da_linha_de_base": criados,
                                                      "ja_existiam": antes.map(\.id.uuidString)])
    }

    @Test("passo 2 (31.3): separa e analisa Danceteria e I'm your girl right com o motor nativo e os pesos locais, sem baixar nada")
    func passo2Separar() async throws {
        let pesos = GerenciadorDePesos()
        try #require(await pesos.situacao() == .verificado, "os pesos do app não estão verificados em \(pesos.caminho.path): o passo não baixa nada")
        for m in L.musicas where !m.temJob {
            let p = try await L.projeto(de: m)
            var opcoes = OpcoesDoJob()
            opcoes.permitirDownloadDosPesos = false
            let inicio = Date()
            let separado = try await L.rodar(.separar, p.id, opcoes)
            print("Q1P2 \(m.rotulo): separou em \(Int(Date().timeIntervalSince(inicio))) s, stems \(separado.stems?.sorted() ?? [])")
            let analisado = try await L.rodar(.analisar, p.id, opcoes)
            let analise = try #require(analisado.analise)
            print("Q1P2 \(m.rotulo): análise nativa \(analise.bpm) BPM, \(analise.secoes.count) seções, \(analise.iniciosCompasso.count) compassos, tom \(analise.tonalidade.nome), \(analise.duracao) s")
        }
    }

    @Test("passo 3 (31.3): os planos pelas regras (house a 124 BPM e big_room), o plano do Python sem sirene em Guess e Hot & Sexy, e a cópia sem sirene de tudo que tem sirene")
    func passo3Planos() async throws {
        var resumo: [String: Any] = [:]
        for m in L.musicas {
            var p = try await L.projeto(de: m)
            let analisado = try await L.rodar(.analisar, p.id)
            let analise = try #require(analisado.analise), stems = try #require(analisado.stems)
            var linha: [String: Any] = [:]
            if m.temJob {
                let etiqueta = L.etiquetaDoPythonSemSirene
                if L.versao(p, etiqueta) == nil {
                    let dados = try L.planoDoPythonSemSirene(m)
                    let validacao = validarPlano(dados, analise: analise, stems: stems)
                    #expect(validacao.ok, "\(m.rotulo): o plano sem sirene não passa na análise nativa: \(validacao.erros)")
                    _ = try await L.repositorio.salvarVersaoDoPlano(dados, origem: .importado, planejador: etiqueta, transporte: nil, modelo: nil, skills: [], em: p.id)
                    p = try await L.repositorio.carregar(p.id)
                }
                linha["python_sem_sirene"] = L.versao(p, etiqueta)
            }
            for estilo in [L.estiloDaBase, L.estiloDoPar] {
                let comSirene = L.etiquetaDasRegras(estilo, semSirene: false), semSirene = L.etiquetaDasRegras(estilo, semSirene: true)
                if L.versao(p, comSirene) == nil {
                    let dados = try PlanejadorPorRegras(bpmAlvo: L.bpm, estilo: estilo).planejar(analise, stems: stems)
                    let validacao = validarPlano(dados, analise: analise, stems: stems)
                    #expect(validacao.ok, "\(m.rotulo) \(estilo): \(validacao.erros)")
                    _ = try await L.repositorio.salvarVersaoDoPlano(dados, origem: .regras, planejador: comSirene, transporte: nil, modelo: nil, skills: [], em: p.id)
                    p = try await L.repositorio.carregar(p.id)
                }
                let numero = try #require(L.versao(p, comSirene))
                let dados = try await L.repositorio.carregarPlano(versao: numero, em: p.id)
                let tem = try Plano(json: dados).secoes.contains { $0.fx.contains(.sirene) }
                linha["\(estilo)_versao"] = numero
                linha["\(estilo)_tem_sirene"] = tem
                if tem, L.versao(p, semSirene) == nil {
                    _ = try await L.repositorio.salvarVersaoDoPlano(L.planoSemSirene(dados), origem: .edicao, planejador: semSirene, transporte: nil, modelo: nil, skills: [],
                                                                     em: p.id)
                    p = try await L.repositorio.carregar(p.id)
                }
                linha["\(estilo)_versao_para_escuta"] = tem ? L.versao(p, semSirene) : numero
            }
            resumo[m.rotulo] = linha
            print("Q1P2 planos \(m.rotulo): \(linha)")
        }
        try L.salvarResumo("planos-da-linha-de-base.json", resumo)
    }

    @Test("passo 4 (31.3): o render v1 de cada música com \"v2\", do plano que vai à escuta (sem sirene)")
    func passo4Renders() async throws {
        var resumo: [String: Any] = [:]
        for m in L.musicas {
            let p = try await L.projeto(de: m)
            let etiqueta = m.temJob ? L.etiquetaDoPythonSemSirene : L.versaoDeEscuta(p, estilo: L.estiloDaBase)
            let numero = try #require(L.versao(p, etiqueta), "\(m.rotulo): sem a versão '\(etiqueta)' (rode o passo3Planos)")
            let jaTem = p.renders.contains { $0.versaoDoPlano == numero && $0.perfil == "v2" && $0.flagsEfetivas.isEmpty && $0.secoes.isEmpty && $0.arquivos.contains("metricas-v2.json") }
            if !jaTem {
                var opcoes = OpcoesDoJob()
                opcoes.versaoDoPlano = numero
                let inicio = Date()
                let r = try await L.rodar(.renderizar, p.id, opcoes)
                print("Q1P2 \(m.rotulo): render v1 do plano \(numero) em \(Int(Date().timeIntervalSince(inicio))) s, \(r.render?.pasta ?? "?")")
            }
            let depois = try await L.repositorio.carregar(p.id)
            let render = try #require(depois.renders.last { $0.versaoDoPlano == numero && $0.perfil == "v2" && $0.flagsEfetivas.isEmpty && $0.arquivos.contains("metricas-v2.json") })
            resumo[m.rotulo] = ["projeto": p.id.uuidString, "versao_do_plano": numero, "etiqueta": etiqueta, "render": render.pasta, "job": render.job]
        }
        try L.salvarResumo("renders-da-linha-de-base.json", resumo)
    }

    @Test("passo 5 (30.6): os detalhes da análise dos 4 renders e a cópia do metricas-v2.json deles para qualidade/linha-de-base-v1-2026-11-30/, com SHA-256")
    func passo5Exportar() async throws {
        let bruto = try JSONSerialization.jsonObject(with: Data(contentsOf: L.saida.appendingPathComponent("renders-da-linha-de-base.json")))
        let renders = try #require(bruto as? [String: [String: Any]])
        let destino = Referencias.locais.appendingPathComponent("qualidade/linha-de-base-v1-2026-11-30", isDirectory: true)
        var arquivos: [String: [String: Any]] = [:]
        for m in L.musicas {
            let p = try await L.projeto(de: m)
            let info = try #require(renders[m.rotulo], "\(m.rotulo): sem render no resumo (rode o passo4Renders)")
            let relativo = try #require(info["render"] as? String)
            let pastaDoRender = try L.repositorio.resolverCaminho(relativo, campo: "renders.pasta", em: p.id)
            let pasta = destino.appendingPathComponent(m.pasta, isDirectory: true)
            try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
            let metricas = pasta.appendingPathComponent("metricas-v2.json")
            if !FileManager.default.fileExists(atPath: metricas.path) { try FileManager.default.copyItem(at: pastaDoRender.appendingPathComponent("metricas-v2.json"), to: metricas) }

            let analisado = try await L.rodar(.analisar, p.id)
            let analise = try #require(analisado.analise)
            let dados = try #require(p.musica)
            let musica = try L.repositorio.resolverCaminho(dados.arquivo, campo: "musica.arquivo", em: p.id)
            let stems = try #require(L.caches.buscarStems(chave: dados.chave, pastaDoProjeto: L.repositorio.pasta(de: p.id)))
            func wav(_ nome: String) -> URL { stems.pasta.appendingPathComponent("\(nome).wav") }
            let cache = CacheDeDetalhes(caches: L.caches)
            let r = try await cache.detalharComCache(motor: L.motor, mix: musica, vocal: wav("vocals"), base: wav("bass"), harmonia: wav("other"), bateria: wav("drums"), analise: analise)
            let detalhes = pasta.appendingPathComponent("detalhes.json")
            if !FileManager.default.fileExists(atPath: detalhes.path) { try Data(r.detalhes.texto.utf8).write(to: detalhes) }
            for nome in ["metricas-v2.json", "detalhes.json"] {
                let url = pasta.appendingPathComponent(nome)
                let hash = try #require(GerenciadorDePesos.sha256(de: url))
                let bytes = try #require(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
                arquivos["\(m.pasta)/\(nome)"] = ["sha256": hash, "bytes": bytes,
                                                   "job": info["job"] as? String ?? "", "projeto": p.id.uuidString]
            }
            print("Q1P2 \(m.rotulo): detalhes \(r.doCache ? "do cache" : "calculados"), \(r.detalhes.blocos.count) blocos")
        }
        let manifesto: [String: Any] = [
            "descricao": "Os metricas-v2.json dos 4 renders v1 da linha de base (o plano que vai à escuta, sem sirene) e os detalhes da análise nativa de cada música: a distribuição de onde saem os limiares dos portões suaves (tarefa 30.6).",
            "copiado_em": "2026-11-30", "origem": "~/Library/Application Support/RemixStudio/Projetos/<projeto>/renders/<job>/metricas-v2.json e detalhes/ do cache",
            "gerado_por": "Tests/RemixCoreTests/LinhaDeBaseQ1Tests.swift (passo4Renders e passo5, R5b)", "arquivos": arquivos]
        try JSONSerialization.data(withJSONObject: manifesto, options: [.prettyPrinted, .sortedKeys]).write(to: destino.appendingPathComponent("manifesto.json"))
    }

    @Test("passo 6 (31.4): a sessão de preferência da proposta do par (regras house contra regras big_room, nas 4 músicas, sem sirene) pelo job prepararAB")
    func passo6SessaoDePreferencia() async throws {
        var musicas: [MusicaDeVersoesAB] = []
        var primeiro: UUID?
        for m in L.musicas {
            let p = try await L.projeto(de: m)
            primeiro = primeiro ?? p.id
            let base = try #require(L.versao(p, L.versaoDeEscuta(p, estilo: L.estiloDaBase)), "\(m.rotulo): sem o plano house (rode o passo3Planos)")
            let candidata = try #require(L.versao(p, L.versaoDeEscuta(p, estilo: L.estiloDoPar)), "\(m.rotulo): sem o plano \(L.estiloDoPar)")
            musicas.append(MusicaDeVersoesAB(projeto: p.id, rotulo: m.rotulo, linhaDeBase: base, candidata: candidata))
        }
        let pedido = PedidoDeVersoesAB(tipo: .preferencia, semente: 20_261_130, musicas: musicas, rotuloDaLinhaDeBase: "regras \(L.estiloDaBase) \(Int(L.bpm)) BPM",
                                       rotuloDaCandidata: "regras \(L.estiloDoPar) \(Int(L.bpm)) BPM", repeticoes: 3, controles: 2)
        // B2: rodar de novo reaproveita a sessão que já atende o pedido (a 3313CB83 da R5b), só lendo, em vez de preparar outra
        if let existente = await L.sessaoExistente(pedido, em: L.armazemAB) {
            #expect(existente.estimulos.count == 8 && existente.ensaios.count == 4 * 3 + 2)
            print("Q1P2 sessão de preferência \(existente.id.uuidString) já existe para este pedido: o passo não prepara outra")
            try L.salvarResumo("sessoes-novas.json", ["preferencia_house_contra_big_room": existente.id.uuidString, "musicas": L.musicas.map(\.rotulo),
                                                       "reaproveitada": true])
            return
        }
        var opcoes = OpcoesDoJob()
        opcoes.pedidoAB = pedido
        let antes = Set(await L.armazemAB.listar().map(\.id))
        let r = try await L.rodar(.prepararAB, try #require(primeiro), opcoes)
        let id = try #require(r.sessaoAB)
        #expect(!antes.contains(id))
        let sessao = try await L.armazemAB.carregar(id)
        #expect(sessao.tipo == .preferencia && sessao.estimulos.count == 8 && sessao.ensaios.count == 4 * 3 + 2)
        print("Q1P2 sessão de preferência \(id.uuidString): \(sessao.estimulos.count) estímulos, \(sessao.ensaios.count) ensaios, não revelada: \(!sessao.revelada)")
        for e in sessao.estimulos { print("Q1P2   \(e.id) \(e.musica) plano \(e.versaoDoPlano) \(e.origem.descricao) trecho \(e.trecho.inicioS)-\(e.trecho.fimS) s, LUFS \(e.lufs) -> \(e.lufsIgualado)") }
        try L.salvarResumo("sessoes-novas.json", ["preferencia_house_contra_big_room": id.uuidString, "musicas": L.musicas.map(\.rotulo)])
    }
}

extension LinhaDeBase {
    /// A versão com que se escuta o plano das regras de um preset: a cópia sem sirene se o plano tinha sirene, senão o próprio plano.
    static func versaoDeEscuta(_ p: Projeto, estilo: String) -> String {
        versao(p, etiquetaDasRegras(estilo, semSirene: true)) != nil ? etiquetaDasRegras(estilo, semSirene: true) : etiquetaDasRegras(estilo, semSirene: false)
    }

    /// A sessão do armazém que já atende o pedido do passo 6 (B2 da revisão do fecho da R5): o mesmo tipo, a mesma semente, os mesmos rótulos dos dois
    /// lados e, em cada música, as mesmas versões de plano. Com ela, rodar o passo 6 de novo não prepara outra sessão.
    static func sessaoExistente(_ pedido: PedidoDeVersoesAB, em armazem: ArmazemAB) async -> SessaoAB? {
        struct Lado: Hashable { let musica: String, versao: Int, origem: OrigemAB }
        let comparacao = ComparacaoAB(linhaDeBase: OrigemAB(perfil: "v1", plano: pedido.rotuloDaLinhaDeBase),
                                      candidata: OrigemAB(perfil: "v1", plano: pedido.rotuloDaCandidata))
        let esperados = Set(pedido.musicas.flatMap { m in
            [Lado(musica: m.rotulo, versao: m.linhaDeBase, origem: comparacao.linhaDeBase), Lado(musica: m.rotulo, versao: m.candidata, origem: comparacao.candidata)]
        })
        return await armazem.listar().first { s in
            s.tipo == pedido.tipo && s.semente == pedido.semente && s.comparacao == comparacao
                && Set(s.estimulos.map { Lado(musica: $0.musica, versao: $0.versaoDoPlano, origem: $0.origem) }) == esperados
        }
    }
}

// B2 da revisão do fecho da R5: o passo 6 roda no armazém real, só com REMIX_Q1_PARTE2=1. A busca da sessão que já existe roda aqui, num armazém
// temporário, na suíte normal.
@Suite("Q1, parte 2: o passo 6 reaproveita a sessão de preferência que já existe (B2)")
struct SessaoExistenteDoPasso6Tests {
    static func pedido(semente: UInt64 = 20_261_130, candidataDeGuess: Int = 4, rotuloDaCandidata: String = "regras big_room 124 BPM",
                       tipo: TipoDeSessaoAB = .preferencia) -> PedidoDeVersoesAB {
        PedidoDeVersoesAB(tipo: tipo, semente: semente,
                          musicas: [MusicaDeVersoesAB(projeto: UUID(), rotulo: "Guess", linhaDeBase: 3, candidata: candidataDeGuess),
                                    MusicaDeVersoesAB(projeto: UUID(), rotulo: "Danceteria", linhaDeBase: 1, candidata: 2)],
                          rotuloDaLinhaDeBase: "regras house 124 BPM", rotuloDaCandidata: rotuloDaCandidata)
    }

    /// A sessão como o `prepararAB` a grava (o formato da 3313CB83): um estímulo por lado em cada música, com o rótulo do plano na origem v1.
    static func sessao(_ pedido: PedidoDeVersoesAB) -> SessaoAB {
        let base = OrigemAB(perfil: "v1", plano: pedido.rotuloDaLinhaDeBase), candidata = OrigemAB(perfil: "v1", plano: pedido.rotuloDaCandidata)
        var estimulos: [EstimuloAB] = []
        for m in pedido.musicas {
            for (versao, origem) in [(m.linhaDeBase, base), (m.candidata, candidata)] {
                let id = "e\(estimulos.count + 1)"
                estimulos.append(EstimuloAB(id: id, musica: m.rotulo, versaoDoPlano: versao, origem: origem, trecho: TrechoAB(inicioS: 0, fimS: 16),
                                            lufs: -9, ganhoDB: 0, lufsIgualado: -9, arquivo: "estimulos/\(id).wav"))
            }
        }
        return SessaoAB(id: UUID(), tipo: pedido.tipo, semente: pedido.semente, criadaEm: Date(timeIntervalSince1970: 1_800_000_000),
                        comparacao: ComparacaoAB(linhaDeBase: base, candidata: candidata), estimulos: estimulos, ensaios: [])
    }

    @Test("acha a sessão com o mesmo tipo, semente, rótulos e versões de plano; outra semente, versão, rótulo ou tipo não serve")
    func achaSoAMesma() async throws {
        let raiz = FileManager.default.temporaryDirectory.appending(path: "passo6-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let armazem = ArmazemAB(raiz: raiz)
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(), em: armazem) == nil, "armazém vazio")
        let gravada = Self.sessao(Self.pedido())
        try await armazem.salvar(gravada)
        try await armazem.salvar(Self.sessao(Self.pedido(semente: 7)))
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(), em: armazem)?.id == gravada.id)
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(semente: 8), em: armazem) == nil)
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(candidataDeGuess: 5), em: armazem) == nil)
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(rotuloDaCandidata: "regras funk 124 BPM"), em: armazem) == nil)
        #expect(await LinhaDeBase.sessaoExistente(Self.pedido(tipo: .abx), em: armazem) == nil)
    }
}
