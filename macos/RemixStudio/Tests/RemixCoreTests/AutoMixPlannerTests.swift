import Foundation
import Testing
@testable import RemixCore

private func makeSyntheticAnalysis(
    file: String,
    bpm: Double,
    key: MusicalKey,
    beats: Int = 128,
    energy: Double = 0.6,
    vocalRatio: Double = 0.1,
    drums: Double = 0.7,
    dropBeat: Int? = nil,
    lufs: Double = -11.0
) throws -> AutoMixTrackAnalysis {
    let grid = try BeatGrid.regular(bpm: bpm, count: beats)
    let chroma: [[Float]] = (0..<12).map { p in
        let val: Float = (p == key.tonic || p == (key.tonic + 7) % 12) ? 1.0 : 0.1
        return [Float](repeating: val, count: beats)
    }
    let rms: [Float] = (0..<beats).map { b in
        if let d = dropBeat, b >= d && b < d + 32 { return Float(energy * 1.35) }
        return Float(energy * 0.8)
    }
    let profile = try BeatSpectralProfile(
        rms: rms,
        lowDB: [Float](repeating: -8.0, count: beats),
        midDB: [Float](repeating: -10.0, count: beats),
        highDB: [Float](repeating: -14.0, count: beats),
        peak: rms.map { min(1.0, $0 * 1.2) },
        centroid: [Float](repeating: 1500.0, count: beats),
        flatness: [Float](repeating: 0.1, count: beats),
        percussiveRatio: [Float](repeating: Float(drums), count: beats),
        vocalActivity: (0..<beats).map { b in (b % 32 < Int(vocalRatio * 32)) ? Float(0.8) : Float(0.05) },
        chroma: chroma,
        mfcc: Array(repeating: [Float](repeating: 0.0, count: beats), count: 13)
    )
    var sections: [AutoMixSection] = [
        try AutoMixSection(startBeat: 0, endBeat: 32, label: .intro, energy: energy * 0.6),
        try AutoMixSection(startBeat: 32, endBeat: max(64, beats - 32), label: dropBeat != nil ? .drop : .verse, energy: energy),
        try AutoMixSection(startBeat: max(64, beats - 32), endBeat: beats, label: .outro, energy: energy * 0.5),
    ]
    if let d = dropBeat, d >= 32 && d + 32 < beats {
        sections = [
            try AutoMixSection(startBeat: 0, endBeat: d - 16, label: .intro, energy: energy * 0.5),
            try AutoMixSection(startBeat: d - 16, endBeat: d, label: .buildup, energy: energy * 0.8),
            try AutoMixSection(startBeat: d, endBeat: d + 32, label: .drop, energy: min(1.0, energy * 1.3)),
            try AutoMixSection(startBeat: d + 32, endBeat: beats, label: .outro, energy: energy * 0.5),
        ]
    }
    let risers: [[Int]] = dropBeat.map { [[max(0, $0 - 8), $0]] } ?? []
    return AutoMixTrackAnalysis(
        file: file, grid: grid, duration: grid.time(atBeat: Double(beats)),
        key: key, keyConfidence: 0.9, lufs: lufs, truePeakDB: -1.0, profile: profile,
        hits: dropBeat.map { [$0] } ?? [], risers: risers, drop: dropBeat,
        sections: sections,
        loopCandidates: [
            try LoopCandidate(startBeat: max(0, beats - 32), lengthBeats: 8, kind: .instrumentalGroove, score: 0.9, vocalMean: 0.05, energy: 0.6),
        ],
        embedding: [energy, Double(key.tonic) / 12.0, bpm / 140.0, drums],
        phraseBoundaries: stride(from: 0, to: beats, by: 16).map { $0 }
    )
}

