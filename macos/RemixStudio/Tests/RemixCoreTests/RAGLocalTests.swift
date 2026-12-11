import Foundation
import NaturalLanguage
import SQLite3
import Testing
@testable import RemixCore

// Testes do núcleo RAG on-device (`RAGLocal`: SQLite3 + FTS5 BM25 + vetores vDSP 128d + ranking híbrido explicável).

@Suite("RAG On-Device (SQLite3 + FTS5 + vDSP)")
struct RAGLocalTests {
    @Test("indexação do bundle real (Skills + Evidências + Exemplos + Limiares + Flags) com persistência em disco e cache hit por SHA-256")
    func indexacaoEPersistenciaEmDisco() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("remix-rag-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let bancoURL = pasta.appendingPathComponent("retriever.db")

        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let flags = try MotorNativo.catalogoDeFlags()

        // 1ª inicialização: indexa tudo e persiste no SQLite em disco
        let rag1 = try ServicoRAGLocal(bancoURL: bancoURL, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        let stats1 = try await rag1.inicializar(catalogo: catalogo, limiares: limiares, flags: flags)
        #expect(!stats1.carregadoDoCache)
        #expect(stats1.dimensaoVetor == 128)
        #expect(stats1.totalTrechos > 80, "esperava >80 trechos no corpus real, obteve \(stats1.totalTrechos)")
        #expect(FileManager.default.fileExists(atPath: bancoURL.path))
        print("RAG ON-DEVICE: \(stats1.totalTrechos) trechos indexados (dim=\(stats1.dimensaoVetor), hash=\(stats1.hashDoCorpus.prefix(12)))")

        // 2ª inicialização sobre o mesmo arquivo: deve carregar do cache SQLite sem reindexar
        let rag2 = try ServicoRAGLocal(bancoURL: bancoURL, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        let stats2 = try await rag2.inicializar(catalogo: catalogo, limiares: limiares, flags: flags)
        #expect(stats2.carregadoDoCache)
        #expect(stats2.totalTrechos == stats1.totalTrechos)
        #expect(stats2.hashDoCorpus == stats1.hashDoCorpus)

        // Mutação no corpus (sem flags) invalida o hash e reindexa atomicamente
        let stats3 = try await rag2.inicializar(catalogo: catalogo, limiares: limiares, flags: [])
        #expect(!stats3.carregadoDoCache)
        #expect(stats3.totalTrechos == stats1.totalTrechos - flags.count)
    }

    @Test("consultas reais de produção em pt-BR recuperam as skills, limiares e flags corretos com pontuação híbrida explicável")
    func consultasDeProducaoReais() async throws {
        let rag = try ServicoRAGLocal(bancoURL: nil, codificador: CodificadorHibridoLocal(usarNaturalLanguage: true))
        let flags = try MotorNativo.catalogoDeFlags()
        _ = try await rag.inicializarDoBundle(flags: flags)

        // 1. Grave embolado / 808 e kick
        let rGrave = try await rag.buscar("como evitar 808 embolado brigando com o kick no grave", limite: 5)
        #expect(!rGrave.isEmpty)
        #expect(rGrave.prefix(3).contains { $0.trecho.fonte == "grave-808-e-kick" || $0.trecho.id.contains("GRAVE") },
                "top 3 para grave não trouxe grave-808-e-kick: \(rGrave.map(\.trecho.id))")
        #expect(rGrave[0].pontuacao.pontuacaoFinal >= rGrave.last!.pontuacao.pontuacaoFinal)
        #expect(rGrave[0].pontuacao.cossenoVetorial > 0 && rGrave[0].pontuacao.bm25Normalizado > 0)

        // 2. Voz mascarada / espaço da voz
        let rVoz = try await rag.buscar("voz sumindo mascarada pela harmonia na faixa de presença", limite: 5)
        #expect(rVoz.prefix(3).contains { $0.trecho.fonte == "espaco-da-voz" },
                "top 3 para voz não trouxe espaco-da-voz: \(rVoz.map(\.trecho.id))")

        // 3. Frases de 8 compassos e forma
        let rForma = try await rag.buscar("frases de 8 compassos estrutura de seções", limite: 5)
        #expect(rForma.prefix(3).contains { $0.trecho.fonte == "forma-e-fraseado" },
                "top 3 para forma não trouxe forma-e-fraseado: \(rForma.map(\.trecho.id))")

