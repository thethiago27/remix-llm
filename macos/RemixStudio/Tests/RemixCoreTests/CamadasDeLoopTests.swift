import AVFoundation
import Foundation
import Testing
@testable import RemixCore

// Os loops do Catálogo por cima das transições do set: a grade (antes, durante e depois da rampa), o plano, as edições, a busca e o render.

private let taxa = 44100.0

/// Um clique agudo (1,5 kHz, 12 ms) por batida, `batidas` batidas a `bpm`.
private func cliques(bpm: Double, batidas: Int) throws -> AudioNativo {
    let porBatida = 60 / bpm * taxa
    return try AudioNativo.construir(canais: 2, amostras: Int((porBatida * Double(batidas)).rounded()), taxa: taxa) { _, buf in
        for b in 0..<batidas {
            let i0 = Int((Double(b) * porBatida).rounded())
            for k in 0..<530 where i0 + k < buf.count {
                buf[i0 + k] = Float(0.6 * sin(2 * .pi * 1500 * Double(k) / taxa) * exp(-Double(k) / 130))
            }
        }
    }
}

private func silencio(bpm: Double, batidas: Int) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: Int(60 / bpm * taxa * Double(batidas)), taxa: taxa) { _, buf in for i in 0..<buf.count { buf[i] = 0 } }
}

private func plano(beats: Int = 16, bpmB: Double = 124) throws -> MixPlan {
    MixPlan(tracks: [try TrackEntry(id: "a", file: "a.wav", bpm: 118, key: "8A", cueIn: 0, cueOut: 64),
                     try TrackEntry(id: "b", file: "b.wav", bpm: bpmB, key: "8A", cueIn: 0, cueOut: 64)],
            transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: beats)])
}

private func camada(_ inicio: Int, _ beats: Int, papel: PapelDoLoop = .percussao, id: String = "loop:x") -> LoopLayer {
    LoopLayer(soundID: id, name: "Shaker", transition: 0, startBeat: inicio, beats: beats, role: papel)
}

private func amostras(_ a: AudioNativo) -> [Float] {
    var saida: [Float] = []
    a.comCanal(0) { saida = Array($0) }
    return saida
}

@Suite("Loops do Catálogo sobre as transições")
struct CamadasDeLoopTests {
    @Test("os ataques do loop e das faixas caem na grade do set antes, durante e depois da rampa", arguments: [true, false])
    func grade(comFaixas: Bool) async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        var p = try plano()
        p.layers = [camada(-16, 48)]
        try p.validate()
        let grades = [try BeatGrid.regular(bpm: 118, count: 64), try BeatGrid.regular(bpm: 124, count: 64)]
        // com as faixas tocando, o loop é mudo: sobra o ataque dos decks na transição que tem camada
        let audios = comFaixas ? [try cliques(bpm: 118, batidas: 64), try cliques(bpm: 124, batidas: 64)]
            : [try silencio(bpm: 118, batidas: 64), try silencio(bpm: 124, batidas: 64)]
        let loop = LoopDoCatalogoDoRender(id: "loop:x", audio: comFaixas ? try silencio(bpm: 125, batidas: 8) : try cliques(bpm: 125, batidas: 8),
                                          compassos: 2, papel: .percussao)
        let r = try await motor.renderizarSet(plan: p, audios: audios, grids: grades, loops: [loop])
        let x = amostras(r.audio)
        let janela = try #require(r.timeline.windows.first)
        func tempo(_ b: Double) -> Double {
            if b < 0 { return janela.startS + b * 60 / 118 }
            if b > 16 { return janela.endS + (b - 16) * 60 / 124 }
            return janela.startS + janela.ramp.time(atBeat: b)
        }
        let pico = x.map(abs).max() ?? 0
        #expect(pico > 0.01)
        var piores: [(Int, Double)] = []
        for b in -15..<31 {
            // o começo do ataque: a primeira amostra acima de um terço do pico local, numa busca de ±60 ms
            let centro = Int(tempo(Double(b)) * taxa), de = centro - 2646, ate = centro + 2646
            let trecho = x[de..<ate], local = trecho.map(abs).max() ?? 0
            let ataque = trecho.firstIndex { abs($0) > local / 3 } ?? de
            let erro = Double(ataque - centro) / taxa * 1000
            if local < pico / 10 || abs(erro) > 8 { piores.append((b, erro)) }
        }
        #expect(piores.isEmpty, "\(piores)")
        // fora da camada, o loop não soa
        if !comFaixas { #expect((x[0..<Int((tempo(-16) - 0.05) * taxa)].map(abs).max() ?? 1) < 1e-4) }
    }

