import Foundation
import Testing
@testable import RemixCore

private func pulsos(bpm: Double, batidas: Int, freq: Double) throws -> AudioNativo {
    let taxa = 44100.0
    let spb = 60.0 / bpm
    let total = Int((Double(batidas) * spb * taxa).rounded())
    return try AudioNativo.construir(canais: 2, amostras: total, taxa: taxa) { _, buf in
        for i in 0..<total {
            let t = Double(i) / taxa
            let naBatida = t.truncatingRemainder(dividingBy: spb)
            buf[i] = Float(0.5 * exp(-naBatida * 22.0) * sin(2.0 * .pi * freq * naBatida))
        }
    }
}

@Suite("Timeline e render do set no motor (ABI 11)", .serialized)
struct TimelineNoMotorTests {
    @Test("faixa sem tempo sozinho entre duas transições falha com a mensagem do motor")
    func soloNegativo() throws {
        let a = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 16)
        let b = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 16)
        let c = try TrackEntry(id: "c", file: "/m/c.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 16)
        // b gasta 12 batidas na entrada e 12 na saída dentro de 16: não sobra solo.
        let t1 = try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 12)
        let t2 = try TransitionSpec(fromID: "b", toID: "c", style: .crossfade, beats: 12)
        let plano = MixPlan(tracks: [a, b, c], transitions: [t1, t2])
        #expect(throws: ErroDoMotor.self) {
            _ = try TimelineCompiler.compile(plan: plano, grids: TimelineCompiler.regularGrids(for: plano), sampleRate: 44100)
        }
    }

    @Test("o número de grades precisa bater com o de faixas")
    func gradesDeMenos() throws {
        let a = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 32)
        let b = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 32)
        let plano = MixPlan(tracks: [a, b], transitions: [try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 8)])
        #expect(throws: TimelineError.self) {
            _ = try TimelineCompiler.compile(plan: plano, grids: [try BeatGrid.regular(bpm: 120, count: 64)], sampleRate: 44100)
        }
    }

    @Test("a transição com stems usa vocal e instrumental e muda o áudio")
    func transicaoComStems() async throws {
        let a = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 120, key: "8A", lufs: -14, cueIn: 0, cueOut: 32)
        let b = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 120, key: "8A", lufs: -14, cueIn: 0, cueOut: 32)
        let comStems = try TransitionSpec(fromID: "a", toID: "b", style: .stemVocalBridge, beats: 8, useStems: true,
                                          stemMode: .vocalDuckA, swapBeat: 4)
        let semStems = try TransitionSpec(fromID: "a", toID: "b", style: .stemVocalBridge, beats: 8, swapBeat: 4)
        let audioA = try pulsos(bpm: 120, batidas: 32, freq: 60)
        let audioB = try pulsos(bpm: 120, batidas: 32, freq: 70)
        let vocal = try pulsos(bpm: 120, batidas: 32, freq: 880)
        let inst = try pulsos(bpm: 120, batidas: 32, freq: 90)
        let grade = try BeatGrid.regular(bpm: 120, count: 64)
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 64)
        let stems = AutoMixDeckStems(vocals: vocal, instrumental: inst)

        let base = try await motor.renderizarTransicao(plan: MixPlan(tracks: [a, b], transitions: [semStems]), index: 0,
                                                       audioA: audioA, audioB: audioB, gridA: grade, gridB: grade, highQuality: false)
        let com = try await motor.renderizarTransicao(plan: MixPlan(tracks: [a, b], transitions: [comStems]), index: 0,
                                                      audioA: audioA, audioB: audioB, gridA: grade, gridB: grade,
                                                      stemsA: stems, stemsB: stems, highQuality: false)
        #expect(com.audio.copiarCanal(0).allSatisfy { $0.isFinite })
        #expect(com.audio.copiarCanal(0) != base.audio.copiarCanal(0))
        #expect(com.truePeakDB <= -1.0 + 0.25)
    }
}
