import Foundation
import Testing
@testable import RemixCore

// Tarefa 16.6: integração ponta a ponta do pipeline com e sem `F-SONS-DO-CATALOGO`:
// retrato carregado, trava gravada e relida, falhas da trava (ausente / SHA alterado / A/B inconsistente),
// `PlanejadorPorRegras` cita loops com flag e é idêntico sem flag, `V-CHOQUE` remove loop tonal antes de fallback.

@Suite("Integração do Pipeline com Catálogo de Sons (tarefa 16.6)", .serialized)
struct SonsPipelineTests {
    private static func criarWAVSeno(_ url: URL, freq: Double = 261.63, segundos: Double = 2.0, taxa: Int = 44100) throws {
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
            let s = Int16((sin(2.0 * .pi * freq * Double(i) / Double(taxa)) * 0.4 * 32767.0).rounded())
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

    @Test("PlanejadorPorRegras cita loops só com F-SONS-DO-CATALOGO e é idêntico sem flag (16.4–16.6)")
    func regrasCitamLoops() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("regras-sons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let percURL = pasta.appendingPathComponent("perc.wav")
        let harmURL = pasta.appendingPathComponent("pad-c.wav")
        try Self.criarWAVSeno(percURL, freq: 1200.0)
        try Self.criarWAVSeno(harmURL, freq: 261.63)

        let perc = RecursoDeSom(
            id: "loop:u/perc", tipo: .loop, fonte: .pastaDoUsuario, fonteID: "u",
            raiz: pasta, caminhoRelativo: "perc.wav", nome: "Perc",
            categoria: "Percussion", beatCount: 4, compassos: 1, bpmOriginal: 120.0,
            papelPadrao: .percussao, papeisPermitidos: [.percussao]
        )
        let harm = RecursoDeSom(
            id: "loop:u/pad-c", tipo: .loop, fonte: .pastaDoUsuario, fonteID: "u",
            raiz: pasta, caminhoRelativo: "pad-c.wav", nome: "Pad C",
            categoria: "Synths", beatCount: 4, compassos: 1, bpmOriginal: 120.0, tonica: 0, modo: .maior,
            papelPadrao: .harmonico, papeisPermitidos: [.harmonico]
        )
        let retrato = RetratoDoCatalogo(recursos: [perc, harm])
        let analise = try criarAnalise()
        let planejador = PlanejadorPorRegras(bpmAlvo: 120, estilo: .house)

        let semFlag = planejador.planejar(analise, stems: nil, flags: [], retrato: retrato)
        let semFlagPuro = planejador.planejar(analise, stems: nil)
        #expect(EscritorJSON.escrever(semFlag, indentacao: nil) == EscritorJSON.escrever(semFlagPuro, indentacao: nil))

        let comFlag = planejador.planejar(analise, stems: nil, flags: [LimitesDoPlano.flagDosSons], retrato: retrato)
        let plano = try Plano(json: comFlag)
        let secaoComKick = try #require(plano.secoes.first { !$0.kick.isEmpty })
        #expect(secaoComKick.loops.contains { $0.id == "loop:u/perc" })
    }

    @Test("SessaoDeSonsDoJob: falha com loop ausente da Trava, avisa em SHA alterado e recusa A/B inconsistente (13.6, 13.7, 13.10)")
    func falhasDaTrava() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("trava-sons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let wav = pasta.appendingPathComponent("loop.wav")
        try Self.criarWAVSeno(wav, freq: 880.0, segundos: 2.0)

        let rec = RecursoDeSom(
            id: "loop:u/loop", tipo: .loop, fonte: .pastaDoUsuario, fonteID: "u",
            raiz: pasta, caminhoRelativo: "loop.wav", nome: "Loop",
            beatCount: 4, compassos: 1, bpmOriginal: 120.0, papelPadrao: .percussao, papeisPermitidos: [.percussao]
        )
        let retrato = RetratoDoCatalogo(recursos: [rec])
        let analise = try criarAnalise()
        var sec = SecaoDoPlano(nome: "drop", compassos: 4); sec.fonte = "S1"
        sec.loops = [LoopDoPlano(id: rec.id, volume: 0.6, papel: .percussao)]
        let plano = Plano(bpm: 120, secoes: [sec])
        let vocal = try AudioNativo.construir(canais: 2, amostras: 1024, taxa: 44100) { _, buf in buf.initialize(repeating: 0) }
        let pref = PreferenciaDeTimbres(modo: .sintese, pastasDoUsuario: [pasta.path])

        // 1. Resolve e grava Trava
        let sessao1 = SessaoDeSonsDoJob(retrato: retrato, preferencia: pref, flagAtiva: true)
        let (stems1, trava) = try sessao1.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise)
        #expect(stems1.loops.count == 1)
        #expect(trava.itens.contains { $0.id == rec.id })
        try sessao1.validarConsistenciaParaAB(trava)

        // 2. Modifica o arquivo -> SHA diferente: render segue com aviso, A/B recusa
        try Self.criarWAVSeno(wav, freq: 440.0, segundos: 2.0)
        let sessao2 = SessaoDeSonsDoJob(retrato: retrato, trava: trava, preferencia: pref, flagAtiva: true)
        let (stems2, _) = try sessao2.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise)
        #expect(stems2.loops.count == 1)
        #expect(sessao2.avisos().contains { $0.contains("SHA-256") })
        do {
            try sessao2.validarConsistenciaParaAB(trava)
            Issue.record("esperava ErroDeTravaDeSons.abInconsistente após alteração de SHA")
        } catch is ErroDeTravaDeSons {}