    @Test("sem camadas, a tabela de loops não muda um bit; uma camada sem o som na tabela também não")
    func semCamadas() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let p = try plano()
        let grades = [try BeatGrid.regular(bpm: 118, count: 64), try BeatGrid.regular(bpm: 124, count: 64)]
        let audios = [try cliques(bpm: 118, batidas: 64), try cliques(bpm: 124, batidas: 64)]
        let loop = LoopDoCatalogoDoRender(id: "loop:x", audio: try cliques(bpm: 120, batidas: 4), compassos: 1, papel: .percussao)
        let base = amostras(try await motor.renderizarSet(plan: p, audios: audios, grids: grades, highQuality: false).audio)
        #expect(amostras(try await motor.renderizarSet(plan: p, audios: audios, grids: grades, loops: [loop], highQuality: false).audio) == base)
        var comCamada = p
        comCamada.layers = [camada(0, 16)]
        #expect(amostras(try await motor.renderizarSet(plan: comCamada, audios: audios, grids: grades, highQuality: false).audio) == base)
        let janelaBase = amostras(try await motor.renderizarTransicao(plan: comCamada, index: 0, audioA: audios[0], audioB: audios[1], gridA: grades[0],
                                                                      gridB: grades[1], highQuality: false).audio)
        let janela = amostras(try await motor.renderizarTransicao(plan: comCamada, index: 0, audioA: audios[0], audioB: audios[1], gridA: grades[0],
                                                                  gridB: grades[1], loops: [loop], highQuality: false).audio)
        #expect(janela.count == janelaBase.count && janela != janelaBase)
    }

    @Test("o JSON sem camadas não muda, e com camadas vai e volta")
    func json() throws {
        var p = try plano()
        #expect(!String(decoding: try JSONEncoder().encode(p), as: UTF8.self).contains("layers"))
        p.layers = [camada(-4, 16)]
        #expect(try JSONDecoder().decode(MixPlan.self, from: JSONEncoder().encode(p)) == p)
    }

    @Test("a validação recusa camadas fora da margem, desalinhadas ou sobre cortes e loops da faixa")
    func validacao() throws {
        let p = try plano()
        for (inicio, beats) in [(-36, 40), (0, 52), (2, 8), (0, 6), (16, 8), (-16, 16)] { #expect(p.problema(da: camada(inicio, beats)) != nil, "\(inicio) \(beats)") }
        for (inicio, beats) in [(0, 16), (-32, 48), (0, 48), (12, 16)] { #expect(p.problema(da: camada(inicio, beats)) == nil, "\(inicio) \(beats)") }
        let comCorte = try MixPlanEditor.editTrack(p, index: 0, cuts: [BeatCut(startBeat: 32, endBeat: 40)])
        #expect(comCorte.problema(da: camada(-16, 32)) != nil && comCorte.problema(da: camada(-8, 24)) == nil)
        var cheio = p
        cheio.layers = Array(repeating: camada(0, 16), count: 5)
        #expect(throws: AutoMixDomainError.self) { try cheio.validate() }
    }

    @Test("encurtar a transição ajusta a camada, e reordenar faixas tira a do par desfeito")
    func edicoes() throws {
        var p = try plano(beats: 32)
        p.layers = [camada(16, 48)]
        let curto = try MixPlanEditor.editTransition(p, index: 0, request: DressRequest(beats: 8))
        #expect(curto.layers.isEmpty)
        p.layers = [camada(0, 60)]
        let menor = try MixPlanEditor.editTransition(p, index: 0, request: DressRequest(beats: 16))
        #expect(menor.layers.map(\.beats) == [16])
        #expect(try MixPlanEditor.reorderTracks(p, newOrder: [1, 0]).layers.isEmpty)
    }

    @Test("a busca respeita o andamento das duas pontas, e as ferramentas põem, auditam, renderizam e tiram a camada")
    func ferramentas() async throws {
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("camadas-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        try await motor.gravarWAV(try cliques(bpm: 120, batidas: 8), em: pasta.appendingPathComponent("bom.wav"), bits: 24)
        func loop(_ id: String, _ bpm: Double, _ papel: PapelDoLoop = .percussao) -> RecursoDeSom {
            RecursoDeSom(id: id, tipo: .loop, fonte: .pastaDoUsuario, raiz: pasta, caminhoRelativo: "bom.wav", nome: id, pacote: "p", categoria: "Shaker",
                         subcategoria: "", genero: "House", descritores: [], beatCount: 8, compassos: 2, bpmOriginal: bpm, timeSignature: "4/4",
                         papelPadrao: papel, papeisPermitidos: [papel])
        }
        let sons = SonsDoSet(retrato: RetratoDoCatalogo(recursos: [loop("loop:bom", 120), loop("loop:baixo", 120, .baixo), loop("loop:lento", 95)]))
        let base = try plano()
        #expect(Set(sons.buscar(transicao: 0, plano: base, limite: 9).map(\.recurso.id)) == ["loop:bom", "loop:baixo"], "a 95 BPM, B passaria de 1,25")
        let e = AutoMixDJToolExecutor(plan: base, recursos: RecursosDoDJ(sons: sons))
        func chamar(_ nome: String, _ args: JSONValor) async -> String { await e.execute(ChamadaDeFuncao(id: "1", nome: nome, argumentos: args)) }
        let busca = await chamar("search_loops", ["transition_index": 0, "role": "percussao", "tags": ["House"]])
        #expect(busca.contains("loop:bom") && !busca.contains(pasta.path), "\(busca)")
        #expect(await chamar("add_loop_layer", ["transition_index": 0, "sound_id": "loop:nada", "start_beat": 0, "beats": 16]).contains("error"))
        #expect(await chamar("add_loop_layer", ["transition_index": 0, "sound_id": "loop:bom", "start_beat": -40, "beats": 48]).contains("error"))
        #expect(await chamar("add_loop_layer", ["transition_index": 0, "sound_id": "loop:bom", "start_beat": -8, "beats": 24, "fade_in_beats": 4]).contains("ok"))
        #expect(await chamar("add_loop_layer", ["transition_index": 0, "sound_id": "loop:baixo", "start_beat": 0, "beats": 16]).contains("ok"))
        #expect(await chamar("audit_mix", [:]).contains("LOOP_LAYER_BASS"))
        let (loops, avisos) = sons.loopsDoRender(e.workingPlan)
        #expect(Set(loops.map(\.id)) == ["loop:bom", "loop:baixo"] && avisos.isEmpty && !e.workingPlan.layers[0].sha256.isEmpty)
        let sumiu = SonsDoSet(retrato: .vazio).loopsDoRender(e.workingPlan)
        #expect(sumiu.loops.isEmpty && sumiu.avisos.count == 2)
        #expect(await chamar("remove_loop_layer", ["layer_index": 1]).contains("ok"))
        #expect(e.workingPlan.layers.map(\.soundID) == ["loop:bom"])
        let desligado = AutoMixDJToolExecutor(plan: base, opcoes: PlanOptions(allowLoops: false), recursos: RecursosDoDJ(sons: sons))
        let r = await desligado.execute(ChamadaDeFuncao(id: "2", nome: "add_loop_layer",
                                                        argumentos: ["transition_index": 0, "sound_id": "loop:bom", "start_beat": 0, "beats": 16]))
        #expect(r.contains("desligados"))
    }
}
