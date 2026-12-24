import Foundation

public enum AutoMixWindows {
    public static let vocalActive = 0.35
    public static let vocalClashMaxBeats = 8
    public static let dropSustainBeats = 32
    public static let minSoloBeats = 16

    private static let wPhrase = 0.25
    private static let wTIV = 0.20
    private static let wVocalClash = 0.25
    private static let wEnergy = 0.15
    private static let wRhythm = 0.10
    private static let wSoloPacing = 0.05

    private static let archBonus: [CreativityLevel: [String: Double]] = [
        .subtle: [
            "outro_x_intro": 0.08, "drop_outro_x_buildup_drop": 0.07,
            "drop_x_intro_buildup": 0.05, "drop_x_drop": 0.02,
        ],
        .club: [
            "drop_outro_x_buildup_drop": 0.14, "drop_x_intro_buildup": 0.10,
            "drop_x_drop": 0.09, "outro_x_intro": 0.06,
        ],
        .festival: [
            "drop_outro_x_buildup_drop": 0.20, "drop_x_drop": 0.17,
            "drop_x_intro_buildup": 0.10, "outro_x_intro": 0.03,
        ],
    ]

    private static func lengthTable(_ mode: MixMode) -> (normal: [Int], short: [Int], cut: [Int]) {
        switch mode {
        case .full: return ([64, 32, 16], [16, 8], [8, 4])
        case .club: return ([32, 64, 16, 8], [16, 8], [8, 4])
        case .quickMix: return ([16, 8, 32], [8], [8, 4])
        case .festival: return ([16, 8, 32, 4], [8, 4], [4])
        }
    }

    public static func allowedLengths(_ fa: TrackFacts, _ fb: TrackFacts, options: PlanOptions) -> [Int] {
        let bpb = max(1, fa.beatsPerBar)
        let maxPossible = min(fa.nBeats / 3, fb.nBeats / 3)
        let maxBeats = max(bpb, (maxPossible / bpb) * bpb)
        if let req = options.transitionBeats {
            let snapped = max(bpb, Int((Double(req) / Double(bpb)).rounded()) * bpb)
            return [min(snapped, maxBeats)]
        }
        let scale = tempoScaleFor(bpmA: fa.analysis.bpm, bpmB: fb.analysis.bpm)
        let cost = transitionStretchCost(bpmA: fa.analysis.bpm, bpmB: fb.analysis.bpm * scale)
        let tbl = lengthTable(options.mixMode)
        let raw = cost > stretchCostCut ? tbl.cut : (cost > stretchCostShort ? tbl.short : tbl.normal)
        let shortCap = min(fa.nBeats, fb.nBeats) < 80 ? 16 : 64
        let cap = min(maxBeats, shortCap)
        let valid = raw.filter { $0 <= cap && $0 % bpb == 0 && $0 >= max(4, bpb) }
        return valid.isEmpty ? [max(4, min(cap, bpb))] : valid
    }

    public static func defaultSwap(length: Int, beatsPerBar: Int = 4) -> Int {
        let bpb = max(1, beatsPerBar)
        let half = max(bpb, ((length / 2) / bpb) * bpb)
        if half > 0 && half < length { return half }
        return max(1, min(length - 1, length / 2))
    }

    private static func nextRoom(_ length: Int, _ req: WindowRequest) -> Int {
        req.bIsLast ? 0 : length
    }

    private static func exitOK(_ fa: TrackFacts, exitBeat: Int, length: Int, req: WindowRequest, minSolo: Int) -> Bool {
        let start = exitBeat - length
        var floor = req.aFree + min(minSolo, max(0, fa.nBeats - req.aFree - length))
        if let sust = req.sustainUntil { floor = max(floor, sust) }
        return floor <= start && exitBeat <= fa.nBeats
    }

    private static func entryOK(_ fb: TrackFacts, entryBeat: Int, length: Int, req: WindowRequest) -> Bool {
        entryBeat >= 0 && entryBeat + length + 4 + nextRoom(length, req) <= fb.nBeats
    }