        // 3. Remove o arquivo -> loopAusente antes do render
        try FileManager.default.removeItem(at: wav)
        let sessao3 = SessaoDeSonsDoJob(retrato: .vazio, trava: trava, preferencia: pref, flagAtiva: true)
        do {
            _ = try sessao3.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise)
            Issue.record("esperava ErroDeTravaDeSons.loopAusente")
        } catch let ErroDeTravaDeSons.loopAusente(ids) {
            #expect(ids == [rec.id])
        }
    }

    private static func criarWAVAcorde(_ url: URL, freqs: [Double], segundos: Double = 2.0, taxa: Int = 44100) throws {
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
        let amp = 0.4 / Double(max(1, freqs.count))
        for i in 0..<n {
            let t = Double(i) / Double(taxa)
            let soma = freqs.reduce(0.0) { $0 + sin(2.0 * .pi * $1 * t) }
            let s = Int16((soma * amp * 32767.0).rounded())
            withUnsafeBytes(of: s.littleEndian) { dados.append(contentsOf: $0) }
        }
        try dados.write(to: url)
    }

    @Test("V-CHOQUE remove loop tonal de menor compatibilidade antes do fallback baixoNaTonica (17.1–17.3)")
    func reparoVChoqueRemoveLoopTonal() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("reparo-sons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let bomURL = pasta.appendingPathComponent("bom.wav")
        let ruimURL = pasta.appendingPathComponent("ruim.wav")
        // Tríade limpa de C maior vs cluster cromático dissonante (não encaixa em C maior mesmo transpondo ±4 st)
        try Self.criarWAVAcorde(bomURL, freqs: [261.63, 329.63, 392.00])
        try Self.criarWAVAcorde(ruimURL, freqs: [261.63, 277.18, 293.66, 311.13, 369.99, 415.30, 466.16])

        let bom = RecursoDeSom(
            id: "loop:u/bom", tipo: .loop, fonte: .pastaDoUsuario, fonteID: "u",
            raiz: pasta, caminhoRelativo: "bom.wav", nome: "Bom", beatCount: 4, compassos: 1, bpmOriginal: 120,
            papelPadrao: .harmonico, papeisPermitidos: [.harmonico]
        )
        let ruim = RecursoDeSom(
            id: "loop:u/ruim", tipo: .loop, fonte: .pastaDoUsuario, fonteID: "u",
            raiz: pasta, caminhoRelativo: "ruim.wav", nome: "Ruim", beatCount: 4, compassos: 1, bpmOriginal: 120,
            papelPadrao: .harmonico, papeisPermitidos: [.harmonico]
        )
        let retrato = RetratoDoCatalogo(recursos: [bom, ruim])
        let analise = try criarAnalise()
        let plano: JSONValor = [
            "bpm": 120.0,
            "kit": "house",
            "secoes": [[
                "nome": "drop", "fonte": "S1", "compassos": 4, "vocal": "normal",
                "kick": "x...x...x...x...",
                "baixo": ["padrao": "..x...x...x...x.", "graus": [1, 6, 4, 5], "seguir_original": true],
                "loops": [
                    ["id": "loop:u/bom", "volume": 0.6, "papel": "harmonico"],
                    ["id": "loop:u/ruim", "volume": 0.6, "papel": "harmonico"],
                ],
            ]],
        ]
        let portao = PortaoDoVerificador(id: "V-CHOQUE", tipo: .suave, secoes: [1], valor: 0.5, limiar: "L-CHOQUE", valorDoLimiar: 0.2, reprova: true, excesso: 1.5)
        let relatorio = RelatorioDoVerificador(portoes: [portao])
        let verificador = Verificador()

        let reparado = try #require(verificador.reparar(
            plano, relatorio: relatorio, analise: analise, stems: nil,
            flags: [LimitesDoPlano.flagDosSons], retrato: retrato
        ))
        #expect(reparado.reparos.count == 1)
        #expect(reparado.reparos[0].edicao.contains("/secoes/0/loops: -loop:u/ruim"))
        let planoPos = try Plano(json: reparado.plano)
        #expect(planoPos.secoes[0].loops.map { $0.id } == ["loop:u/bom"])
        #expect(planoPos.secoes[0].baixo.seguirOriginal == true)
    }

    @Test("Pipeline ponta a ponta sem F-SONS-DO-CATALOGO não usa loops nem sampler e com flag grava Trava (5.1, 13.3, 16.1, 16.2)")
    func pipelineComESemFlag() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipe-cat-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos)

        let projeto = try await repositorio.criar(nome: "Catálogo")
        func rodar(_ acao: AcaoDoJob, _ opcoes: OpcoesDoJob = OpcoesDoJob()) async throws -> ResultadoDoJob {
            let (stream, cont) = AsyncStream<EventoDoJob>.makeStream()
            let leitor = Task { for await _ in stream {} }
            let r = try await pipeline.executar(acao, projeto: projeto.id, opcoes: opcoes, eventos: cont)
            cont.finish()
            await leitor.value
            return r
        }

        _ = try await rodar(.musicaDeTeste)
        _ = try await rodar(.analisar)

        // Sem flag
        var opSem = OpcoesDoJob()
        opSem.planejador = .regras
        opSem.estilo = "house"
        opSem.bpmAlvo = 124
        opSem.timbres = .automatico
        opSem.flags = []
        let rSem = try await rodar(.completo, opSem)
        #expect(rSem.procedenciaDosTimbres.isEmpty)
        #expect(rSem.travaDeSons == nil)

        // Com flag + pasta do usuário sintética
        let pastaSons = raiz.appendingPathComponent("MeusLoops", isDirectory: true)
        try Self.criarWAVSeno(pastaSons.appendingPathComponent("Shaker 124.wav"), freq: 1800.0, segundos: 2.0)

        var opCom = OpcoesDoJob()
        opCom.planejador = .regras
        opCom.estilo = "house"
        opCom.bpmAlvo = 124
        opCom.flags = [LimitesDoPlano.flagDosSons]
        opCom.timbres = PreferenciaDeTimbres(modo: .automatico, fontesLigadas: [.pastaDoUsuario], pastasDoUsuario: [pastaSons.path])
        let rCom = try await rodar(.completo, opCom)
        let trava = try #require(rCom.travaDeSons)
        #expect(!trava.assinaturaCatalogo.isEmpty)
    }
}
