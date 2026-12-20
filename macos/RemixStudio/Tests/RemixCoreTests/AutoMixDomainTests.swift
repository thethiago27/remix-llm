import Foundation
import Testing
@testable import RemixCore

@Suite("AutoMix Domain")
struct AutoMixDomainTests {
    /// Quadratura de Simpson composta para ∫_0^phi (60 / B(s)) ds.
    private func simpson(_ ramp: TempoRamp, phi: Double, steps: Int = 10_000) -> Double {
        let n = steps % 2 == 0 ? steps : steps + 1
        let h = phi / Double(n)
        var acc = 60.0 / ramp.bpm(atBeat: 0.0) + 60.0 / ramp.bpm(atBeat: phi)
        for i in 1..<n {
            let x = Double(i) * h
            let w: Double = (i % 2 == 0) ? 2.0 : 4.0
            acc += w * (60.0 / ramp.bpm(atBeat: x))
        }
        return acc * h / 3.0
    }

    @Test("TempoRamp coincide com quadratura numérica (Simpson < 1e-8) e é exatamente inversível")
    func tempoRampAnalitico() throws {
        let casos: [(Double, Double, Double, RampCurve)] = [
            (120, 120, 16, .constant),
            (120, 132, 16, .linear),
            (132, 120, 16, .linear),
            (118, 128, 32, .sCurve),
            (140, 122, 16, .sCurve),
        ]
        for (b0, b1, beats, curve) in casos {
            let r = try TempoRamp(bpmStart: b0, bpmEnd: b1, beats: beats, curve: curve)
            for frac in [0.0, 0.15, 0.37, 0.5, 0.78, 1.0] {
                let phi = frac * beats
                let t = r.time(atBeat: phi)
                let num = phi == 0 ? 0.0 : simpson(r, phi: phi)
                #expect(abs(t - num) < 1e-8, "curve=\(curve) \(b0)->\(b1) phi=\(phi): |\(t) - \(num)|")
                let inv = r.beat(atTime: t)
                #expect(abs(inv - phi) < 1e-9, "inversa falhou: \(inv) vs \(phi)")
            }
            if curve == .sCurve {
                let exato = 60.0 * beats / sqrt(b0 * b1)
                #expect(abs(r.duration - exato) < 1e-9)
            }
        }
    }

    @Test("BeatGrid: inversibilidade, regularização, half/double tempo e snaps")
    func beatGridOperacoes() throws {
        let g = try BeatGrid.regular(bpm: 125.0, count: 64, offset: 0.25)
        #expect(abs(g.bpm - 125.0) < 1e-9)
        for b in [0.0, 3.5, 16.0, 31.25, 63.0] {
            #expect(abs(g.beat(atTime: g.time(atBeat: b)) - b) < 1e-9)
        }
        #expect(g.snapToBar(5.2, direction: .nearest) == 4)
        #expect(g.snapToBar(5.2, direction: .ceil) == 8)
        #expect(g.snapToPhrase(18.0, phraseBars: 4) == 16)
        #expect(g.phraseBoundaries(phraseBars: 8).first == 0)

        let half = try g.halfTempo()
        #expect(abs(half.bpm - 62.5) < 1e-9)
        let dbl = g.doubleTempo()
        #expect(abs(dbl.bpm - 250.0) < 1e-9)

        // Jitter + outlier
        var noisy = g.times
        noisy[20] += 0.08
        for i in 0..<noisy.count where i % 3 == 0 && i != 20 {
            noisy[i] += 0.01
        }
        let gNoisy = try BeatGrid(times: noisy, downbeats: g.downbeats)
        let reg = gNoisy.regularized()
        #expect(abs(reg.times[20] - g.times[20]) < 0.015)
    }

