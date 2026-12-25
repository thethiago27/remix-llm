import Foundation
import Testing
@testable import RemixCore

/// A medição do áudio do set (ABI 13): um render limpo não ganha nenhum achado, e cada defeito do set de 24/12, posto de novo no áudio, é achado.
@Suite("Auditoria do áudio do render do set", .serialized)
struct AutoMixAuditoriaDoRenderTests {
    private let taxa = 44100.0
    private let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

    /// Uma batida de teste: bumbo em toda batida, prato na metade e um acorde contínuo.
    private func groove(bpm: Double, batidas: Int, hz: Double) throws -> AudioNativo {
        let spb = 60 / bpm
        return try AudioNativo.construir(canais: 2, amostras: Int(Double(batidas) * spb * taxa), taxa: taxa) { [taxa] _, canal in
            var ruido: UInt32 = 7
            for i in canal.indices {
                let t = Double(i) / taxa, naBatida = t.truncatingRemainder(dividingBy: spb), noPrato = (t + spb / 2).truncatingRemainder(dividingBy: spb)
                ruido = ruido &* 1_664_525 &+ 1_013_904_223
                let chiado = Double(ruido >> 8) / Double(1 << 23) - 1
                let acorde = 0.05 * (sin(2 * .pi * hz * t) + sin(2 * .pi * hz * 1.5 * t))
                canal[i] = Float(0.4 * exp(-naBatida * 18) * sin(2 * .pi * 60 * naBatida) + 0.12 * exp(-noPrato * 90) * chiado + acorde)
            }
        }
    }

    private struct Caso {
        let plano: MixPlan
        let audios: [AudioNativo]
        let grades: [BeatGrid]
        let render: SetRenderResult
    }

