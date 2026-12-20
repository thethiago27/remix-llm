import Foundation
import Testing
@testable import RemixCore

@Suite("RenderizadorSamplerOffline (AVAudioUnitSampler)", .serialized)
struct RenderizadorSamplerOfflineTests {
    private func criarResolvedorLivre() -> ResolvedorDeTimbres {
        let pastaVazia = FileManager.default.temporaryDirectory.appendingPathComponent("timbres-vazio-\(UUID().uuidString)")
        let banco = BancoLivre(pastaBase: pastaVazia, pastasExtrasSoundFonts: [])
        return ResolvedorDeTimbres(modo: .bancoLivre, indiceLogic: nil, bancoLivre: banco)
    }

    private func picoEFinite(_ audio: AudioNativo) -> (pico: Float, tudoFinito: Bool) {
        var pico: Float = 0
        var finito = true
        for c in 0..<audio.canais {
            audio.comCanal(c) { buf in
                for v in buf {
                    if !v.isFinite { finito = false }
                    let a = abs(v)
                    if a > pico { pico = a }
                }
            }
        }
        return (pico, finito)
    }

    @Test("renderiza piano, guitarra, pad e baixo_eletrico com duração exata e sem NaN/Inf/clipping")
    func renderizaInstrumentosGM() throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else {
            return
        }
        let renderer = RenderizadorSamplerOffline(resolvedor: criarResolvedorLivre())
        let duracao = 22050 // 0,5 s