    private static func swapFor(_ fb: TrackFacts, entryBeat: Int, length: Int, req: WindowRequest) -> Int? {
        let inside = fb.drops.filter { $0 >= entryBeat && $0 <= entryBeat + length }
        if inside.isEmpty { return defaultSwap(length: length, beatsPerBar: fb.beatsPerBar) }
        if inside.count > 1 { return nil }
        let swap = inside[0] - entryBeat
        let room = fb.nBeats - inside[0] >= dropSustainBeats + nextRoom(length, req)
        return (swap >= 4 && swap <= length - 4 && room) ? swap : nil
    }

    private static func sectionAt(_ track: AutoMixTrackAnalysis, beat: Int) -> AutoMixSectionLabel {
        guard !track.sections.isEmpty else { return .verse }
        let b = max(0, beat)
        for sec in track.sections where sec.startBeat <= b && b < sec.endBeat {
            return sec.label
        }
        return b >= track.sections.last!.endBeat ? track.sections.last!.label : track.sections.first!.label
    }

    private static func archetypeFor(_ fa: TrackFacts, _ fb: TrackFacts, cueOutA: Int, cueInB: Int, length: Int, swap: Int) -> (String, Bool) {
        let deliversDrop = fb.drops.contains(cueInB + swap)
        let secA = sectionAt(fa.analysis, beat: max(0, cueOutA - max(1, length / 2)))
        let secAStart = sectionAt(fa.analysis, beat: max(0, cueOutA - length))
        let secBIn = sectionAt(fb.analysis, beat: cueInB)
        let secBMid = sectionAt(fb.analysis, beat: min(max(0, fb.nBeats - 1), cueInB + max(0, length / 2)))
        if deliversDrop {
            return (secA == .drop ? "drop_x_drop" : "drop_outro_x_buildup_drop", true)
        }
        let aFromDrop = (secA == .drop || secAStart == .drop || fa.drops.contains { d in
            d <= cueOutA - max(1, length / 2) && cueOutA <= d + 64
        })
        if aFromDrop && (secBIn == .intro || secBIn == .buildup || secBIn == .verse || secBMid == .intro || secBMid == .buildup) {
            return ("drop_x_intro_buildup", false)
        }
        return ("outro_x_intro", false)
    }

    public struct WindowMeasurement: Sendable {
        public let cueOutA: Int
        public let cueInB: Int
        public let beats: Int
        public let clashBeats: Int
        public let vocalOverlap: Double
        public let tiv: Double
        public let harmonicClash: Double
        public let rhythm: Double
        public let luJump: Double
        public let energyJump: Double
        public let archetype: String
        public let deliversDrop: Bool
        /// Quanto a passagem esvazia, em dB (`RegrasDeSom.quedaDaJanela`).
        public let levelDip: Double
    }

