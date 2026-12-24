import Foundation
import Testing
@testable import RemixCore

@Suite("Controles dos decks no render do set", .serialized)
struct AutoMixDecksTests {
    private let taxa = 44100
    private let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)

    private func sinal(_ segundos: Int, hz: (Double) -> Double) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: segundos * taxa, taxa: Double(taxa)) { _, canal in
            for i in canal.indices {
                let t = Double(i) / Double(taxa)
                canal[i] = Float(0.08 * sin(2 * .pi * hz(t) * t))
            }
        }
    }

    // Conta passagens ascendentes por zero em meio segundo, longe das costuras.
    private func frequencia(_ canal: [Float], em inicio: Double) -> Int {
        let i0 = Int(inicio * Double(taxa))
        let trecho = i0..<(i0 + taxa / 2)
        return 2 * trecho.count { canal[$0] <= 0 && canal[$0 + 1] > 0 }
    }

    @Test("o vocal de A começa no cue de 12 s e segue o ganho, a rampa e a transposição do deck")
    func stemsNaJanela() async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 32, gainDB: -6)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 126, key: "8A", cueIn: 8, cueOut: 32, pitchShiftSemitones: 1)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .stemVocalBridge, beats: 8,
                                    useStems: true, stemMode: .vocalMashupA)
        var plano = MixPlan(tracks: [a, b], transitions: [tr])
        let grades = try TimelineCompiler.regularGrids(for: plano)
        let voz = try sinal(16) { $0 < 2 ? 330 : 660 }
        let base = try sinal(16) { $0 < 5 ? 0 : 440 }
        let silencio = try sinal(16) { _ in 0 }
        let stems = try await motor.renderizarTransicao(
            plan: plano, index: 0, audioA: silencio, audioB: silencio, gridA: grades[0], gridB: grades[1],
            stemsA: AutoMixDeckStems(vocals: voz, instrumental: base),
            stemsB: AutoMixDeckStems(vocals: voz, instrumental: base), highQuality: false)
        let canal = stems.audio.copiarCanal(0)
        #expect(abs(frequencia(canal, em: 0.25) - 660) <= 4)

        plano.transitions[0].useStems = false
        let referencia = try await motor.renderizarTransicao(
            plan: plano, index: 0, audioA: voz, audioB: base, gridA: grades[0], gridB: grades[1], highQuality: false)
        let original = referencia.audio.copiarCanal(0)
        #expect(canal.count == original.count)
        #expect(zip(canal, original).allSatisfy { abs($0 - $1) < 1e-5 })
    }

    @Test("a transposição de um semitom vale no solo, no loop solo e na transição", arguments: [false, true])
    func tomContinuo(altaQualidade: Bool) async throws {
        let lp = try LoopSpec(atBeat: 2, lengthBeats: 2)
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 12,
                               pitchShiftSemitones: 1, loops: [lp])
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 8)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 4)
        let plano = MixPlan(tracks: [a, b], transitions: [tr])
        let set = try await motor.renderizarSet(
            plan: plano, audios: [sinal(6) { _ in 440 }, sinal(4) { _ in 0 }],
            grids: TimelineCompiler.regularGrids(for: plano), highQuality: altaQualidade)
        let canal = set.audio.copiarCanal(0)
        #expect(canal.count == 9 * taxa)
        for inicio in [0.25, 2.25, 3.25, 5.25] {
            #expect(abs(frequencia(canal, em: inicio) - 466) <= 4)
        }
    }

    @Test("o loop de saída repete na prévia o trecho de A escolhido fora da janela")
    func loopDeSaida() async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 16)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 8)
        let lp = try LoopSpec(atBeat: 2, lengthBeats: 2, repeats: 4, role: .loopOut)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .loopOutBlend, beats: 8, loopA: lp)
        let plano = MixPlan(tracks: [a, b], transitions: [tr])
        let grade = try BeatGrid.regular(bpm: 120, count: 32)
        let previa = try await motor.renderizarTransicao(
            plan: plano, index: 0, audioA: sinal(8) { (1..<2).contains($0) ? 330 : 660 },
            audioB: sinal(4) { _ in 0 }, gridA: grade, gridB: grade, highQuality: false)
        let canal = previa.audio.copiarCanal(0)
        #expect(canal.count == 4 * taxa)
        for inicio in [0.25, 1.25, 2.25, 3.25] {
            #expect(abs(frequencia(canal, em: inicio) - 330) <= 2)
        }
    }

    @Test("a prévia rejeita um loop fora da fonte ou curto demais para o motor")
    func loopInvalido() async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 8)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 8)
        let grade = try BeatGrid.regular(bpm: 120, count: 16)
        let audio = try sinal(4) { _ in 440 }
        for lp in [try LoopSpec(atBeat: 9, lengthBeats: 2), try LoopSpec(atBeat: 0, lengthBeats: 0.0001)] {
            let tr = try TransitionSpec(fromID: "a", toID: "b", style: .loopOutBlend, beats: 4, loopA: lp)
            let plano = MixPlan(tracks: [a, b], transitions: [tr])
            await #expect(throws: ErroDoMotor.self) {
                _ = try await motor.renderizarTransicao(
                    plan: plano, index: 0, audioA: audio, audioB: audio, gridA: grade, gridB: grade, highQuality: false)
            }
        }
    }

    @Test("B repete a entrada e segue sem pular batidas até a retomada do solo", arguments: [120, 240])
    func loopDeEntrada(bpm: Int) async throws {
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 8)
        let b = try TrackEntry(id: "b", file: "b.wav", bpm: Double(bpm), key: "8A", cueIn: bpm / 60, cueOut: bpm / 10)
        let lp = try LoopSpec(atBeat: Double(b.cueIn), lengthBeats: Double(bpm) / 60, repeats: 2, role: .loopIn)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .loopOutBlend, beats: 8, loopB: lp)
        let plano = MixPlan(tracks: [a, b], transitions: [tr])
        let audioB = try sinal(6) { 220 + 110 * floor($0) }
        let set = try await motor.renderizarSet(
            plan: plano, audios: [sinal(4) { _ in 0 }, audioB], grids: TimelineCompiler.regularGrids(for: plano),
            highQuality: false)
        let canal = set.audio.copiarCanal(0)
        #expect(canal.count == 6 * taxa)
        #expect(set.timeline.decks[1].segments.first?.srcEndS == 4)
        for (segundo, hz) in [330, 330, 440, 550, 660].enumerated() {
            #expect(abs(frequencia(canal, em: Double(segundo) + 0.25) - hz) <= 2)
        }
    }

    @Test("trans_gate só atua nas batidas da faixa indicadas, mesmo com cue e corte antes do efeito")
    func efeitoSolo() async throws {
        let fx = try EffectSpec(kind: .transGate, atBeat: 10, durationBeats: 2,
                                params: ["isolate_low": .bool(false), "depth": .double(1)])
        let a = try TrackEntry(id: "a", file: "a.wav", bpm: 120, key: "8A", cueIn: 2, cueOut: 16,
                               fx: [fx], cuts: [BeatCut(startBeat: 4, endBeat: 6)])
        let plano = MixPlan(tracks: [a], transitions: [])
        let set = try await motor.renderizarSet(
            plan: plano, audios: [sinal(8) { _ in 440 }], grids: TimelineCompiler.regularGrids(for: plano), highQuality: false)
        let canal = set.audio.copiarCanal(0)
        func pico(_ s: Double) -> Float {
            let i = Int(s * Double(taxa))
            return canal[i..<(i + taxa / 100)].map(abs).max() ?? 0
        }
        // A batida 10 (5 s na fonte) cai aos 3 s na saída. O gate abre a cada 125 ms.
        #expect(pico(3.28) > 0.05)
        #expect(pico(3.35) < pico(3.28) * 0.1)
        #expect(pico(2.35) > 0.05)
        #expect(pico(4.35) > 0.05)
    }
}