        // 4. Busca exata por ID de limiar
        let rLimiar = try await rag.buscar("L-FRASE-COMPASSOS", limite: 3)
        #expect(rLimiar.first?.trecho.id == "limiar:L-FRASE-COMPASSOS",
                "esperado limiar:L-FRASE-COMPASSOS em 1º, veio: \(rLimiar.map(\.trecho.id))")

        // 5. Busca exata por ID de flag nova (F-MASTER-ESTUDIO)
        let rFlag = try await rag.buscar("F-MASTER-ESTUDIO", limite: 3)
        #expect(rFlag.first?.trecho.id == "flag:F-MASTER-ESTUDIO",
                "esperado flag:F-MASTER-ESTUDIO em 1º, veio: \(rFlag.map(\.trecho.id))")
    }

    @Test("pré-filtragem por tipo, fonte e tags obrigatórias e formatação de contexto com limite de caracteres")
    func filtrosEFormatacaoDeContexto() async throws {
        let rag = try ServicoRAGLocal(bancoURL: nil, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        _ = try await rag.inicializarDoBundle(flags: try MotorNativo.catalogoDeFlags())

        // Apenas exemplos ruins
        let ruins = try await rag.buscar("drop grave funk house", limite: 5,
                                         filtro: FiltroRAG(tipos: [.exemplo], tagsObrigatorias: ["exemplo_ruim"]))
        #expect(!ruins.isEmpty)
        #expect(ruins.allSatisfy { $0.trecho.tipo == .exemplo && $0.trecho.tags.contains("exemplo_ruim") })

        // Apenas limiares
        let limiares = try await rag.buscar("limiter redução dB loudness", limite: 5,
                                            filtro: FiltroRAG(tipos: [.limiar]))
        #expect(!limiares.isEmpty)
        #expect(limiares.allSatisfy { $0.trecho.tipo == .limiar })

        // Apenas fonte específica
        let funk = try await rag.buscar("bpm batida grave", limite: 5,
                                        filtro: FiltroRAG(fontes: ["funk-de-baile"]))
        #expect(!funk.isEmpty)
        #expect(funk.allSatisfy { $0.trecho.fonte == "funk-de-baile" })

        // Formatação respeita teto de caracteres e inclui citações
        let contexto = ServicoRAGLocal.formatarContexto(funk, maxCaracteres: 600)
        #expect(!contexto.isEmpty && contexto.count <= 602)
        #expect(contexto.contains("[funk-de-baile#"))
    }

    @Test("latência de busca on-device no corpus completo permanece bem abaixo de 100 ms e lida limpo com consulta vazia ou caracteres especiais FTS5")
    func latenciaESegurancaFTS5() async throws {
        let rag = try ServicoRAGLocal(bancoURL: nil, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        _ = try await rag.inicializarDoBundle(flags: try MotorNativo.catalogoDeFlags())

        // Consulta vazia -> lista vazia
        #expect(try await rag.buscar("   ").isEmpty)

        // Caracteres reservados do SQLite FTS5 (`"`, `*`, `AND`, `NEAR/`, `(`, `)`) não podem causar erro SQL
        let especial = try await rag.buscar("\"808\" AND (kick* OR sub:grave) NEAR/3 -drop!", limite: 3)
        #expect(!especial.isEmpty)

        let inicio = ContinuousClock.now
        for _ in 0..<20 {
            _ = try await rag.buscar("sidechain kick grave vocal presença loudness drop", limite: 5)
        }
        let duracao = inicio.duration(to: .now)
        let msTotal = Double(duracao.components.seconds) * 1000.0 + Double(duracao.components.attoseconds) / 1e15
        let msPorBusca = msTotal / 20.0
        print("RAG ON-DEVICE latência média: \(String(format: "%.2f", msPorBusca)) ms/consulta")
        #expect(msPorBusca < 100.0, "busca RAG local levou \(msPorBusca) ms (> 100 ms)")
    }

    @Test("ferramenta buscar_conhecimento em FerramentasV2: declara só com RAG ativo, filtra tipo/limite, não gasta orçamento de skills e registra auditoria")
    func ferramentaBuscarConhecimento() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let analise = try PlanosDeLint.analise()
        let contexto = try BancadaDeFerramentas.contexto(flags: ["F-SAT-NEURAL", "F-MASTER-ESTUDIO"])

        // Sem RAG: buscar_conhecimento não aparece e chamada é recusada
        let semRAG = FerramentasV2(skills: catalogo)
        #expect(!semRAG.declaracoes(flags: [], analise: analise).map(\.nome).contains("buscar_conhecimento"))
        var sessaoSem = SessaoDeFerramentas(ferramentas: semRAG, contexto: contexto)
        let recusadaSem = try await sessaoSem.chamar("buscar_conhecimento", ["consulta": "drop"])
        #expect(!recusadaSem.aceita)

        // Com RAG: aparece nas declarações, executa busca híbrida e respeita filtros/limites
        let rag = try ServicoRAGLocal(bancoURL: nil, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        _ = try await rag.inicializarDoBundle(flags: try MotorNativo.catalogoDeFlags())
        let comRAG = FerramentasV2(skills: catalogo, bloquearLeituraDuplicada: true, rag: rag)
        #expect(comRAG.declaracoes(flags: [], analise: analise).map(\.nome).contains("buscar_conhecimento"))

        var sessao = SessaoDeFerramentas(ferramentas: comRAG, contexto: contexto)
        let ok = try await sessao.chamar("buscar_conhecimento", ["consulta": "F-MASTER-ESTUDIO true peak", "tipo": "flag", "limite": 2])
        #expect(ok.aceita, "\(ok.texto)")
        let json = try BancadaDeFerramentas.json(ok.texto)
        let lista = try #require(json["resultados"]?.lista)
        #expect(!lista.isEmpty && lista.count <= 2)
        #expect(lista.allSatisfy { $0["tipo"] == "flag" })
        #expect(lista.contains { $0["citacao"]?.texto?.contains("F-MASTER-ESTUDIO") == true })

        // Não consome orçamento de skills, conta na auditoria e bloqueia leitura duplicada idêntica
        #expect(sessao.consumo.skills == 0 && sessao.consumo.execucoesDeFerramenta == 1)
        #expect(sessao.estado.conteudoCarregado.entradas.contains { $0.tipo == .conhecimento && $0.detalhe == "flag" })
        let duplicada = try await sessao.chamar("buscar_conhecimento", ["consulta": "F-MASTER-ESTUDIO true peak", "tipo": "flag", "limite": 2])
        #expect(!duplicada.aceita && duplicada.texto.contains("leitura idêntica"))

        // Argumentos inválidos devolvem recusa limpa
        let invalido1 = try await sessao.chamar("buscar_conhecimento", ["consulta": "   "])
        let invalido2 = try await sessao.chamar("buscar_conhecimento", ["consulta": "drop", "tipo": "inexistente"])
        let invalido3 = try await sessao.chamar("buscar_conhecimento", ["consulta": "drop", "limite": 20])
        #expect(!invalido1.aceita && !invalido2.aceita && !invalido3.aceita)
    }

    @Test("injeção automática de contexto RAG e chamada MCP de buscar_conhecimento no PlanejadorClaudeCode e no PlanejadorGeminiV2")
    func injecaoDeContextoNoClaudeEGemini() async throws {
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let analise = try PlanosDeLint.analise()
        let rag = try ServicoRAGLocal(bancoURL: nil, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        _ = try await rag.inicializar(catalogo: catalogo, limiares: limiares, flags: try MotorNativo.catalogoDeFlags())

        // 1) Claude Code simulado recebe contexto RAG injetado no sistema + 8 ferramentas MCP e chama buscar_conhecimento
        let ferramentas = FerramentasV2(motor: MotorSimulado(), skills: catalogo, audioExperimental: false, rag: rag)
        let sim = ClaudeCodeSimulado(passos: [
            .chamadas([("buscar_conhecimento", ["consulta": "saturação clube BNNS", "limite": 2]), BancadaDoClaude.registrar]),
            .chamadas([BancadaDoClaude.verificar]),
        ])
        let claude = PlanejadorClaudeCode(modelo: .sonnet, esforco: .high, ferramentas: ferramentas,
                                          executavel: URL(fileURLWithPath: "/simulado/claude"), executor: sim,
                                          ambiente: ["PATH": "/usr/bin:/bin"])
        let rClaude = try await claude.planejarV2(analise, detalhes: nil, pedido: "rave experimental com saturação clube e chops",
                                                  stems: BancadaDoClaude.stems, flags: ["F-SAT-NEURAL", "F-MASTER-ESTUDIO"], limiares: limiares)
        #expect(rClaude.motivoDaParada == MotivoDaParadaV2.verificado)
        #expect(sim.registro.ferramentas.count == 8 && sim.registro.ferramentas.contains("buscar_conhecimento"))
        #expect(sim.registro.sistema.contains("## Conhecimento recuperado automaticamente (RAG local)"))
        #expect(sim.registro.sistema.contains("buscar_conhecimento(consulta, tipo?, limite?)"))
        let linhasClaude = rClaude.jsonl.split(separator: "\n").compactMap { try? LeitorJSON.ler(String($0)) }
        let chamouRAG = linhasClaude.contains { linha in
            linha["tipo"] == .texto("ferramenta") && linha["nome"] == .texto("buscar_conhecimento") && linha["aceita"] == .booleano(true)
        }
        #expect(chamouRAG)

        // 2) Gemini v2 também recebe contexto RAG injetado e a ferramenta buscar_conhecimento
        let roteiro = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("buscar_conhecimento", ["consulta": "breque com cauda", "limite": 2]), ("registrar_plano", ["plano_json": BancadaDoV2.base])], numero: 1),
            Turnos.chamadas([("verificar_plano", [:])], numero: 2),
        ])
        let gemini = try PlanejadorGeminiV2(transporte: roteiro, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-teste"), ferramentas: ferramentas)
        let rGemini = try await gemini.planejarV2(analise, detalhes: nil, pedido: "house com breque com cauda",
                                                  stems: BancadaDoClaude.stems, flags: ["F-BREQUE-COM-CAUDA"], limiares: limiares)
        #expect(rGemini.motivoDaParada == MotivoDaParadaV2.verificado)
        let req1 = try #require(roteiro.requisicoes.first)
        #expect(req1.instrucaoDeSistema.contains("## Conhecimento recuperado automaticamente (RAG local)"))
        #expect(req1.ferramentas.map(\.nome).contains("buscar_conhecimento"))
    }
}