    public static func measureWindow(
        _ fa: TrackFacts,
        _ fb: TrackFacts,
        cueOutA: Int,
        cueInB: Int,
        length: Int,
        pitchA: Int,
        pitchB: Int = 0,
        swap: Int? = nil
    ) -> WindowMeasurement {
        let a0 = cueOutA - length
        let b0 = cueInB
        let m = max(0, length)
        let clashBeats: Int
        let vocalOverlap: Double
        let tiv: Double
        let harmClash: Double
        let rhythm: Double
        if m > 0 && fa.nBeats > 0 && fb.nBeats > 0 {
            let idxA = clampedIndices(n: fa.nBeats, start: a0, length: m)
            let idxB = clampedIndices(n: fb.nBeats, start: b0, length: m)
            var clashes = 0
            var ovSum = 0.0
            for j in 0..<m {
                let va = fa.vocal[idxA[j]]
                let vb = fb.vocal[idxB[j]]
                if va >= vocalActive && vb >= vocalActive { clashes += 1 }
                ovSum += va * vb
            }
            clashBeats = clashes
            vocalOverlap = ovSum / Double(m)
            let tt = fastTIVAndTonnetz(fa, fb, indicesA: idxA, indicesB: idxB, pitchA: pitchA, pitchB: pitchB)
            tiv = tt.tiv
            harmClash = tt.harmonicClash
            rhythm = fastRhythm(fa, fb, indicesA: idxA, indicesB: idxB)
        } else {
            clashBeats = 0; vocalOverlap = 0; tiv = 0.7; harmClash = 0.3; rhythm = 0.5
        }
        let luJump = localLURange(fb, start: b0, end: b0 + length) - localLURange(fa, start: a0, end: a0 + length)
        let eA = meanRange(fa.cumEnergy, start: a0, end: a0 + length)
        let eB = meanRange(fb.cumEnergy, start: b0, end: b0 + length)
        let swapVal = swap ?? defaultSwap(length: length, beatsPerBar: fb.beatsPerBar)
        let (arch, delivers) = archetypeFor(fa, fb, cueOutA: cueOutA, cueInB: cueInB, length: length, swap: swapVal)
        return WindowMeasurement(
            cueOutA: cueOutA, cueInB: cueInB, beats: length,
            clashBeats: clashBeats, vocalOverlap: vocalOverlap, tiv: tiv,
            harmonicClash: harmClash, rhythm: rhythm, luJump: luJump,
            energyJump: eB - eA, archetype: arch, deliversDrop: delivers,
            levelDip: RegrasDeSom.quedaDaJanela(fa.analysis, cueOut: cueOutA, fb.analysis, cueIn: cueInB, batidas: length)
        )
    }

    private static func targetSoloA(_ fa: TrackFacts, _ req: WindowRequest) -> Double {
        let na = Double(fa.nBeats)
        switch req.options.mixMode {
        case .festival: return 56.0
        case .quickMix: return 72.0
        case .full: return max(64.0, na * 0.85)
        case .club: return max(80.0, na * 0.68)
        }
    }

    public static func scoreWindow(_ fa: TrackFacts, _ m: WindowMeasurement, swap: Int, phraseLevel: Int, req: WindowRequest) -> ScoredWindow {
        let plNorm = phraseLevel >= 8 ? 1.0 : (phraseLevel >= 4 ? 0.6 : 0.0)
        let energyTerm = max(0.0, 1.0 - abs(m.luJump - req.targetEnergyDeltaLU) / 8.0)
        let targetSolo = targetSoloA(fa, req)
        let soloActual = max(0.0, Double(m.cueOutA - req.aFree))
        let pacingTerm = max(0.0, 1.0 - abs(soloActual - targetSolo) / max(32.0, targetSolo))
        let archTerm = archBonus[req.options.creativity]?[m.archetype] ?? 0.05
        let swapPen = m.deliversDrop ? 0.30 * abs(Double(swap) / max(1.0, Double(m.beats)) - 0.5) : 0.0
        let vazio = min(0.4, 0.1 * max(0, m.levelDip - RegrasDeSom.quedaToleradaNaEscolhaDB))
        let lenBonus: Double
        if let first = req.lengths.first, m.beats == first { lenBonus = 0.03 }
        else if req.lengths.count > 1, m.beats == req.lengths[1] { lenBonus = 0.015 }
        else { lenBonus = 0.0 }

        let score = wPhrase * plNorm + wTIV * m.tiv - wVocalClash * (Double(m.clashBeats) / Double(vocalClashMaxBeats))
            + archTerm + wEnergy * energyTerm + wRhythm * m.rhythm + wSoloPacing * pacingTerm
            + lenBonus - swapPen - vazio

        let dec = WindowDecision(
            cueOutA: m.cueOutA, cueInB: m.cueInB, beats: m.beats,
            archetype: m.archetype, vocalOverlap: m.vocalOverlap, harmonicClash: m.harmonicClash,
            tivSimilarity: m.tiv, energyJump: m.energyJump, score: score,
            swapBeat: swap, phraseLevel: phraseLevel
        )
        return ScoredWindow(
            decision: dec, clashBeats: m.clashBeats,
            measures: [
                "phrase_norm": plNorm, "tiv": m.tiv, "clash_beats": Double(m.clashBeats),
                "archetype_bonus": archTerm, "energy_term": energyTerm,
                "rhythm": m.rhythm, "pacing": pacingTerm, "lu_jump": m.luJump, "level_dip": m.levelDip,
            ]
        )
    }

