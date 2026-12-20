import Foundation
import Testing
@testable import RemixCore

@Suite("Apple Loops (parser CAF, seleção, toggles e integração)", .serialized)
struct AppleLoopsTests {
    private func escreverUInt32BE(_ value: UInt32, em data: inout Data) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private func escreverInt64BE(_ value: Int64, em data: inout Data) {
        var v = value.bigEndian
        withUnsafeBytes(of: &v) { data.append(contentsOf: $0) }
    }

    private func criarCAFSintetico(_ url: URL, sampleRate: Double, validFrames: Int64, tags: [(String, String)]) throws {
        var data = Data()
        data.append(contentsOf: Array("caff".utf8))
        data.append(contentsOf: [0x00, 0x01, 0x00, 0x00]) // version 1, flags 0

        // chunk `desc` (32 bytes)
        data.append(contentsOf: Array("desc".utf8))
        escreverInt64BE(32, em: &data)
        escreverInt64BE(Int64(bitPattern: sampleRate.bitPattern), em: &data)
        data.append(Data(repeating: 0, count: 24))

        // chunk `pakt` (24 bytes)
        data.append(contentsOf: Array("pakt".utf8))
        escreverInt64BE(24, em: &data)
        escreverInt64BE(100, em: &data) // numPackets
        escreverInt64BE(validFrames, em: &data) // numValidFrames
        data.append(Data(repeating: 0, count: 8))

        // chunk `uuid` com tags Apple Loop
        var payload = Data(IndiceAppleLoops.uuidMetadadosAppleLoop)
        escreverUInt32BE(UInt32(tags.count), em: &payload)
        for (k, v) in tags {
            payload.append(contentsOf: k.utf8); payload.append(0)
            payload.append(contentsOf: v.utf8); payload.append(0)
        }
        data.append(contentsOf: Array("uuid".utf8))
        escreverInt64BE(Int64(payload.count), em: &data)
        data.append(payload)

        // chunk `data` com tamanho -1 (até EOF — testa proteção contra loop infinito)
        data.append(contentsOf: Array("data".utf8))
        escreverInt64BE(-1, em: &data)
        data.append(Data(repeating: 0, count: 16))

        try data.write(to: url)
    }

    @Test("lerMetadadosCAF lê BPM, tom, modo, categoria e para corretamente em chunk data com tamanho -1")
    func parserCAFSintetico() throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("caf-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)

        let url = pasta.appendingPathComponent("Funk Clav.caf")
        // 16 tempos a 120 BPM = 8.0 s = 352.800 frames @ 44.100 Hz
        try criarCAFSintetico(url, sampleRate: 44100.0, validFrames: 352_800, tags: [
            ("category", "Keyboards"),
            ("subcategory", "Clavinet"),
            ("genre", "Funk"),
            ("beat count", "16"),
            ("time signature", "4/4"),
            ("key signature", "Db"),
            ("key type", "minor"),
        ])

        let info = try #require(IndiceAppleLoops.lerMetadadosCAF(url))
        #expect(info.nome == "Funk Clav")
        #expect(info.categoria == "Keyboards")
        #expect(info.subcategoria == "Clavinet")
        #expect(info.genero == "Funk")
        #expect(info.beatCount == 16)
        #expect(info.compassos == 4.0)
        #expect(info.timeSignature == "4/4")
        #expect(info.tonica == 1) // Db
        #expect(info.modo == .menor)
        let bpm = try #require(info.bpmOriginal)
        #expect(abs(bpm - 120.0) < 0.01)
    }

