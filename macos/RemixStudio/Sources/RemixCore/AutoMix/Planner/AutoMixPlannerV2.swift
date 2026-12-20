import Foundation

/// Planejador DJ nativo `v2`: fatos -> ordem -> janelas -> estilo -> variedade -> gramática -> solos.
public final class AutoMixPlannerV2: @unchecked Sendable {
    private let factsCache: FactsCache
    private let stemsNeural: Bool

    public init(factsCache: FactsCache = FactsCache(), stemsNeural: Bool = false) {
        self.factsCache = factsCache
        self.stemsNeural = stemsNeural
    }

    private func relativePath(_ path: String, baseDir: URL?) -> String {
        guard let base = baseDir?.standardizedFileURL.path else { return path }
        let full = URL(fileURLWithPath: path).standardizedFileURL.path
        if full.hasPrefix(base + "/") {
            return String(full.dropFirst(base.count + 1))
        }
        return path
    }

    public func planSet(
        analyses: [AutoMixTrackAnalysis],
        options: PlanOptions = PlanOptions(),
        analysisPaths: [String: String] = [:],
        directives: PlanDirectives? = nil,
        strict: Bool = true
    ) async throws -> PlanOutcome {
        guard !analyses.isEmpty else { throw AutoMixPlanError.emptyTracks }
        try Task.checkCancellation()

        let facts = analyses.map { factsCache.get($0) }
        let order: [Int]
        if let dirOrder = directives?.order, !dirOrder.isEmpty {
            order = try PlanChain.orderedByFiles(facts, orderFiles: dirOrder)
        } else {
            order = AutoMixSequencer.sequence(facts, options: options)
        }
        let tracks = order.map { facts[$0] }
        let chain = try PlanChain.start(tracks: tracks, options: options, directives: directives, strict: strict)

        var decisions: [TransitionDecision] = []
        for idx in 0..<max(0, tracks.count - 1) {
            try Task.checkCancellation()
            let fa = tracks[idx], fb = tracks[idx + 1]
            var choice = directives?.choices[idx]
            let req = chain.request(index: idx)
            var window: WindowDecision
            if let c = choice {
                if let problem = PlanChain.checkChoice(fa, fb, choice: c, minCueInA: req.aFree) {
                    if strict { throw AutoMixPlanError.invalidDirective(index: idx, message: problem) }
                    chain.fallbacks.append((idx, problem))
                    choice = nil
                    window = AutoMixWindows.searchWindows(fa, fb, req)[0].decision
                } else {
                    window = PlanChain.windowFromChoice(fa, fb, choice: c, req: req)
                }
            } else {
                window = AutoMixWindows.searchWindows(fa, fb, req)[0].decision
            }

            let pitchA = chain.pitches[idx]
            let a = fa.analysis, b = fb.analysis
            let effA = a.key.transposed(by: pitchA)
            let keyB = b.key
            let hm0 = harmonicCompatibility(effA, keyB, allowPitchShift: options.allowPitchShift)
            let scale = tempoScaleFor(bpmA: a.bpm, bpmB: b.bpm)
            let swap0 = window.swapBeat ?? (window.beats / 2)
            let deliversDrop = fb.drops.contains(window.cueInB + swap0)
            let allowM = options.allowMashups && (choice?.mashup ?? true)
            let (verdict, hmFinal) = MashupEvaluator.resolvePitch(
                a, b, cueOutA: window.cueOutA, cueInB: window.cueInB, nBeats: window.beats,
                style: choice?.style ?? .bassSwap, pitchA: pitchA, match: hm0,
                allowPitchShift: options.allowPitchShift, bScale: scale, hasLoops: false,
                creativity: options.creativity, neuralStems: stemsNeural,
                deliversDropB: deliversDrop, allowMashups: allowM
            )
            var cam = (choice?.mashup == false) ? hm0.score : (verdict.ok ? hmFinal.score : hm0.score)
            var pitchB = options.allowPitchShift ? ((choice?.mashup == false) ? hm0.pitchShift : (verdict.ok ? hmFinal.pitchShift : hm0.pitchShift)) : 0
            var mashupOK = (choice?.mashup != false) && verdict.ok
            var mashSwap: Int? = mashupOK ? Int(verdict.measures["swap_beat"] ?? Double(swap0)) : nil

            if choice == nil && !mashupOK && stemsNeural && options.allowMashups && options.creativity != .subtle {
                if let ded = MashupEvaluator.findWindow(fa, fb, beats: window.beats, options: options, neuralStems: true, pitchA: pitchA, minCueInA: chain.aFree[idx] ?? 0, sustainUntil: chain.sustainUntil) {
                    window = ded.decision
                    cam = ded.match.score
                    pitchB = options.allowPitchShift ? ded.match.pitchShift : 0
                    mashupOK = true
                    mashSwap = Int(ded.verdict.measures["swap_beat"] ?? Double(window.swapBeat ?? (window.beats / 2)))
                }
            }

            let rf = StyleRules.ruleFacts(fa, fb, window, options: options, pitchA: pitchA, pitchB: pitchB, stemsNeural: stemsNeural, mashupOK: mashupOK)
            let lpA = options.allowLoops ? findBestLoopOut(track: a, cueOut: window.cueOutA, transitionBeats: window.beats, creativity: options.creativity) : nil
            let lpB = options.allowLoops ? findBestLoopIn(track: b, cueIn: window.cueInB, transitionBeats: window.beats, creativity: options.creativity) : nil
            let useMashup = mashupOK && ((choice?.mashup == true) || (choice == nil && options.allowMashups && options.creativity != .subtle))
            let dec = StyleRules.decideStyle(
                ids: ("t\(idx + 1)", "t\(idx + 2)"), fa: fa, fb: fb, window: window, facts: rf, options: options,
                choice: choice, camelotScore: cam, pitchA: pitchA, pitchB: pitchB,
                mashup: useMashup, mashupSwapBeat: mashSwap, loopA: lpA, loopB: lpB
            )
            decisions.append(dec)
            chain.advance(index: idx, window: window, pitchB: pitchB)
        }

        if let last = tracks.last {
            let lastBeats = decisions.last?.window.beats ?? 0
            chain.cueOuts[tracks.count - 1] = PlanChain.lastTrackCueOut(last, lastCueIn: chain.cueIns[tracks.count - 1], lastTrBeats: lastBeats, options: options)
        }

        decisions = StyleRules.enforceVariety(decisions, options: options)
        let compiled = decisions.map { TransitionGrammar.compile($0, options: options) }
        let cues = tracks.indices.map { (chain.cueIns[$0], chain.cueOuts[$0]) }
        let solos = StyleRules.programSolos(tracks: tracks, decisions: decisions, cues: cues, options: options)

        var entries: [TrackEntry] = []
        for (idx, f) in tracks.enumerated() {
            let a = f.analysis
            let anaRef = analysisPaths[a.file].map { relativePath($0, baseDir: options.baseDir) }
            let entry = try TrackEntry(
                id: "t\(idx + 1)",
                file: relativePath(a.file, baseDir: options.baseDir),
                bpm: (a.bpm * 100).rounded() / 100,
                key: a.key.camelot,
                lufs: (a.lufs * 100).rounded() / 100,
                cueIn: chain.cueIns[idx],
                cueOut: chain.cueOuts[idx],
                analysis: anaRef,
                pitchShiftSemitones: chain.pitches[idx],
                fx: solos[idx].fx,
                loops: solos[idx].loops,
                cuts: solos[idx].cuts
            )
            entries.append(entry)
        }

        var notes = [
            "Planejado pelo Motor v2 nativo: \(entries.count) faixas, arco=\(options.energyArc.rawValue), modo=\(options.mixMode.rawValue), criatividade=\(options.creativity.rawValue)."
        ]
        for ct in compiled { notes.append(contentsOf: ct.notes) }

        let master = try AutoMixMasterConfig(
            sampleRate: options.sampleRate,
            targetLUFS: options.targetLUFS,
            truePeakDB: options.truePeakDB,
            energyArc: options.energyArc,
            mixMode: options.mixMode,
            creativity: options.creativity
        )
        let plan = MixPlan(tracks: entries, transitions: compiled.map(\.spec), master: master, notes: notes)
        try plan.validate()
        return PlanOutcome(plan: plan, fallbacks: chain.fallbacks, aFreeBeats: chain.aFree)
    }
}