// Integridade do FTS5 (o índice tem de ser função da tabela `trechos`) e determinismo do codificador entre processos.

/// Palavras reais do português, mais de 32 distintas e fora das stopwords: o reforço semântico do codificador olha só 32 tokens,
/// então é num documento assim que a escolha deles importa.
private let documentoLongo = """
    O grave da bateria segura a batida enquanto o baixo desenha a melodia; a guitarra abre a harmonia e o piano marca o ritmo.
    No refrão, a voz do cantor sobe sobre a orquestra: violino, trompete, flauta, tambor e pandeiro dividem o palco.
    O teclado preenche o verso, a ponte prepara a festa e a pista responde com energia, calor e brilho até o fim da noite.
    No estúdio, o microfone, a caixa, o pedal, cada acorde, cada nota e cada escala passam pela mistura antes do volume final.
    """

/// Os bits do vetor do `documentoLongo` com o NaturalLanguage, como texto: é o que cada processo filho imprime.
private func bitsDoDocumentoLongo() -> String {
    CodificadorHibridoLocal(usarNaturalLanguage: true).codificar(documentoLongo).map { String($0.bitPattern, radix: 16) }.joined(separator: ",")
}

private func bitsDe(_ vetor: [Float]) -> [UInt32] { vetor.map(\.bitPattern) }