    private static func selectCandidates(_ points: [PhrasePoint], cumVocal: [Double], isExit: Bool, length: Int) -> [PhrasePoint] {
        let byPhrase = points.sorted {
            if $0.level != $1.level { return $0.level > $1.level }
            return isExit ? ($0.beat > $1.beat) : ($0.beat < $1.beat)
        }.prefix(8)
        let byVocal = points.sorted {
            let va = isExit ? meanRange(cumVocal, start: $0.beat - length, end: $0.beat) : meanRange(cumVocal, start: $0.beat, end: $0.beat + length)
            let vb = isExit ? meanRange(cumVocal, start: $1.beat - length, end: $1.beat) : meanRange(cumVocal, start: $1.beat, end: $1.beat + length)
            if abs(va - vb) > 1e-9 { return va < vb }
            return $0.level > $1.level
        }.prefix(4)
        var seen = Set<Int>()
        var out: [PhrasePoint] = []
        for p in Array(byPhrase) + Array(byVocal) where seen.insert(p.beat).inserted {
            out.append(p)
        }
        return out
    }

    private static func scoreGridPairs(_ fa: TrackFacts, _ fb: TrackFacts, _ req: WindowRequest, minSolo: Int) -> [ScoredWindow] {
        var scored: [ScoredWindow] = []
        for length in req.lengths {
            let exits = fa.lattice.filter { exitOK(fa, exitBeat: $0.beat, length: length, req: req, minSolo: minSolo) }
            let entries = fb.lattice.filter { entryOK(fb, entryBeat: $0.beat, length: length, req: req) }
            guard !exits.isEmpty && !entries.isEmpty else { continue }
            let peList = selectCandidates(exits, cumVocal: fa.cumVocal, isExit: true, length: length)
            let piList = selectCandidates(entries, cumVocal: fb.cumVocal, isExit: false, length: length)
            for pe in peList {
                for pi in piList {
                    guard let swap = swapFor(fb, entryBeat: pi.beat, length: length, req: req) else { continue }
                    let meas = measureWindow(fa, fb, cueOutA: pe.beat, cueInB: pi.beat, length: length, pitchA: req.pitchA, swap: swap)
                    scored.append(scoreWindow(fa, meas, swap: swap, phraseLevel: min(pe.level, pi.level), req: req))
                }
            }
        }
        return scored
    }

    public static func fallbackWindow(_ fa: TrackFacts, _ fb: TrackFacts, _ req: WindowRequest) -> ScoredWindow {
        var length = req.lengths.min() ?? max(4, fa.beatsPerBar)
        let bpbA = fa.beatsPerBar, bpbB = fb.beatsPerBar
        length = max(2, min(length, max(2, fa.nBeats - req.aFree), max(2, fb.nBeats)))
        if length >= bpbA {
            length = max(bpbA, (length / bpbA) * bpbA)
        }
        let floorStart = max(req.aFree, req.sustainUntil ?? 0)
        var aBars = fa.lattice.map(\.beat).filter { $0 - length >= floorStart && $0 <= fa.nBeats }
        if aBars.isEmpty {
            aBars = fa.lattice.map(\.beat).filter { $0 - length >= req.aFree && $0 <= fa.nBeats }
        }
        let cueOutA = aBars.last ?? min(fa.nBeats, req.aFree + length)
        let bBars = fb.lattice.map(\.beat).filter { $0 + length + 4 <= fb.nBeats }
        let bClean = bBars.filter { swapFor(fb, entryBeat: $0, length: length, req: req) != nil }
        let cueInB = bClean.first ?? bBars.first ?? (fb.downbeatPhase % max(1, bpbB))
        let swap = swapFor(fb, entryBeat: cueInB, length: length, req: req) ?? defaultSwap(length: length, beatsPerBar: bpbB)
        let meas = measureWindow(fa, fb, cueOutA: cueOutA, cueInB: cueInB, length: length, pitchA: req.pitchA, swap: swap)
        return scoreWindow(fa, meas, swap: swap, phraseLevel: 1, req: req)
    }

