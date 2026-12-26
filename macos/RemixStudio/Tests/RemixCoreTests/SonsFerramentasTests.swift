import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefas 8.3–8.5, 9.2, 10.3, 10.4, 11.1/11.2, 17.1:
// - Properties 14, 15, 16, 17, 18, 19
// - `buscar_sons` (bpm_alvo, ids, sugestões, diagnostico_filtro_vazio, orçamento)
// - `obter_schema_plano` candidatos
// - Paridade MCP (`ProcessadorMCP`)
// - Regras de lint `L-LOOP-*` + âncoras da skill `camadas-e-loops`

@Suite("Ferramentas, Ficha, Resumo, Lint e MCP do Catálogo de Sons", .serialized)
struct SonsFerramentasTests {
    private static func criarWAVSeno(_ url: URL, freq: Double = 440.0, segundos: Double = 2.0, taxa: Int = 44100) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let n = Int(segundos * Double(taxa))
        var dados = Data(capacity: 44 + n * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { dados.append(contentsOf: $0) } }
        let bytes = UInt32(n * 2)
        dados.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); dados.append(contentsOf: Array("WAVE".utf8))
        dados.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(taxa)); u32(UInt32(taxa * 2))
        u16(2); u16(16)
        dados.append(contentsOf: Array("data".utf8)); u32(bytes)
        for i in 0..<n {
            let s = Int16((sin(2.0 * .pi * freq * Double(i) / Double(taxa)) * 0.5 * 32767.0).rounded())
            withUnsafeBytes(of: s.littleEndian) { dados.append(contentsOf: $0) }
        }
        try dados.write(to: url)
    }

    private func criarAnalise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.4, "vocal": 0.6],
                ["id": "S2", "rotulo": "b", "compasso_inicio": 4, "compassos": 4, "energia": 0.85, "vocal": 0.5],
            ],
            "duracao": 16.0,
            "notas_baixo": .lista((0..<8).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<8).map { _ in .lista([0, "maior"]) }),
        ])
    }

    private func criarPastaERetrato() throws -> (pasta: URL, retrato: RetratoDoCatalogo) {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("sons-ferr-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        let percURL = pasta.appendingPathComponent("perc-house.wav")
        let harmC = pasta.appendingPathComponent("pad-c.wav")
        let harmFs = pasta.appendingPathComponent("pad-fs.wav")
        try Self.criarWAVSeno(percURL, freq: 1200.0, segundos: 2.0)
        try Self.criarWAVSeno(harmC, freq: 261.63, segundos: 2.0) // C4 — compatível com C maior
        try Self.criarWAVSeno(harmFs, freq: 369.99, segundos: 2.0) // F#4 — distante de C maior

        let recursos: [RecursoDeSom] = [
            RecursoDeSom(
                id: "loop:apple-loops/perc-house", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                raiz: pasta, caminhoRelativo: "perc-house.wav", nome: "Perc House", pacote: "House",
                categoria: "Percussion", subcategoria: "Shaker", genero: "house", descritores: ["groove"],
                beatCount: 4, compassos: 1, bpmOriginal: 120.0, papelPadrao: .percussao, papeisPermitidos: [.percussao, .textura],
                tamanhoArquivo: 100
            ),
            RecursoDeSom(
                id: "loop:apple-loops/pad-c", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                raiz: pasta, caminhoRelativo: "pad-c.wav", nome: "Pad Do", pacote: "Keys",
                categoria: "Synths", subcategoria: "Pad", genero: "house", descritores: ["warm"],
                beatCount: 4, compassos: 1, bpmOriginal: 120.0, tonica: 0, modo: .maior,
                papelPadrao: .harmonico, papeisPermitidos: [.harmonico, .textura], tamanhoArquivo: 200
            ),
            RecursoDeSom(
                id: "loop:apple-loops/pad-fs", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                raiz: pasta, caminhoRelativo: "pad-fs.wav", nome: "Pad FaS", pacote: "Keys",
                categoria: "Synths", subcategoria: "Pad", genero: "house", descritores: ["dark"],
                beatCount: 4, compassos: 1, bpmOriginal: 100.0, tonica: 6, modo: .maior,
                papelPadrao: .harmonico, papeisPermitidos: [.harmonico], tamanhoArquivo: 201
            ),
        ]
        return (pasta, RetratoDoCatalogo(recursos: recursos))
    }

    @Test("Propriedade 14: buscar_sons só aparece com F-SONS-DO-CATALOGO e retrato não vazio")
    func propriedade14PresencaDaFerramenta() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        await propertyCheck(count: 20, input: Gen.int(in: 0...1), Gen.int(in: 0...2)) { flagInt, estadoRetrato in
            let flags: Set<FlagDoMotor.ID> = flagInt == 1 ? [LimitesDoPlano.flagDosSons] : []
            let ret: RetratoDoCatalogo? = switch estadoRetrato {
            case 0: nil
            case 1: .vazio
            default: retrato
            }
            let ferramentas = FerramentasV2(skills: skills, retratoDeSons: ret)
            let nomes = ferramentas.declaracoes(flags: flags, analise: analise).map(\.nome)
            let esperado = (flagInt == 1 && estadoRetrato == 2)
            #expect(nomes.contains(FerramentasV2.buscarSons) == esperado)
        }
    }

    /// Até 24/12/2026 o planejador do Claude perdia o catálogo ao tirar o áudio, e nenhum remix dele usava Apple Loops.
    @Test("O planejador do Claude só perde o áudio: buscar_sons e as outras ferramentas continuam")
    func planejadorDoClaudeMantemOCatalogo() throws {
        let analise = try criarAnalise()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let letra = LetraAlinhada(origem: .transcrita, transcritor: "", idioma: "", comoEscolhido: .unico, semTempos: true,
                                  alinhamentoFraco: false, numeroDePalavras: 0, linhas: [], ganchos: [])
        let originais = FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), audioExperimental: true, bloquearLeituraDuplicada: true,
                                      rag: try ServicoRAGLocal(bancoURL: nil), letra: letra, retratoDeSons: retrato,
                                      indiceDeSons: try IndiceDoCatalogo(url: nil))
        let planejador = PlanejadorClaudeCode(ferramentas: originais, executavel: URL(fileURLWithPath: "/usr/bin/false"))

        #expect(!planejador.ferramentas.audioExperimental)
        #expect(planejador.ferramentas.bloquearLeituraDuplicada)
        #expect(planejador.ferramentas.retratoDeSons == retrato)
        #expect(planejador.ferramentas.indiceDeSons === originais.indiceDeSons)
        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons]
        let nomes = planejador.ferramentas.declaracoes(flags: flags, analise: analise).map(\.nome)
        #expect(nomes.contains(FerramentasV2.buscarSons))
        #expect(nomes == originais.declaracoes(flags: flags, analise: analise).map(\.nome))
    }

    /// O defeito de 26/12/2026: os planejadores montavam a sessão sem o índice, e cada `buscar_sons` decodificava os loops todos de novo.
    @Test("a sessão do planejador guarda no índice o perfil dos loops que a busca analisou")
    func sessaoGuardaOsPerfis() async throws {
        let analise = try criarAnalise()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let indice = try IndiceDoCatalogo(url: nil)
        let transporte = TransporteRoteirizado { _, n in
            n == 0 ? Turnos.chamadas([("buscar_sons", ["papel": "harmonico", "secoes": ["S1"]])], numero: 1) : Turnos.texto("fim", numero: n + 1)
        }
        let planejador = try PlanejadorGeminiV2(
            transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-de-teste"),
            ferramentas: FerramentasV2(skills: try CatalogoDeSkills.carregarDoBundle(), retratoDeSons: retrato, indiceDeSons: indice))
        await #expect(throws: PlanoInvalido.self) {  // a sessão acaba sem plano; aqui só interessa a busca
            try await planejador.planejarV2(analise, detalhes: nil, pedido: "house", stems: nil, flags: [LimitesDoPlano.flagDosSons],
                                            limiares: try Limiares.doBundle())
        }
        for nome in ["pad-c", "pad-fs"] {
            let loop = try #require(retrato.porID["loop:apple-loops/\(nome)"])
            #expect(try indice.lerPerfil(chaveArquivo: loop.assinaturaDoArquivo)?.isEmpty == false, "\(nome) ficou sem perfil guardado")
        }
    }

    @Test("os perfis de vários loops saem na ordem pedida: o guardado não é refeito, o arquivo que falta fica sem perfil e o novo é guardado")
    func perfisDeVariosLoops() throws {
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let indice = try IndiceDoCatalogo(url: nil)
        let padC = try #require(retrato.porID["loop:apple-loops/pad-c"]), padFs = try #require(retrato.porID["loop:apple-loops/pad-fs"])
        func sumido(_ i: Int) -> RecursoDeSom {
            RecursoDeSom(id: "loop:apple-loops/sumido-\(i)", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops", raiz: pasta,
                         caminhoRelativo: "sumido-\(i).wav", nome: "Sumido", pacote: "Keys", categoria: "Synths", subcategoria: "Pad", genero: "house",
                         descritores: [], beatCount: 4, compassos: 1, bpmOriginal: 120, papelPadrao: .harmonico, papeisPermitidos: [.harmonico],
                         tamanhoArquivo: 1)
        }
        // 200 loops sem arquivo, alguns com o perfil já guardado: só a leitura do índice explica o perfil deles
        let sumidos = (0..<200).map(sumido)
        for i in stride(from: 0, to: 200, by: 3) {
            var croma = [Double](repeating: 0, count: 12)
            croma[i % 12] = 1
            try indice.gravarPerfil(chaveArquivo: sumidos[i].assinaturaDoArquivo, croma: [croma])
        }
        let perfis = PerfilHarmonico.obterOuCalcular(recursos: [padC] + sumidos + [padFs], indice: indice)
        try #require(perfis.count == 202)
        func classeMaisForte(_ p: [[Double]]?) -> Int? { p?.first.flatMap { c in c.indices.max { c[$0] < c[$1] } } }
        #expect(classeMaisForte(perfis[0]) == 0, "Dó")
        #expect(classeMaisForte(perfis[201]) == 6, "Fá sustenido")
        for i in 0..<200 { #expect(classeMaisForte(perfis[i + 1]) == (i % 3 == 0 ? i % 12 : nil)) }
        #expect(try indice.lerPerfil(chaveArquivo: padFs.assinaturaDoArquivo) == perfis[201])
    }

    @Test("Propriedade 15: argumentos inválidos de buscar_sons sempre geram recusa legível")
    func propriedade15ArgumentosInvalidos() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let ferramentas = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let ctx = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: [LimitesDoPlano.flagDosSons], limiares: limiares, retrato: retrato)

        let casosInvalidos: [JSONValor] = [
            ["chave_inventada": 1],
            ["tipo": "invalido"],
            ["papel": "vocal"],
            ["consulta": .texto(String(repeating: "a", count: 121))],
            ["secoes": ["S99"]],
            ["bpm_alvo": -10],
            ["bpm_alvo": 0],
            ["ids": .textos((0..<9).map { "loop:a/\($0)" })],
            ["limite": 0],
            ["limite": 13],
            ["formato": "xml"],
        ]

        await propertyCheck(count: 22, input: Gen.int(in: 0...(casosInvalidos.count - 1))) { idx in
            let estado = EstadoDaSessaoV2()
            var orc = ConsumoDoOrcamento(limites: OrcamentoV2())
            let r = ferramentas.buscarSonsDaFerramenta(casosInvalidos[idx], ctx, estado: estado, orcamento: &orc)
            #expect(!r.aceita, "caso \(idx) deveria ter sido recusado")
            #expect(!r.texto.isEmpty)
        }
    }

    @Test("Propriedade 16: resposta de buscar_sons nunca expõe caminhos absolutos, áudio ou bytes")
    func propriedade16Privacidade() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let ferramentas = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let ctx = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: [LimitesDoPlano.flagDosSons], limiares: limiares, retrato: retrato)

        await propertyCheck(count: 20, input: Gen.int(in: 0...1)) { detInt in
            let fmt = detInt == 1 ? "detalhado" : "conciso"
            let estado = EstadoDaSessaoV2()
            var orc = ConsumoDoOrcamento(limites: OrcamentoV2())
            let r = ferramentas.buscarSonsDaFerramenta(
                ["formato": .texto(fmt), "secoes": ["S1"]],
                ctx, estado: estado, orcamento: &orc
            )
            #expect(r.aceita)
            #expect(r.audio == nil)
            #expect(!r.texto.contains(pasta.path))
            #expect(!r.texto.contains("caminho_relativo"))
            #expect(!r.texto.contains("caminhoRelativo"))
            #expect(!r.texto.contains(".wav"))
            #expect(!r.texto.contains(".exs"))
            #expect(!r.texto.contains(".caf"))
        }
    }

    @Test("buscar_sons: bpm_alvo fallback, modo ids com sugestões, diagnostico_filtro_vazio e orçamento")
    func comportamentosDeBuscarSons() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let ferramentas = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let ctx = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: [LimitesDoPlano.flagDosSons], limiares: limiares, retrato: retrato)

        var estado = EstadoDaSessaoV2()
        var orcLim = OrcamentoV2()
        orcLim.buscasDeSons = 4
        var orc = ConsumoDoOrcamento(limites: orcLim)

        // 1. bpm_alvo padrão da original
        let r1 = ferramentas.buscarSonsDaFerramenta([:], ctx, estado: estado, orcamento: &orc)
        #expect(r1.aceita)
        let j1 = try LeitorJSON.ler(r1.texto)
        #expect(j1.campo("bpm_alvo")?.comoNumero == 120.0)
        #expect(j1.campo("bpm_alvo_de") == .texto("original"))

        // 2. bpm_alvo do plano registrado
        _ = estado.registrar(["bpm": 124.0, "secoes": [["nome": "drop", "compassos": 4]]], lint: [])
        let r2 = ferramentas.buscarSonsDaFerramenta(["bpm_alvo": .nulo], ctx, estado: estado, orcamento: &orc)
        #expect(r2.aceita)
        let j2 = try LeitorJSON.ler(r2.texto)
        #expect(j2.campo("bpm_alvo")?.comoNumero == 124.0)
        #expect(j2.campo("bpm_alvo_de") == .texto("plano"))

        // 3. modo ids preserva ordem e sugere parecidos
        let r3 = ferramentas.buscarSonsDaFerramenta(
            ["ids": ["loop:apple-loops/pad-c", "loop:apple-loops/perc-housee", "loop:apple-loops/perc-house"]],
            ctx, estado: estado, orcamento: &orc
        )
        #expect(r3.aceita)
        let j3 = try LeitorJSON.ler(r3.texto)
        let resIDs: [String] = {
            guard case .lista(let items)? = j3.campo("resultados") else { return [] }
            return items.compactMap { if case .texto(let t)? = $0.campo("id") { t } else { nil } }
        }()
        #expect(resIDs == ["loop:apple-loops/pad-c", "loop:apple-loops/perc-house"])
        let naoEnc: [JSONValor] = if case .lista(let items)? = j3.campo("ids_nao_encontrados") { items } else { [] }
        #expect(naoEnc.count == 1)
        let qtdParecidos: Int = if case .lista(let items)? = naoEnc.first?.campo("parecidos") { items.count } else { 0 }
        #expect(qtdParecidos >= 1)

        // 4. diagnostico_filtro_vazio
        let r4 = ferramentas.buscarSonsDaFerramenta(
            ["papel": "baixo"],
            ctx, estado: estado, orcamento: &orc
        )
        #expect(r4.aceita)
        let j4 = try LeitorJSON.ler(r4.texto)
        #expect(j4.campo("total") == .inteiro(0))
        #expect(j4.campo("diagnostico_filtro_vazio")?.campo("filtro") == .texto("papel"))

        // 5. 5ª busca estoura o orçamento (4)
        let r5 = ferramentas.buscarSonsDaFerramenta([:], ctx, estado: estado, orcamento: &orc)
        #expect(!r5.aceita)
        #expect(r5.texto.contains("buscar_sons") || r5.texto.contains("buscas") || r5.texto.contains("limite") || r5.texto.contains("esgot"))
    }

    @Test("Propriedade 17: Ficha de Sons é determinística e estável")
    func propriedade17FichaDeterministica() async throws {
        let analise = try criarAnalise()
        let limiares = try Limiares.doBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let ctx = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: [LimitesDoPlano.flagDosSons], limiares: limiares, retrato: retrato)
        await propertyCheck(count: 20, input: Gen.int(in: 1...3)) { n in
            var sec = SecaoDoPlano(nome: "drop", compassos: 4)
            sec.fonte = "S2"
            sec.loops = n >= 2
                ? [LoopDoPlano(id: "loop:apple-loops/perc-house", volume: 0.7), LoopDoPlano(id: "loop:apple-loops/pad-c", volume: 0.5)]
                : [LoopDoPlano(id: "loop:apple-loops/perc-house", volume: 0.7)]
            let plano = Plano(bpm: 120, secoes: [sec])
            let a = FerramentasV2.fichaDeSonsEmTexto(plano: plano, contexto: ctx)
            let b = FerramentasV2.fichaDeSonsEmTexto(plano: plano, contexto: ctx)
            #expect(a == b)
            #expect(!a.contains(pasta.path))
        }
    }

    @Test("Propriedade 18: Resumo do Catálogo respeita teto de 1.200 caracteres")
    func propriedade18ResumoLimitado() async throws {
        let analise = try criarAnalise()
        await propertyCheck(count: 20, input: Gen.int(in: 1...80)) { qtd in
            let recursos = (0..<qtd).map { i in
                RecursoDeSom(
                    id: "loop:apple-loops/item-muito-longo-numero-\(i)", tipo: .loop, fonte: .appleLoops, fonteID: "apple-loops",
                    raiz: URL(fileURLWithPath: "/tmp"), caminhoRelativo: "a\(i).caf", nome: "Loop Numero \(i)",
                    compassos: 4, bpmOriginal: 120, papelPadrao: i % 2 == 0 ? .percussao : .harmonico
                )
            }
            let txt = ResumoDoCatalogo.texto(retrato: RetratoDoCatalogo(recursos: recursos), analise: analise)
            #expect(txt.count <= 1200)
        }
    }

    @Test("Propriedade 19: paridade de bytes de prompts e declarações sem F-SONS-DO-CATALOGO")
    func propriedade19ParidadeSemFlag() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let baseFerr = FerramentasV2(skills: skills, retratoDeSons: nil)
        let comRetratoSemFlag = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let d1 = baseFerr.declaracoes(flags: [], analise: analise)
        let d2 = comRetratoSemFlag.declaracoes(flags: [], analise: analise)
        #expect(d1 == d2)

        let p1 = Prompts.planejarV2(analise: analise, pedido: "house", stems: nil, flags: [], resumoDeSons: "")
        let p2 = Prompts.planejarV2(analise: analise, pedido: "house", stems: nil, flags: [])
        #expect(Array(p1.utf8) == Array(p2.utf8))

        let planoJSON: JSONValor = ["bpm": 120.0, "secoes": [["nome": "drop", "compassos": 4]]]
        let relJSON: JSONValor = ["portoes": []]
        let r1 = Prompts.revisarV2(analise: analise, pedido: "house", planoAtual: planoJSON, relatorio: relJSON, stems: nil, flags: [], resumoDeSons: "")
        let r2 = Prompts.revisarV2(analise: analise, pedido: "house", planoAtual: planoJSON, relatorio: relJSON, stems: nil, flags: [])
        #expect(Array(r1.utf8) == Array(r2.utf8))

        let i1 = ConstrutorDeInstrucoes().planejar(orcamento: .padrao, audio: false, catalogo: skills, comSons: false)
        let i2 = ConstrutorDeInstrucoes().planejar(orcamento: .padrao, audio: false, catalogo: skills)
        #expect(Array(i1.textoFinal.utf8) == Array(i2.textoFinal.utf8))
    }

    @Test("obter_schema_plano inclui loops com candidatos e MCP tem paridade para buscar_sons")
    func schemaEMCPParidade() async throws {
        let analise = try criarAnalise()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let limiares = try Limiares.doBundle()
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let flags: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDosSons]
        let ferramentas = FerramentasV2(skills: skills, retratoDeSons: retrato)
        let ctx = ContextoDaSessaoV2(analise: analise, detalhes: nil, stems: nil, flags: flags, limiares: limiares, retrato: retrato)

        var estado = EstadoDaSessaoV2()
        var orc = ConsumoDoOrcamento(limites: OrcamentoV2())
        let schemaRes = try await ferramentas.executar(
            ChamadaDeFuncao(id: "s1", nome: "obter_schema_plano", argumentos: [:]),
            contexto: ctx, estado: &estado, orcamento: &orc
        )
        #expect(schemaRes.aceita)
        #expect(schemaRes.texto.contains("loops"))
        #expect(!schemaRes.texto.contains("timbres"))

        // Paridade MCP via SessaoDoClaudeCode + ProcessadorMCP
        let sessaoMCP = SessaoDoClaudeCode(
            contexto: ctx, ferramentas: ferramentas, estado: EstadoDaSessaoV2(), consumo: ConsumoDoOrcamento(limites: .padrao),
            esperaPeloBloco: .milliseconds(1), aoParar: { _ in }, aoAtivar: {}, log: { _ in }, aoProgredir: nil
        )
        let processador = ProcessadorMCP(ferramentas: sessaoMCP)
        let listaResp = await processador.processar(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        #expect(listaResp.status == 200)
        let listaCorpo = try #require(listaResp.corpo)
        #expect(listaCorpo.contains("buscar_sons"))

        let callResp = await processador.processar(
            #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"buscar_sons","arguments":{"limite":2}}}"#
        )
        #expect(callResp.status == 200)
        let callJSON = try LeitorJSON.ler(try #require(callResp.corpo))
        #expect(callJSON.campo("result")?.campo("isError") == .booleano(false))
        var textoMCP = ""
        if case .lista(let items)? = callJSON.campo("result")?.campo("content"),
           case .texto(let t)? = items.first?.campo("text") {
            textoMCP = t
        }
        #expect(textoMCP.contains("loop:apple-loops/"))
        #expect(!textoMCP.contains(pasta.path))
    }

    @Test("regras de lint L-LOOP-* disparam e apontam para âncoras válidas de camadas-e-loops")
    func lintERegraSkill() throws {
        let analise = try criarAnalise()
        let limiares = try Limiares.doBundle()
        let skills = try CatalogoDeSkills.carregarDoBundle()
        let skill = try #require(skills.skills.first { $0.id == "camadas-e-loops" })
        let (pasta, retrato) = try criarPastaERetrato()
        defer { try? FileManager.default.removeItem(at: pasta) }

        let planoJSON: JSONValor = [
            "bpm": 120.0,
            "kit": "house",
            "secoes": [
                [
                    "nome": "s1", "fonte": "S1", "compassos": 4, "vocal": "normal",
                    "harmonia_original": true,
                    "loops": [
                        ["id": "loop:apple-loops/perc-house", "volume": 0.7, "papel": "percussao"],
                        ["id": "loop:apple-loops/pad-fs", "volume": 0.7, "papel": "harmonico"],
                    ],
                ],
                [
                    "nome": "s2", "fonte": "S2", "compassos": 4, "vocal": "normal",
                    "loops": [
                        ["id": "loop:apple-loops/perc-house", "volume": 0.7, "papel": "percussao"],
                    ],
                ],
            ],
        ]
        let achados = lintMusical(planoJSON, analise: analise, detalhes: nil, stems: nil,
                                  flags: [LimitesDoPlano.flagDosSons], limiares: limiares, retrato: retrato)
        let ids = Set(achados.map(\.regra))
        #expect(ids.contains("L-LOOP-ESTICAMENTO"), "120/100=1.20 > 1.12 deveria avisar: \(ids)")
        #expect(ids.contains("L-LOOP-HARMONIA-DUPLA"), "harmonia_original + loop harmonico deveria avisar: \(ids)")
        #expect(ids.contains("L-LOOP-REPETIDO"), "perc-house em 100% das seções deveria sugerir: \(ids)")

        // L-LOOP-CAMADAS conta os loops que soam no mesmo compasso, e não os citados
        func camadas(_ loops: [LoopDoPlano]) -> Bool {
            var secao = SecaoDoPlano(nome: "s1", compassos: 8)
            secao.fonte = "S1"
            secao.loops = loops
            return lintMusical(Plano(bpm: 120, secoes: [secao]).paraDict(), analise: analise, detalhes: nil, stems: nil,
                               flags: [LimitesDoPlano.flagDosSons], limiares: limiares).contains { $0.regra == "L-LOOP-CAMADAS" }
        }
        let tres = (1...3).map { LoopDoPlano(id: "loop:x/\($0)", entra: 1, sai: 4) }
        #expect(!camadas(tres + (4...6).map { LoopDoPlano(id: "loop:x/\($0)", entra: 5) }))
        #expect(camadas(tres + [LoopDoPlano(id: "loop:x/4", entra: 4)]))

        // Todas as âncoras das regras L-LOOP-* devem existir no SKILL.md de camadas-e-loops
        let regrasDosSons = RegrasDoLint.todas.filter { $0.id.hasPrefix("L-LOOP-") }
        #expect(regrasDosSons.count == 6)
        let ancoraSlugs = Set(
            skill.corpo.split(separator: "\n")
                .filter { $0.hasPrefix("#") }
                .map { linha -> String in
                    linha.drop(while: { $0 == "#" || $0 == " " })
                        .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                        .lowercased()
                        .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
                }
        )
        for regra in regrasDosSons {
            #expect(regra.referencia.hasPrefix("camadas-e-loops#"))
            let ancora = String(regra.referencia.dropFirst("camadas-e-loops#".count))
            #expect(ancoraSlugs.contains(ancora), "âncora '\(ancora)' não encontrada em camadas-e-loops (\(ancoraSlugs))")
        }
    }
}