    @Test("PreferenciaDeTimbres ignora chaves antigas usar_apple_loops_* na migração e SessaoDeSonsDoJob sem flag não injeta loops")
    func togglesRetrocompativeis() throws {
        let antigo = Data(#"{"modo": "automatico", "usar_apple_loops_ritmicos": false, "usar_apple_loops_melodicos": false}"#.utf8)
        let lido = try JSONDecoder().decode(PreferenciaDeTimbres.self, from: antigo)
        #expect(lido.modo == .automatico)
        #expect(lido.fontesLigadas == Set(FonteDeSons.allCases))
        #expect(lido.pastasDoUsuario.isEmpty)

        let analise = try Analise(json: [
            "bpm": 124.0,
            "tonalidade": ["tonica": 9, "modo": "menor"],
            "inicios_compasso": [0.0, 2.0, 4.0],
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 2, "energia": 0.6, "vocal": 0.5]],
            "duracao": 4.0,
        ])
        let plano = Plano(bpm: 124.0, secoes: [SecaoDoPlano(nome: "drop", compassos: 2)])
        let vocal = try AudioNativo.construir(canais: 2, amostras: 1024, taxa: 44100) { _, buf in buf.initialize(repeating: 0) }
        let sessaoSemFlag = SessaoDeSonsDoJob(preferencia: .automatico, flagAtiva: false)
        let (stems, trava) = try sessaoSemFlag.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise)
        #expect(stems.loops.isEmpty)
        #expect(stems.sintetizadorExterno == nil)
        #expect(trava.itens.isEmpty)
    }

    @Test("na máquina local (quando disponível), descobre Apple Loops, seleciona rítmico e melódico e decodifica em estéreo")
    func appleLoopsReaisLocais() throws {
        guard let indice = IndiceAppleLoops.descobrir() else { return }
        #expect(indice.loops.count > 100)

        let ritmico = try #require(indice.selecionarLoopRitmico(kit: "house", bpmAlvo: 124.0))
        let audioR = try #require(ResolvedorDeTimbres.decodificarSample(ritmico.url, duracaoMaximaS: 24.0, forcarEstereo: true))
        #expect(audioR.canais == 2 && audioR.taxa == 44100.0 && audioR.amostras > 4410)

        let melodico = try #require(indice.selecionarLoopMelodico(kit: "funk", bpmAlvo: 118.0, tom: Tonalidade(tonica: 9, modo: .menor)))
        #expect(abs(melodico.semitons) <= 4)
        let audioM = try #require(ResolvedorDeTimbres.decodificarSample(melodico.loop.url, duracaoMaximaS: 24.0, forcarEstereo: true))
        #expect(audioM.canais == 2 && audioM.taxa == 44100.0 && audioM.amostras > 4410)
        print("APPLE LOOPS DETECTADOS=\(indice.loops.count) RITMICO=\(ritmico.nome) (\(ritmico.categoria)/\(ritmico.subcategoria), \(ritmico.bpmOriginal ?? 0) BPM) MELODICO=\(melodico.loop.nome) (shift=\(melodico.semitons) st)")
    }

    @Test("Pipeline ponta-a-ponta com Apple Loops reais em modo automático passa sem portões duros falhos")
    func pipelineComAppleLoops() async throws {
        guard IndiceAppleLoops.descobrir() != nil else { return }
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipe-loops-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos)

        let projeto = try await repositorio.criar(nome: "Teste Apple Loops")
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

        var opcoes = OpcoesDoJob()
        opcoes.planejador = .regras
        opcoes.estilo = "house"
        opcoes.bpmAlvo = 124
        opcoes.verificar = true
        opcoes.timbres = PreferenciaDeTimbres(modo: .automatico)
        opcoes.flags = [LimitesDoPlano.flagDosSons]

        let resultado = try await rodar(.completo, opcoes)
        let metricas = try #require(resultado.metricasV2)
        let lufs = try #require(metricas.global["lufs_integrado"]?.comoNumero)
        let truePeak = try #require(metricas.global["true_peak_dbtp"]?.comoNumero)
        let verificador = try #require(resultado.relatorioDoVerificador)
        let durosFalhos = verificador.portoes.filter { $0.tipo == .duro && $0.reprova }
        print("PIPELINE APPLE LOOPS LUFS=\(lufs) TP=\(truePeak) DUROS_FALHOS=\(durosFalhos.map(\.id)) TRAVA_ITENS=\(resultado.travaDeSons?.itens.count ?? 0)")
        #expect(lufs.isFinite && lufs > -30.0 && lufs < -3.0)
        #expect(truePeak.isFinite && truePeak <= 0.1)
        #expect(durosFalhos.isEmpty, "portões duros falharam: \(durosFalhos.map(\.id))")
    }
}