    public static func searchWindows(_ fa: TrackFacts, _ fb: TrackFacts, _ req: WindowRequest) -> [ScoredWindow] {
        var scored = scoreGridPairs(fa, fb, req, minSolo: minSoloBeats)
        if scored.isEmpty { scored = scoreGridPairs(fa, fb, req, minSolo: 0) }
        if scored.isEmpty { scored = [fallbackWindow(fa, fb, req)] }
        let clean = scored.filter { $0.clashBeats <= vocalClashMaxBeats }
        let pool = clean.isEmpty ? scored : clean
        return pool.sorted {
            if $0.decision.score != $1.decision.score { return $0.decision.score > $1.decision.score }
            if $0.decision.phraseLevel != $1.decision.phraseLevel { return $0.decision.phraseLevel > $1.decision.phraseLevel }
            if $0.decision.cueOutA != $1.decision.cueOutA { return $0.decision.cueOutA > $1.decision.cueOutA }
            if $0.decision.cueInB != $1.decision.cueInB { return $0.decision.cueInB < $1.decision.cueInB }
            return $0.decision.beats < $1.decision.beats
        }
    }
}

// MARK: - Cadeia de restrições e diretivas

public final class PlanChain {
    public let tracks: [TrackFacts]
    public let options: PlanOptions
    public var cueIns: [Int]
    public var cueOuts: [Int]
    public var pitches: [Int]
    public var aFree: [Int: Int]
    public var sustainUntil: Int?
    public var fallbacks: [(index: Int, reason: String)] = []
    public let arcCurve: [Double]

    private init(tracks: [TrackFacts], options: PlanOptions, cueIns: [Int], cueOuts: [Int], pitches: [Int], aFree: [Int: Int], sustainUntil: Int?, arcCurve: [Double]) {
        self.tracks = tracks; self.options = options
        self.cueIns = cueIns; self.cueOuts = cueOuts; self.pitches = pitches
        self.aFree = aFree; self.sustainUntil = sustainUntil; self.arcCurve = arcCurve
    }

    public static func orderedByFiles(_ facts: [TrackFacts], orderFiles: [String]) throws -> [Int] {
        var byExact: [String: Int] = [:]
        var byResolved: [String: Int] = [:]
        var byName: [String: Int] = [:]
        for (i, f) in facts.enumerated() {
            byExact[f.analysis.file] = i
            byResolved[URL(fileURLWithPath: f.analysis.file).standardizedFileURL.path] = i
            byName[URL(fileURLWithPath: f.analysis.file).lastPathComponent] = i
        }
        var out: [Int] = []
        var seen = Set<Int>()
        for raw in orderFiles {
            let resolved = URL(fileURLWithPath: raw).standardizedFileURL.path
            let name = URL(fileURLWithPath: raw).lastPathComponent
            guard let idx = byExact[raw] ?? byResolved[resolved] ?? byName[name],
                  seen.insert(idx).inserted else {
                throw AutoMixPlanError.invalidOrder("diretiva order inválida: arquivo '\(raw)' não encontrado ou duplicado")
            }
            out.append(idx)
        }
        guard out.count == facts.count else {
            throw AutoMixPlanError.invalidOrder("diretiva order tem \(out.count) faixas, esperado \(facts.count)")
        }
        return out
    }