/// Roda SQL numa conexão própria ao arquivo (a do serviço continua aberta): o código do SQLite e a mensagem.
private func executarSQL(_ banco: URL, _ sql: String) -> (codigo: Int32, mensagem: String) {
    var db: OpaquePointer?
    guard sqlite3_open_v2(banco.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else { return (SQLITE_CANTOPEN, "não abriu") }
    defer { sqlite3_close(db) }
    var erro: UnsafeMutablePointer<CChar>?
    let rc = sqlite3_exec(db, sql, nil, nil, &erro)
    let mensagem = erro.map { String(cString: $0) } ?? ""
    sqlite3_free(erro)
    return (rc, mensagem)
}

/// Um inteiro de uma consulta (`SELECT count(*) ...`), ou o erro.
private func inteiroSQL(_ banco: URL, _ sql: String) -> (codigo: Int32, valor: Int64, mensagem: String) {
    var db: OpaquePointer?
    guard sqlite3_open_v2(banco.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else { return (SQLITE_CANTOPEN, 0, "não abriu") }
    defer { sqlite3_close(db) }
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return (sqlite3_errcode(db), 0, String(cString: sqlite3_errmsg(db))) }
    defer { sqlite3_finalize(stmt) }
    let rc = sqlite3_step(stmt)
    guard rc == SQLITE_ROW else { return (rc, 0, String(cString: sqlite3_errmsg(db))) }
    return (SQLITE_OK, sqlite3_column_int64(stmt, 0), "")
}

private let integrityCheck = "INSERT INTO trechos_fts(trechos_fts, rank) VALUES('integrity-check', 1);"  // rank 1: confere contra `trechos`

@Suite("RAG On-Device: integridade do FTS5 e determinismo do codificador")
struct RAGLocalIntegridadeTests {
    @Test("o FTS5 é função da tabela trechos: integrity-check com rank 1 passa, as colunas leem pelo FTS e rebuild não muda a busca")
    func integridadeDoFTS5() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("remix-rag-fts-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let banco = pasta.appendingPathComponent("retriever.db")
        let rag = try ServicoRAGLocal(bancoURL: banco, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        _ = try await rag.inicializarDoBundle(flags: try MotorNativo.catalogoDeFlags())

        let consultas = ["808 embolado brigando com o kick no grave", "F-MASTER-ESTUDIO", "exemplo ruim drop grave funk", "L-FRASE-COMPASSOS"]
        func ranking() async throws -> [[String]] {
            var saida: [[String]] = []
            for consulta in consultas {
                saida.append(try await rag.buscar(consulta, limite: 8).map { "\($0.trecho.id) \($0.pontuacao.bm25Normalizado)" })
            }
            return saida
        }
        let antes = try await ranking()
        #expect(antes.allSatisfy { !$0.isEmpty })

        let integro = executarSQL(banco, integrityCheck)
        #expect(integro.codigo == SQLITE_OK, "integrity-check: \(integro.mensagem)")
        // ler uma coluna pelo FTS lê a linha da tabela de conteúdo: só funciona se as colunas do FTS existem em `trechos`
        let colunas = inteiroSQL(banco, "SELECT count(*) FROM trechos_fts WHERE trechos_fts MATCH 'funk' AND length(tags) >= 0;")
        #expect(colunas.codigo == SQLITE_OK && colunas.valor > 0, "ler as colunas pelo FTS: \(colunas.mensagem)")
        let reconstruido = executarSQL(banco, "INSERT INTO trechos_fts(trechos_fts) VALUES('rebuild');")
        #expect(reconstruido.codigo == SQLITE_OK, "rebuild: \(reconstruido.mensagem)")
        #expect(executarSQL(banco, integrityCheck).codigo == SQLITE_OK)
        #expect(try await ranking() == antes, "o rebuild mudou a busca: o índice não era o que a tabela trechos descreve")
    }

    @Test("um retriever.db do schema 1 (FTS com a coluna tags sem par em trechos) é recriado ao abrir: reindexa, passa no integrity-check e busca")
    func migracaoDoSchema1() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("remix-rag-v1-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let banco = pasta.appendingPathComponent("retriever.db")
        // o schema 1 como o app gravou até aqui, com um trecho e o meta de um índice antigo
        var db: OpaquePointer?
        #expect(sqlite3_open_v2(banco.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
        sqlite3_close(db)
        let v1 = executarSQL(banco, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE meta (chave TEXT PRIMARY KEY, valor TEXT NOT NULL);
            CREATE TABLE trechos (rowid INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT UNIQUE NOT NULL, tipo TEXT NOT NULL, fonte TEXT NOT NULL,
                titulo TEXT NOT NULL, ancora TEXT NOT NULL, conteudo TEXT NOT NULL, tags_json TEXT NOT NULL, sha256 TEXT NOT NULL);
            CREATE TABLE vetores (trecho_rowid INTEGER PRIMARY KEY, vetor BLOB NOT NULL);
            CREATE VIRTUAL TABLE trechos_fts USING fts5(id UNINDEXED, titulo, conteudo, tags, content='trechos', content_rowid='rowid',
                tokenize='unicode61 remove_diacritics 2');
            INSERT INTO trechos (id, tipo, fonte, titulo, ancora, conteudo, tags_json, sha256)
                VALUES ('antigo', 'skill', 'antiga', 'Trecho antigo', 'a', 'conteúdo antigo', '["velha"]', 'x');
            INSERT INTO trechos_fts (rowid, id, titulo, conteudo, tags) VALUES (1, 'antigo', 'Trecho antigo', 'conteúdo antigo', 'velha');
            INSERT INTO vetores (trecho_rowid, vetor) VALUES (1, zeroblob(512));
            INSERT INTO meta VALUES ('versao_schema', '1'), ('dimensao', '128'), ('hash_corpus', 'antigo'),
                ('codificador', 'hibrido-local-v1-hash-128d'), ('total_trechos', '1');
            """)
        #expect(v1.codigo == SQLITE_OK, "montar o schema 1: \(v1.mensagem)")

        let rag = try ServicoRAGLocal(bancoURL: banco, codificador: CodificadorHibridoLocal(usarNaturalLanguage: false))
        let stats = try await rag.inicializarDoBundle(flags: try MotorNativo.catalogoDeFlags())
        #expect(!stats.carregadoDoCache)
        #expect(stats.totalTrechos > 80)
        #expect(inteiroSQL(banco, "SELECT count(*) FROM trechos WHERE id = 'antigo';").valor == 0)
        let integro = executarSQL(banco, integrityCheck)
        #expect(integro.codigo == SQLITE_OK, "integrity-check depois de abrir o schema 1: \(integro.mensagem)")
        let flag = try await rag.buscar("F-MASTER-ESTUDIO", limite: 1)
        #expect(flag.first?.trecho.id == "flag:F-MASTER-ESTUDIO")
    }

    @Test("o documento longo de teste tem mais de 32 tokens distintos com vetor no NLEmbedding de português (senão os testes de determinismo não provam nada)")
    func documentoLongoExercitaOReforcoSemantico() throws {
        let embedding = try #require(NLEmbedding.wordEmbedding(for: .portuguese), "sem o NLEmbedding de português, o reforço semântico fica de fora")
        var vistos = Set<String>()
        let distintos = NormalizadorDeTextoRAG.tokens(documentoLongo).filter { vistos.insert($0).inserted }
        let comVetor = distintos.filter { embedding.vector(for: $0) != nil }
        #expect(distintos.count > 32 && comVetor.count > 32, "\(distintos.count) distintos, \(comVetor.count) com vetor")
    }

    @Test("o codificador com NaturalLanguage dá os mesmos bits num documento de mais de 32 tokens em processos diferentes (cada um com outra semente de hash)")
    func determinismoEntreProcessos() async throws {
        // o índice gravado em disco por um processo é consultado por outro: os vetores dos documentos têm de ser os mesmos
        var filhos: [String] = []
        for _ in 0..<3 {
            let resultado = try #require(await #expect(processExitsWith: .success, observing: [\.standardOutputContent]) {
                print(bitsDoDocumentoLongo())
            })
            filhos.append(String(decoding: resultado.standardOutputContent, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let aqui = bitsDoDocumentoLongo()
        #expect(filhos.allSatisfy { $0 == aqui }, "os vetores mudaram entre processos: \(Set(filhos + [aqui]).count) versões em 4 processos")
    }

    @Test("no mesmo processo, codificar o corpus inteiro em ordem, ao contrário e em paralelo dá os mesmos bits por documento")
    func determinismoNoMesmoProcesso() async throws {
        let trechos = ConstrutorDeCorpusRAG.construir(catalogo: try CatalogoDeSkills.carregarDoBundle(), limiares: try Limiares.doBundle(),
                                                      flags: try MotorNativo.catalogoDeFlags())
        let textos = trechos.map { "\($0.titulo)\n\($0.tags.joined(separator: " "))\n\($0.conteudo)" } + [documentoLongo]
        let codificador = CodificadorHibridoLocal(usarNaturalLanguage: true)
        let emOrdem = textos.map { bitsDe(codificador.codificar($0)) }
        let aoContrario = Array(textos.reversed().map { bitsDe(codificador.codificar($0)) }.reversed())
        let emParalelo = await withTaskGroup(of: (Int, [UInt32]).self) { grupo in
            for (i, texto) in textos.enumerated() { grupo.addTask { (i, bitsDe(codificador.codificar(texto))) } }
            var saida = [[UInt32]](repeating: [], count: textos.count)
            for await (i, v) in grupo { saida[i] = v }
            return saida
        }
        #expect(emOrdem == aoContrario)
        #expect(emOrdem == emParalelo)
        #expect(emOrdem.allSatisfy { $0.count == 128 })
    }
}