        for (inst, canais, notas) in [
            ("piano", 2, [60.0, 64.0, 67.0]),
            ("guitarra", 2, [55.0, 59.0, 62.0]),
            ("pad", 2, [57.0, 60.0, 64.0]),
            ("baixo_eletrico", 1, [40.0]),
        ] {
            let audio = try #require(renderer.sintetizar(
                instrumento: inst, notasMIDI: notas, duracaoAmostras: duracao,
                taxa: 44100.0, desvioSemitons: 0.0, acento: true
            ), "falhou ao sintetizar \(inst)")
            #expect(audio.canais == canais)
            #expect(audio.amostras == duracao)
            #expect(audio.taxa == 44100.0)
            let (pico, finito) = picoEFinite(audio)
            #expect(finito)
            #expect(pico > 1e-3, "pico muito baixo para \(inst): \(pico)")
            #expect(pico <= 1.0, "clipping em \(inst): \(pico)")
        }

        // Segunda chamada consecutiva no mesmo slot deve manter o preset funcionando.
        let segunda = try #require(renderer.sintetizar(
            instrumento: "piano", notasMIDI: [62.0, 65.0, 69.0], duracaoAmostras: duracao,
            taxa: 44100.0, desvioSemitons: 0.0, acento: false
        ))
        #expect(picoEFinite(segunda).pico > 1e-3)

        // Procedência registrada.
        let proc = renderer.procedenciaAtual()
        if case .bancoLivre = proc["piano"] {} else { Issue.record("esperava .bancoLivre para piano, veio \(String(describing: proc["piano"]))") }
    }

    @Test("desvioSemitons aplica pitch bend efetivo no sinal")
    func microafinacaoPitchBend() throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else { return }
        let renderer = RenderizadorSamplerOffline(resolvedor: criarResolvedorLivre())
        let base = try #require(renderer.sintetizar(instrumento: "orgao", notasMIDI: [60.0], duracaoAmostras: 16000,
                                                    taxa: 44100.0, desvioSemitons: 0.0, acento: true))
        let desviado = try #require(renderer.sintetizar(instrumento: "orgao", notasMIDI: [60.45], duracaoAmostras: 16000,
                                                        taxa: 44100.0, desvioSemitons: 0.45, acento: true))
        #expect(base.copiarCanal(0) != desviado.copiarCanal(0))
    }

    @Test("arquivo .exs corrompido cai automaticamente para o Banco Livre sem crash")
    func fallbackEXSCorrompido() throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else { return }
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("exs-corrupt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let exsDir = raiz.appendingPathComponent("Plug-In Settings/Sampler/Synthesizer/Pad", isDirectory: true)
        try FileManager.default.createDirectory(at: exsDir, withIntermediateDirectories: true)
        try Data("conteudo invalido de exs".utf8).write(to: exsDir.appendingPathComponent("Fake Pad.exs"))

        let indice = IndiceLogicPro.indexar(raiz: raiz)
        let banco = BancoLivre(pastaBase: raiz.appendingPathComponent("livre"), pastasExtrasSoundFonts: [])
        let resolvedor = ResolvedorDeTimbres(modo: .automatico, indiceLogic: indice, bancoLivre: banco)
        let renderer = RenderizadorSamplerOffline(resolvedor: resolvedor)

        let audio = try #require(renderer.sintetizar(instrumento: "pad", notasMIDI: [60.0, 64.0], duracaoAmostras: 16000,
                                                     taxa: 44100.0, desvioSemitons: 0.0, acento: true))
        #expect(picoEFinite(audio).pico > 1e-3)
        if case .bancoLivre = renderer.procedenciaAtual()["pad"] {} else {
            Issue.record("esperava fallback para .bancoLivre após .exs corrompido")
        }
    }

    @Test("chamadas concorrentes no mesmo slot são thread-safe")
    func concorrenciaSegura() throws {
        guard FileManager.default.fileExists(atPath: BancoLivre.soundBankNativoMacOS.path) else { return }
        let renderer = RenderizadorSamplerOffline(resolvedor: criarResolvedorLivre())
        let contador = ContadorSeguro()
        DispatchQueue.concurrentPerform(iterations: 6) { i in
            let nota = Double(55 + i * 2)
            if let audio = renderer.sintetizar(instrumento: "sino", notasMIDI: [nota], duracaoAmostras: 8192,
                                               taxa: 44100.0, desvioSemitons: 0.0, acento: i % 2 == 0),
               audio.amostras == 8192 {
                contador.incrementar()
            }
        }
        #expect(contador.valor == 6)
    }

    @Test("one-shot de percussão GM gera kick, clap e hat não-silenciosos")
    func percussaoGM() throws {
        let banco = BancoLivre(pastaBase: FileManager.default.temporaryDirectory.appendingPathComponent("vazio-\(UUID().uuidString)"),
                               pastasExtrasSoundFonts: [])
        guard banco.soundBankAtivo() != nil else { return }
        for slot in ["kick", "clap", "hat"] {
            let gm = try #require(banco.percussaoGM(kit: "house", slot: slot))
            let audio = try #require(RenderizadorSamplerOffline.renderizarOneShotPercussao(gm: gm))
            let (pico, finito) = picoEFinite(audio)
            #expect(finito)
            #expect(pico > 1e-3, "one-shot GM silencioso para \(slot)")
        }
    }

    @Test("integração ponta-a-ponta: render completo em modo automático com Logic local (ou GM macOS)")
    func renderCompletoAutomatico() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let n = 4
        let analise = try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.6, "vocal": 0.5]],
            "duracao": .real(Double(n) * 2),
            "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
        ])
        var drop = SecaoDoPlano(nome: "drop", compassos: n)
        drop.fonte = "S1"
        drop.kick = "x...x...x...x..."
        drop.clap = "....x.......x..."
        drop.hat = "..x...x...x...x."
        drop.baixo.padrao = "x...x...x...x..."
        drop.baixo.timbre = .baixoEletrico
        drop.baixo.seguirOriginal = true
        var piano = Sinte(instrumento: .piano)
        piano.papel = .acordes
        piano.padrao = "x.......x......."
        piano.voicing = .triade
        piano.seguirOriginal = true
        piano.volume = 0.7
        piano.graus = [1]
        drop.sintes = [piano]
        let plano = Plano(bpm: 120, secoes: [drop])

        let vocal = try AudioNativo.construir(canais: 2, amostras: Int(8.0 * 44100.0), taxa: 44100.0) { _, buf in
            for i in 0..<buf.count { buf[i] = 0.05 * Float(sin(2.0 * .pi * 330.0 * Double(i) / 44100.0)) }
        }
        let sessao = SessaoDeSonsDoJob(preferencia: .automatico, flagAtiva: true)
        let (stems, _) = try sessao.aplicar(em: StemsDoRender(vocal: vocal), plano: plano, analise: analise, flags: ["F-PALETA-2", LimitesDoPlano.flagDosSons])
        let render = try await motor.renderizar(
            analise: analise, plano: plano, stems: stems,
            opcoes: OpcoesDeRender(buses: ["bateria", "baixo", "sintes"], metricasV2: true, flags: ["F-PALETA-2", LimitesDoPlano.flagDosSons])
        )
        let (pico, finito) = picoEFinite(render.master)
        #expect(finito)
        #expect(pico > 0.05 && pico <= 1.05)
        let metricas = try #require(render.metricasV2)
        if let lufs = metricas.global["lufs_integrado"]?.comoNumero {
            #expect(lufs.isFinite && lufs > -40.0 && lufs < -3.0)
        }
        #expect(!render.procedenciaDosTimbres.isEmpty)
        print("INTEGRACAO TIMBRES: \(sessao.linhaDeLog)")
        print("PROCEDENCIA: \(render.procedenciaDosTimbres.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.rotulo)" }.joined(separator: ", "))")
    }

    @Test("Pipeline ponta-a-ponta em modo automático propaga procedenciaDosTimbres e respeita true peak/LUFS")
    func pipelineAutomaticoEVerificador() async throws {
        let raiz = FileManager.default.temporaryDirectory.appendingPathComponent("pipe-timbres-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: raiz) }
        let repositorio = RepositorioDeProjetosEmDisco(raiz: raiz.appendingPathComponent("Projetos", isDirectory: true))
        let caches = GerenciadorDeCaches(raiz: raiz.appendingPathComponent("Caches", isDirectory: true))
        let pesos = GerenciadorDePesos(pasta: raiz.appendingPathComponent("Modelos", isDirectory: true), sessao: RedeDesligada.sessao())
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 256)
        let pipeline = Pipeline(motor: motor, repositorio: repositorio, caches: caches, cofre: CofreDeChavesEmMemoria(), pesos: pesos)

        let projeto = try await repositorio.criar(nome: "Teste Timbres")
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
        opcoes.timbres = .automatico
        opcoes.flags = [LimitesDoPlano.flagDosSons]

        let resultado = try await rodar(.completo, opcoes)
        #expect(!resultado.procedenciaDosTimbres.isEmpty)
        let metricas = try #require(resultado.metricasV2)
        let lufs = try #require(metricas.global["lufs_integrado"]?.comoNumero)
        let truePeak = try #require(metricas.global["true_peak_dbtp"]?.comoNumero)
        #expect(lufs.isFinite && lufs > -30.0 && lufs < -3.0)
        #expect(truePeak.isFinite && truePeak <= 0.1, "true peak acima do teto: \(truePeak) dBTP")
        let verificador = try #require(resultado.relatorioDoVerificador)
        let durosFalhos = verificador.portoes.filter { $0.tipo == .duro && $0.reprova }
        print("PIPELINE TIMBRES LUFS=\(lufs) TP=\(truePeak) DUROS_FALHOS=\(durosFalhos.map(\.id)) PROCEDENCIA=\(resultado.procedenciaDosTimbres.count)")
        #expect(durosFalhos.isEmpty, "portões duros falharam: \(durosFalhos.map(\.id))")
    }
}

private final class ContadorSeguro: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func incrementar() { lock.withLock { n += 1 } }
    var valor: Int { lock.withLock { n } }
}