    public static func firstTrackCueIn(_ f0: TrackFacts, options: PlanOptions, directives: PlanDirectives?, strict: Bool) throws -> Int {
        if let c = directives?.firstCueIn {
            if c >= 0 && c < f0.nBeats - 4 { return c }
            if strict { throw AutoMixPlanError.invalidDirective(index: 0, message: "first_cue_in=\(c) fora dos limites da primeira faixa") }
        }
        if options.mixMode == .quickMix || options.mixMode == .festival {
            let cands = f0.analysis.cueInCandidates.filter { $0 >= 0 && $0 < f0.nBeats / 2 }
            if let first = cands.first { return f0.analysis.grid.snapToBar(Double(first)) }
        }
        return f0.downbeatPhase < f0.nBeats ? f0.downbeatPhase : 0
    }

    public static func lastTrackCueOut(_ last: TrackFacts, lastCueIn: Int, lastTrBeats: Int, options: PlanOptions) -> Int {
        let minOut = min(last.nBeats, lastCueIn + lastTrBeats + 4)
        if options.mixMode == .full || last.nBeats < 80 { return last.nBeats }
        let cands = last.lattice.filter { $0.beat >= minOut && $0.beat <= last.nBeats && $0.level >= 4 }.map(\.beat)
        return cands.last ?? last.nBeats
    }

    public static func checkChoice(_ fa: TrackFacts, _ fb: TrackFacts, choice: TransitionChoice, minCueInA: Int) -> String? {
        if choice.beats < 2 {
            return "transição precisa de pelo menos 2 batidas (recebido \(choice.beats))"
        }
        if choice.cueOutA - choice.beats < minCueInA {
            return "cue_out_a=\(choice.cueOutA) com \(choice.beats) batidas invade a entrada de A (livre a partir da batida \(minCueInA))"
        }
        if choice.cueOutA > fa.nBeats {
            return "cue_out_a=\(choice.cueOutA) passa do fim de A (\(fa.nBeats) batidas)"
        }
        if choice.cueInB < 0 {
            return "cue_in_b=\(choice.cueInB) não pode ser negativo"
        }
        if choice.cueInB + choice.beats + 4 > fb.nBeats {
            return "cue_in_b=\(choice.cueInB) com \(choice.beats) batidas não deixa espaço no fim de B (\(fb.nBeats))"
        }
        return nil
    }

    public static func windowFromChoice(_ fa: TrackFacts, _ fb: TrackFacts, choice: TransitionChoice, req: WindowRequest) -> WindowDecision {
        let lvlA = Dictionary(uniqueKeysWithValues: fa.lattice.map { ($0.beat, $0.level) })
        let lvlB = Dictionary(uniqueKeysWithValues: fb.lattice.map { ($0.beat, $0.level) })
        let inside = fb.drops.filter { $0 >= choice.cueInB && $0 <= choice.cueInB + choice.beats }
        let swap: Int
        if inside.count == 1 && inside[0] - choice.cueInB > 0 && inside[0] - choice.cueInB < choice.beats {
            swap = inside[0] - choice.cueInB
        } else {
            swap = AutoMixWindows.defaultSwap(length: choice.beats, beatsPerBar: fb.beatsPerBar)
        }
        let meas = AutoMixWindows.measureWindow(fa, fb, cueOutA: choice.cueOutA, cueInB: choice.cueInB, length: choice.beats, pitchA: req.pitchA, swap: swap)
        let pl = min(lvlA[choice.cueOutA] ?? 0, lvlB[choice.cueInB] ?? 0)
        return AutoMixWindows.scoreWindow(fa, meas, swap: swap, phraseLevel: pl, req: req).decision
    }

    public static func start(tracks: [TrackFacts], options: PlanOptions, directives: PlanDirectives?, strict: Bool) throws -> PlanChain {
        let n = tracks.count
        let c0 = try firstTrackCueIn(tracks[0], options: options, directives: directives, strict: strict)
        let arc = targetEnergyCurve(count: n, arc: options.energyArc)
        var sustained: Int? = nil
        if tracks[0].nBeats >= 80 {
            for d in tracks[0].drops {
                if d >= c0 - 4 && d <= c0 + 32 && tracks[0].nBeats >= d + AutoMixWindows.dropSustainBeats + 16 {
                    sustained = d + AutoMixWindows.dropSustainBeats
                    break
                }
            }
        }
        var cueIns = [Int](repeating: 0, count: n)
        cueIns[0] = c0
        return PlanChain(
            tracks: tracks, options: options, cueIns: cueIns,
            cueOuts: tracks.map(\.nBeats), pitches: [Int](repeating: 0, count: n),
            aFree: [0: c0], sustainUntil: sustained, arcCurve: arc
        )
    }

