import Foundation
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