    private func caso(fx: [EffectSpec] = []) async throws -> Caso {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 64, fx: fx)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 122, key: "8A", cueIn: 0, cueOut: 64)
        let plano = MixPlan(tracks: [a, b], transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .bassSwap, beats: 16,
                                                                             curves: .bassSwapTemplate(points: 33), swapBeat: 8)])
        let audios = [try groove(bpm: 120, batidas: 72, hz: 440), try groove(bpm: 122, batidas: 72, hz: 440)]
        let grades = [try BeatGrid.regular(bpm: 120, count: 72), try BeatGrid.regular(bpm: 122, count: 72)]
        return Caso(plano: plano, audios: audios, grades: grades, render: try await motor.renderizarSet(plan: plano, audios: audios, grids: grades))
    }

    private func achados(_ c: Caso, render: AudioNativo? = nil, grades: [BeatGrid]? = nil) async throws -> [AuditIssue] {
        let medicao = try await motor.medirRenderDoSet(render ?? c.render.audio, plan: c.plano, audios: c.audios, grids: grades ?? c.grades)
        return AuditoriaDoRender.achados(medicao, plan: c.plano)
    }

    /// O render com o defeito posto por `mudar`, canal a canal.
    private func estragar(_ audio: AudioNativo, _ mudar: ([Float], UnsafeMutableBufferPointer<Float>) -> Void) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: audio.amostras, taxa: taxa) { c, saida in
            let canal = audio.copiarCanal(c)
            for i in saida.indices { saida[i] = canal[i] }
            mudar(canal, saida)
        }
    }

    @Test("um render limpo não ganha nenhum achado")
    func limpo() async throws {
        let c = try await caso()
        let lista = try await achados(c)
        #expect(lista.isEmpty, "\(lista.map(\.message))")
    }

    @Test("acha a janela fora da batida, o silêncio na emenda, a queda de volume e o solo que deriva, com o tempo de cada um")
    func defeitos() async throws {
        let c = try await caso()
        let janela = c.render.timeline.windows[0], n = c.render.audio.amostras
        let (inicio, fim) = (Int(janela.startS * taxa), Int(janela.endS * taxa))

        // a janela toca 46 ms adiantada, como no motor antigo
        let adiantada = try estragar(c.render.audio) { canal, saida in
            for i in inicio..<fim { saida[i] = canal[min(n - 1, i + Int(0.046 * self.taxa))] }
        }
        let batida = try await achados(c, render: adiantada).filter { $0.code == "RENDER_BEAT_JUMP" }
        #expect(batida.count == 2 && batida.allSatisfy { $0.severity == .critical && $0.target == "transition:0" })
        #expect(batida.first?.message.hasPrefix(AuditoriaDoRender.relogio(janela.startS)) == true)

        // 11 ms de silêncio digital na emenda
        let muda = try estragar(c.render.audio) { _, saida in
            for i in (inicio - Int(0.011 * self.taxa))..<inicio { saida[i] = 0 }
        }
        let emenda = try await achados(c, render: muda)
        #expect(emenda.map(\.code) == ["RENDER_JOIN_GAP"] && emenda.first?.severity == .critical)

        // a primeira metade da janela a -12 dB
        let vazia = try estragar(c.render.audio) { canal, saida in
            for i in inicio..<((inicio + fim) / 2) { saida[i] = canal[i] * 0.25 }
        }
        #expect(try await achados(c, render: vazia).contains { $0.code == "RENDER_LEVEL_DIP" && $0.target == "transition:0" })

        // o primeiro solo perde 60 ms aos poucos
        let deriva = try estragar(c.render.audio) { canal, saida in
            for i in 0..<inicio { saida[i] = canal[max(0, i - Int(0.060 * self.taxa * Double(i) / Double(inicio)))] }
        }
        #expect(try await achados(c, render: deriva).contains { $0.code == "RENDER_BEAT_DRIFT" && $0.target == "track:a" })

        // um buraco de volume no solo
        let batidas = Int(20 * 0.5 * taxa)..<Int(22 * 0.5 * taxa)
        let furada = try estragar(c.render.audio) { canal, saida in for i in batidas { saida[i] = canal[i] * 0.1 } }
        #expect(try await achados(c, render: furada).map(\.code) == ["RENDER_SOLO_HOLE"])
    }

    @Test("a grade no andamento errado é achada contra os ataques da música; a certa, na metade e no dobro, não")
    func gradeErrada() async throws {
        let audio = try groove(bpm: 128, batidas: 128, hz: 440)
        let errada = try await motor.conferirGrade(audio, grid: .regular(bpm: 173, count: 160))
        #expect(errada.disagrees && abs(errada.measuredBPM - 128) < 0.6, "\(errada)")
        for (bpm, batidas) in [(128.0, 128), (64, 64)] {
            let certa = try await motor.conferirGrade(audio, grid: .regular(bpm: bpm, count: batidas))
            #expect(!certa.disagrees, "\(certa)")
        }
    }

    @Test("o trecho de uma transição guarda os efeitos, as camadas e a janela, e não corta um efeito no meio")
    func trecho() throws {
        func faixa(_ id: String, fx: [EffectSpec] = [], cortes: [BeatCut] = []) throws -> TrackEntry {
            try TrackEntry(id: id, file: "\(id).wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 256, fx: fx, cuts: cortes)
        }
        let subida = try EffectSpec(kind: .filterSweep, atBeat: 200, durationBeats: 16)  // 208 seria o começo do trecho
        let cedo = try EffectSpec(kind: .phaser, atBeat: 40, durationBeats: 4)
        let camada = LoopLayer(soundID: "x", transition: 1, startBeat: -4, beats: 8, role: .percussao)
        let plano = MixPlan(tracks: [try faixa("a"), try faixa("b", fx: [cedo, subida]), try faixa("c", cortes: [BeatCut(startBeat: 60, endBeat: 68)])],
                            transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 16), try TransitionSpec(fromID: "b", toID: "c", style: .crossfade, beats: 16)],
                            layers: [camada])
        let t = try plano.trecho(daTransicao: 1)
        #expect(t.tracks.map(\.id) == ["b", "c"] && t.tracks[0].cueIn == 200 && t.tracks[0].fx == [subida])
        #expect(t.tracks[1].cueOut == 68 && t.tracks[1].cuts.count == 1)
        #expect(t.layers.count == 1 && t.layers[0].transition == 0)
        #expect(t.transitions == [plano.transitions[1]])
    }

    /// Um renderizador sobre WAVs numa pasta temporária, sem Catálogo.
    private func renderizador(_ c: Caso, em pasta: URL) async throws -> RenderizadorDoSet {
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        for (faixa, audio) in zip(c.plano.tracks, c.audios) { try await motor.gravarWAV(audio, em: pasta.appending(path: faixa.file), bits: 24) }
        return RenderizadorDoSet(motor: motor, caches: GerenciadorDeCaches(raiz: pasta.appending(path: "caches")), pasta: pasta, separador: .demucsNativo) {
            throw CancellationError()
        }
    }

    @Test("check_render mede só a transição pedida, com os tempos do set inteiro, e audit_mix leva os achados do último render")
    func ferramentaDoModelo() async throws {
        let pasta = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let c = try await caso(fx: [])
        let r = try await renderizador(c, em: pasta)
        let analises = ["a": try analiseDeTeste("a.wav", bpm: 120), "b": try analiseDeTeste("b.wav", bpm: 122)]

        // sem a base de B e com A muda no começo da janela, a transição esvazia
        var vazio = c.plano
        var curvas = AutomationCurves.bassSwapTemplate(points: 33)
        curvas.gainA = curvas.gainA.indices.map { $0 < 12 ? 0.02 : 0 }
        curvas.gainB = curvas.gainB.indices.map { $0 < 12 ? 0.02 : 1 }
        vazio.transitions[0].curves = curvas
        let velho = AuditIssue(severity: .warning, target: "track:a", code: "RENDER_SOLO_HOLE", message: "00:10.0 · a", suggestion: "")
        let executor = AutoMixDJToolExecutor(plan: vazio, analyses: analises, recursos: RecursosDoDJ(renderizador: r, achadosDoRender: [velho]))
        let conferido = await executor.execute(ChamadaDeFuncao(id: "1", nome: "check_render", argumentos: ["index": 0]))
        #expect(conferido.contains("RENDER_LEVEL_DIP") && conferido.contains("transition:0"), "\(conferido)")
        let janela = try MotorNativo.compilarTimeline(plan: vazio, grids: vazio.tracks.map { try #require(analises[$0.id]).grid }, sampleRate: 44100).windows[0]
        let tempo = AuditoriaDoRender.relogio(janela.startS).prefix(4)
        #expect(conferido.contains("\"\(tempo)"), "o tempo é o do set, não o do trecho: \(conferido)")
        #expect(await executor.execute(ChamadaDeFuncao(id: "2", nome: "audit_mix", argumentos: .nulo)).contains("last_render_issues"))
        #expect(await executor.execute(ChamadaDeFuncao(id: "3", nome: "check_render", argumentos: ["index": 4])).contains("error"))

        let semRender = AutoMixDJToolExecutor(plan: vazio, analyses: analises)
        #expect(!semRender.declaracoes.contains { $0.nome == "check_render" })
    }

    @Test("uma transição que pede stems e não os acha avisa o usuário; com os de outro separador no cache, não")
    func stemsQueFaltam() async throws {
        let pasta = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: pasta) }
        var c = try await caso()
        let plano = MixPlan(tracks: c.plano.tracks, transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 16, useStems: true, stemMode: .vocalDuckA)])
        c = Caso(plano: plano, audios: c.audios, grades: c.grades, render: c.render)
        let r = try await renderizador(c, em: pasta)
        let analises = ["a": try analiseDeTeste("a.wav", bpm: 120), "b": try analiseDeTeste("b.wav", bpm: 122)]
        let sem = try await r.renderizar(plano, analyses: analises)
        #expect(sem.avisos.count == 1 && sem.avisos[0].contains("a, b"))
    }

    @Test("os achados do áudio pertencem ao render: mudar o plano os apaga, e o set guarda o separador escolhido")
    func projeto() throws {
        var set = AutoMixSetProject(nome: "x", plan: MixPlan(tracks: [try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 64)], transitions: []))
        set.lastRenderAudit = []
        set.separadorDeStems = .demucsCoreMLPro
        let lido = try JSONDecoder().decode(AutoMixSetProject.self, from: JSONEncoder().encode(set))
        #expect(lido.lastRenderAudit == [] && lido.separadorDeStems == .demucsCoreMLPro)
        set.plan?.tracks[0].cueOut = 32
        #expect(set.lastRenderAudit == nil)
    }
}