    public func request(index idx: Int) -> WindowRequest {
        let fa = tracks[idx], fb = tracks[idx + 1]
        let deltaLU = arcCurve.count > idx + 1 ? 6.0 * (arcCurve[idx + 1] - arcCurve[idx]) : 0.0
        return WindowRequest(
            aFree: aFree[idx] ?? cueIns[idx],
            lengths: AutoMixWindows.allowedLengths(fa, fb, options: options),
            sustainUntil: sustainUntil,
            pitchA: pitches[idx],
            bIsLast: (idx + 1 == tracks.count - 1),
            options: options,
            targetEnergyDeltaLU: deltaLU
        )
    }

    public func advance(index idx: Int, window: WindowDecision, pitchB: Int) {
        let fa = tracks[idx], fb = tracks[idx + 1]
        cueOuts[idx] = window.cueOutA
        cueIns[idx + 1] = window.cueInB
        pitches[idx + 1] = pitchB
        let scale = tempoScaleFor(bpmA: fa.analysis.bpm, bpmB: fb.analysis.bpm)
        let bSpan = max(1, Int((Double(window.beats) / scale).rounded()))
        aFree[idx + 1] = window.cueInB + bSpan
        let swap = window.swapBeat ?? (window.beats / 2)
        if fb.drops.contains(window.cueInB + swap) {
            sustainUntil = window.cueInB + swap + AutoMixWindows.dropSustainBeats
        } else {
            sustainUntil = nil
        }
    }
}

/// Serviço puro de janelas de transição do motor `v2`.
public final class WindowServiceV2: @unchecked Sendable {
    public static let standardLengths: [Int] = [4, 8, 16, 32, 64]
    private let cache: FactsCache
    private let stemsNeuralFn: @Sendable () -> Bool

    public init(factsCache: FactsCache = FactsCache(), stemsNeural: @escaping @Sendable () -> Bool = { false }) {
        self.cache = factsCache
        self.stemsNeuralFn = stemsNeural
    }

    public func suggestLength(_ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis, options: PlanOptions) -> Int {
        AutoMixWindows.allowedLengths(cache.get(a), cache.get(b), options: options).first ?? 16
    }

    public func rank(_ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis, minCueInA: Int, requestedBeats: Int? = nil, options: PlanOptions, sustainUntil: Int? = nil) -> [WindowDecision] {
        let fa = cache.get(a), fb = cache.get(b)
        var eff = options
        if let rb = requestedBeats { eff.transitionBeats = rb }
        let req = WindowRequest(aFree: minCueInA, lengths: AutoMixWindows.allowedLengths(fa, fb, options: eff), sustainUntil: sustainUntil, pitchA: 0, bIsLast: false, options: eff)
        return AutoMixWindows.searchWindows(fa, fb, req).map(\.decision)
    }

    public func facts(_ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis, decision: WindowDecision, options: PlanOptions) -> WindowFacts {
        let fa = cache.get(a), fb = cache.get(b)
        let rf = StyleRules.ruleFacts(fa, fb, decision, options: options, stemsNeural: stemsNeuralFn())
        let allowed = TransitionStyle.allCases.filter { StyleRules.admissible($0, facts: rf, options: options) }
        return WindowFacts(tempoScale: rf.tempoScale, deliversDropB: rf.deliversDropB, hasLoopOut: rf.hasLoopOut, hasLoopIn: rf.hasLoopIn, allowedStyles: allowed)
    }

    public func pairScore(_ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis, options: PlanOptions) -> Double {
        AutoMixSequencer.pairScore(cache.get(a), cache.get(b), options: options)
    }
}