    @Test("Harmony: 24 tonalidades Camelot, compatibilidade, Tonnetz, TIV e ERB")
    func harmonyMatematica() throws {
        for n in 1...12 {
            for l in ["A", "B"] {
                let k = try MusicalKey.parse("\(n)\(l)")
                #expect(k.camelot == "\(n)\(l)")
                let roundTrip = try MusicalKey.parse(k.name)
                #expect(roundTrip == k)
            }
        }
        let am = try MusicalKey.parse("8A")
        let cm = try MusicalKey.parse("8B")
        let em = try MusicalKey.parse("9A")
        #expect(harmonicCompatibility(am, am).relation == "exact")
        #expect(harmonicCompatibility(am, cm).relation == "relative")
        #expect(harmonicCompatibility(am, em).relation == "adjacent_fifth")

        // +1 semitom (8A -> 3A) sugere pitchShift -1 para bater exato em 8A
        let bbm = am.transposed(by: 1)
        let m = harmonicCompatibility(am, bbm, allowPitchShift: true)
        #expect(m.pitchShift == -1)

        var c1 = Array(repeating: 0.0, count: 12); c1[0] = 1.0  // C
        var c2 = Array(repeating: 0.0, count: 12); c2[1] = 1.0  // C# (segunda menor)
        var c3 = Array(repeating: 0.0, count: 12); c3[7] = 1.0  // G (quinta justa)
        #expect(tonnetzDistance(c1, c1) == 0.0)
        #expect(abs(tivBeatwiseSimilarity(c1, c1) - 1.0) < 1e-9)
        #expect(erbRoughnessProxy(c1, c2) > erbRoughnessProxy(c1, c3))
    }

    @Test("SetMath: distância BPM com half/double-time e arcos de energia")
    func setMath() {
        #expect(abs(effectiveBPMDistance(bpmA: 124, bpmB: 124)) < 1e-12)
        #expect(abs(effectiveBPMDistance(bpmA: 124, bpmB: 62) - 0.04) < 1e-9)
        #expect(bpmCompatibility(bpmA: 124, bpmB: 124) == 1.0)
        for arc in EnergyArc.allCases {
            let curve = targetEnergyCurve(count: 8, arc: arc)
            #expect(curve.count == 8)
            #expect(curve.allSatisfy { $0 >= 0.0 && $0 <= 1.0 })
        }
    }

    @Test("MixPlan faz round-trip fiel em JSON, com chaves snake_case")
    func mixPlanRoundTrip() throws {
        let fx = try EffectSpec(
            kind: .echoOut,
            atBeat: 124.0,
            durationBeats: 4.0,
            params: ["subdivision": .double(0.75), "wet_only": .bool(false), "divisions": .array([.double(0.5), .double(0.25)])]
        )
        let loop = try LoopSpec(atBeat: 96.0, lengthBeats: 4.0, repeats: 4, mode: .rampHPF, role: .loopOut)
        let cut = try BeatCut(startBeat: 48, endBeat: 64, reason: "encurtar verso")
        let t1 = try TrackEntry(
            id: "faixa_1", file: "/musicas/um.wav", bpm: 124.0, key: "8A",
            lufs: -11.5, cueIn: 0, cueOut: 192, gainDB: -0.5, fx: [fx], loops: [loop], cuts: [cut]
        )
        let t2 = try TrackEntry(
            id: "faixa_2", file: "/musicas/dois.wav", bpm: 126.0, key: "9A",
            lufs: -12.0, cueIn: 0, cueOut: 200, pitchShiftSemitones: 0
        )
        let tr = try TransitionSpec(
            fromID: "faixa_1", toID: "faixa_2", style: .bassSwap, beats: 16,
            tempoRamp: .sCurve, useStems: true, stemMode: .vocalDuckA,
            fxOut: fx, curves: .bassSwapTemplate(points: 5), metrics: ["score": 94.5], swapBeat: 8
        )
        let plan = MixPlan(tracks: [t1, t2], transitions: [tr], notes: ["Set de teste"])
        try plan.validate()

        // JSON round-trip
        let jsonData = try JSONEncoder().encode(plan)
        let fromJSON = try JSONDecoder().decode(MixPlan.self, from: jsonData)
        #expect(fromJSON == plan)

        // As chaves no disco e no roteiro são snake_case
        let texto = String(decoding: jsonData, as: UTF8.self)
        #expect(texto.contains("\"from\"") && texto.contains("\"cue_in\"") && texto.contains("\"use_stems\""))
    }
}