@Suite("AutoMix Planner v2")
struct AutoMixPlannerTests {
    @Test("Sequencer Held-Karp (<=12) encontra o ótimo exato e heurística (>12) ordena sem repetição")
    func sequencerExactAndHeuristic() throws {
        // 5 faixas para testar Held-Karp contra força bruta (120 permutações)
        let small: [AutoMixTrackAnalysis] = [
            try makeSyntheticAnalysis(file: "/m/1.wav", bpm: 128, key: try MusicalKey.parse("9A"), energy: 0.7),
            try makeSyntheticAnalysis(file: "/m/2.wav", bpm: 120, key: try MusicalKey.parse("8A"), energy: 0.35),
            try makeSyntheticAnalysis(file: "/m/3.wav", bpm: 132, key: try MusicalKey.parse("10A"), energy: 0.95),
            try makeSyntheticAnalysis(file: "/m/4.wav", bpm: 124, key: try MusicalKey.parse("8A"), energy: 0.55),
            try makeSyntheticAnalysis(file: "/m/5.wav", bpm: 122, key: try MusicalKey.parse("9A"), energy: 0.45),
        ]
        let factsSmall = small.map { buildTrackFacts($0) }
        let opts = PlanOptions(energyArc: .warmupPeakCooldown)
        let dpOrder = AutoMixSequencer.sequence(factsSmall, options: opts)
        #expect(Set(dpOrder) == Set(0..<5))
        let dpCost = AutoMixSequencer.orderCost(factsSmall, order: dpOrder, options: opts)

        // Força bruta sobre todas as permutações
        func permutations(_ arr: [Int]) -> [[Int]] {
            if arr.count <= 1 { return [arr] }
            var out: [[Int]] = []
            for i in arr.indices {
                var rest = arr
                let head = rest.remove(at: i)
                for tail in permutations(rest) { out.append([head] + tail) }
            }
            return out
        }
        let bestBrute = permutations(Array(0..<5))
            .map { AutoMixSequencer.orderCost(factsSmall, order: $0, options: opts) }
            .min()!
        #expect(abs(dpCost - bestBrute) < 1e-9)

        // 14 faixas para testar heurística (2-opt + Or-opt)
        let large = try (0..<14).map { i in
            try makeSyntheticAnalysis(
                file: "/m/l\(i).wav",
                bpm: 118.0 + Double((i * 7) % 15),
                key: try MusicalKey.parse("\((i % 12) + 1)A"),
                energy: 0.3 + 0.05 * Double(i)
            )
        }
        let largeOrder = AutoMixSequencer.sequence(large.map { buildTrackFacts($0) }, options: opts)
        #expect(largeOrder.count == 14)
        #expect(Set(largeOrder) == Set(0..<14))
    }

    @Test("Gramática compila todos os 11 estilos com curvas válidas e variedade evita 3 seguidos")
    func grammarAndVariety() throws {
        let a = try makeSyntheticAnalysis(file: "/m/a.wav", bpm: 124, key: try MusicalKey.parse("8A"), dropBeat: 64)
        let b = try makeSyntheticAnalysis(file: "/m/b.wav", bpm: 124, key: try MusicalKey.parse("8A"), dropBeat: 48)
        let fa = buildTrackFacts(a), fb = buildTrackFacts(b)
        let opts = PlanOptions(useStems: true, allowLoops: true, allowMashups: false)
        let win = WindowDecision(cueOutA: 128, cueInB: 32, beats: 16, archetype: "outro_x_intro", vocalOverlap: 0.05, harmonicClash: 0.1, tivSimilarity: 0.85, energyJump: 0.05, score: 0.9, swapBeat: 8, phraseLevel: 8)
        let rf = StyleRules.ruleFacts(fa, fb, win, options: opts, stemsNeural: true)

        for style in TransitionStyle.allCases {
            let dec = TransitionDecision(ids: ("t1", "t2"), window: win, facts: rf, style: style, rule: StyleDecision(style: style, ruleID: "test", reason: "teste"), origin: .rule, mashup: false, pitchA: 0, pitchB: 0, camelotScore: 1.0, loopA: nil, loopB: nil, mashupSwapBeat: nil)
            let ct = TransitionGrammar.compile(dec, options: opts)
            #expect(ct.spec.style == style)
            #expect(ct.spec.curves != nil)
            #expect(ct.spec.curves!.u.count == TransitionGrammar.nPoints)
            #expect(ct.spec.beats == 16)
        }

        let d0 = TransitionDecision(ids: ("t1", "t2"), window: win, facts: rf, style: .bassSwap, rule: StyleDecision(style: .bassSwap, ruleID: "default", reason: "padrão"), origin: .rule, mashup: false, pitchA: 0, pitchB: 0, camelotScore: 1.0, loopA: nil, loopB: nil, mashupSwapBeat: nil)
        let varied = StyleRules.enforceVariety([d0, d0, d0], options: opts)
        #expect(varied[0].style == .bassSwap)
        #expect(varied[1].style == .bassSwap)
        #expect(varied[2].style != .bassSwap)
        #expect(varied[2].origin == .variety)
    }

    @Test("StyleLearner Bradley-Terry converge acima de 0.70 e persiste em JSONL")
    func styleLearnerConvergenceAndPersistence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("automix_sl_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let z = StylePreferenceFeatures.encode(stretchCost: 0.01, vocalOverlap: 0.02, percAvg: 0.6, energyJump: 0.05, hasLoopOut: true, camelotScore: 0.95)
        let learner = StyleLearner(trainingDir: dir)
        #expect(learner.currentModel().isEmpty)
        #expect(learner.currentModel().decide(features: z, ruleStyle: .bassSwap) == .bassSwap)

        // 3 votos consistentes a favor de filter_sweep sobre bass_swap
        for _ in 0..<3 {
            learner.recordVote(winner: .filterSweep, loser: .bassSwap, features: z, window: "t1->t2")
        }
        let model = learner.currentModel()
        let prob = model.winProbability(.filterSweep, over: .bassSwap, features: z)
        #expect(prob > StylePreferenceModel.overrideProbability)
        #expect(model.shouldOverride(candidate: .filterSweep, ruleStyle: .bassSwap, features: z))
        #expect(model.decide(features: z, ruleStyle: .bassSwap) == .filterSweep)
        // Nunca troca por um estilo sem comparação direta
        #expect(model.decide(features: z, ruleStyle: .dropSwap) == .dropSwap)

        // Recarrega do disco e confirma persistência
        let reloaded = StyleLearner(trainingDir: dir)
        #expect(reloaded.currentStats().votes == 3)
        #expect(reloaded.currentModel().decide(features: z, ruleStyle: .bassSwap) == .filterSweep)
    }

    @Test("AutoMixPlannerV2 gera MixPlan válido e MixPlanEditor + UndoStack editam/desfazem")
    func plannerAndEditorEndToEnd() async throws {
        let tracks = [
            try makeSyntheticAnalysis(file: "/m/t1.wav", bpm: 124, key: try MusicalKey.parse("8A"), beats: 192, energy: 0.45, dropBeat: 64),
            try makeSyntheticAnalysis(file: "/m/t2.wav", bpm: 125, key: try MusicalKey.parse("9A"), beats: 192, energy: 0.70, dropBeat: 48),
            try makeSyntheticAnalysis(file: "/m/t3.wav", bpm: 126, key: try MusicalKey.parse("9A"), beats: 192, energy: 0.55),
        ]
        let planner = AutoMixPlannerV2()
        let outcome = try await planner.planSet(
            analyses: tracks,
            options: PlanOptions(energyArc: .warmupPeakCooldown, mixMode: .club, dryRun: true)
        )
        let plan = outcome.plan
        #expect(plan.master.engine == "v2")
        #expect(plan.tracks.count == 3)
        #expect(plan.transitions.count == 2)
        try plan.validate()

        // Edição + undo/redo
        var undo = UndoStack<MixPlan>()
        undo.record(previous: plan)
        let edited = try MixPlanEditor.editTransition(
            plan, index: 0, request: DressRequest(style: .filterSweep, beats: 16)
        )
        #expect(edited.transitions[0].style == .filterSweep)
        #expect(edited.transitions[0].beats == 16)
        let undone = undo.undo(current: edited)
        #expect(undone == plan)
        let redone = undo.redo(current: undone!)
        #expect(redone == edited)

        // Reordenação
        let reordered = try MixPlanEditor.reorderTracks(plan, newOrder: [2, 0, 1])
        #expect(reordered.tracks.map(\.id) == [plan.tracks[2].id, plan.tracks[0].id, plan.tracks[1].id])
    }
}
