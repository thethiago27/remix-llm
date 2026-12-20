import Foundation

/// Verificação e busca de mashups vocais (`vocal_mashup_a`) no motor `v2`.
public enum MashupEvaluator {
    public static let mashupStyles: Set<TransitionStyle> = [
        .bassSwap, .eqBlend, .stemVocalBridge, .dropSwap, .riserDropSwap, .filterSweep, .echoOut,
    ]
    public static let minBeats = 16
    public static let dropMinBeats = 32
    public static let maxTempoRatio = 1.08
    public static let minVocalA = 0.50
    public static let maxVocalB = 0.55
    public static let minCamelot = 0.85
    public static let minTIV = 0.55
    public static let maxLevelGapDB = 6.0
    public static let maxPitchShift = 2

    private static let dedicatedMinVocalA = 0.65
    private static let dedicatedMaxVocalB = 0.30
    private static let dedicatedMinTIV = 0.65
    private static let dedicatedMaxLevelGapDB = 4.5

    public static func windowLevelDB(_ track: AutoMixTrackAnalysis, startBeat: Int, endBeat: Int) -> Double {
        let rms = track.profile.rms.map(Double.init)
        guard !rms.isEmpty else { return 0.0 }
        let lo = max(0, min(rms.count - 1, startBeat))
        let hi = max(lo + 1, min(rms.count, endBeat))
        let win = (rms[lo..<hi].reduce(0.0) { $0 + $1 * $1 } / Double(hi - lo)).squareRoot()
        let ref = (rms.reduce(0.0) { $0 + $1 * $1 } / Double(rms.count)).squareRoot()
        return 20.0 * log10(max(win, 1e-9) / max(ref, 1e-9))
    }

    private static func mashupSwapBeat(nBeats: Int, bpb: Int, deliversDropB: Bool) -> Int? {
        let swap: Int
        if deliversDropB {
            if nBeats < max(dropMinBeats, 6 * bpb) { return nil }
            swap = max(bpb, (nBeats / 2 / bpb) * bpb)
        } else {
            if nBeats < max(minBeats, 3 * bpb) { return nil }
            swap = bpb
        }
        return nBeats >= swap + 2 * bpb ? swap : nil
    }

    public static func check(
        _ a: AutoMixTrackAnalysis,
        _ b: AutoMixTrackAnalysis,
        cueOutA: Int,
        cueInB: Int,
        nBeats: Int,
        style: TransitionStyle,
        pitchA: Int,
        pitchB: Int,
        camelotScore: Double,
        bScale: Double,
        hasLoops: Bool,
        creativity: CreativityLevel,
        neuralStems: Bool,
        deliversDropB: Bool = false,
        allowMashups: Bool = true
    ) -> MashupVerdict {
        if !allowMashups { return MashupVerdict(ok: false, reason: "mashups desativados") }
        if !neuralStems { return MashupVerdict(ok: false, reason: "sem separação neural (Demucs)") }
        if creativity == .subtle { return MashupVerdict(ok: false, reason: "criatividade sutil") }
        if !mashupStyles.contains(style) || hasLoops {
            return MashupVerdict(ok: false, reason: "estilo \(style.rawValue) com corte ou loop")
        }
        if bScale != 1.0 { return MashupVerdict(ok: false, reason: "half-time ou double-time") }
        if a.bpm <= 0 || b.bpm <= 0 || max(a.bpm, b.bpm) / min(a.bpm, b.bpm) > maxTempoRatio {
            return MashupVerdict(ok: false, reason: "andamentos distantes")
        }
        let bpb = max(1, a.grid.beatsPerBar)
        guard let swapBeat = mashupSwapBeat(nBeats: nBeats, bpb: bpb, deliversDropB: deliversDropB) else {
            return MashupVerdict(ok: false, reason: deliversDropB ? "virada curta entregando drop de B" : "virada curta")
        }
        let a0 = cueOutA - nBeats + swapBeat, a1 = cueOutA - bpb
        let b0 = cueInB + swapBeat, b1 = cueInB + nBeats - bpb
        let pa = a.profile.sliceBeats(a0, a1)
        let pb = b.profile.sliceBeats(b0, b1)
        let vocA = pa.vocalActivity.isEmpty ? 0.0 : Double(pa.vocalActivity.reduce(0, +)) / Double(pa.vocalActivity.count)
        let vocB = pb.vocalActivity.isEmpty ? 0.0 : Double(pb.vocalActivity.reduce(0, +)) / Double(pb.vocalActivity.count)
        let idxA = Array(0..<pa.count)
        let idxB = Array(0..<pb.count)
        let ca = rollChroma(pa.chroma, indices: idxA, shift: pitchA)
        let cb = rollChroma(pb.chroma, indices: idxB, shift: pitchB)
        let mTIV = min(pa.count, pb.count)
        var tivSum = 0.0
        for j in 0..<mTIV {
            let colA = (0..<12).map { ca[$0][j] }
            let colB = (0..<12).map { cb[$0][j] }
            tivSum += tivBeatwiseSimilarity(colA, colB)
        }
        let tiv = mTIV == 0 ? 0.0 : tivSum / Double(mTIV)
        let gap = windowLevelDB(b, startBeat: b0, endBeat: b1) - windowLevelDB(a, startBeat: a0, endBeat: a1)
        let measures: [String: Double] = [
            "vocal_a": vocA, "vocal_b": vocB, "tiv": tiv,
            "level_gap_db": gap, "swap_beat": Double(swapBeat), "pitch_b": Double(pitchB),
        ]
        if vocA < minVocalA { return MashupVerdict(ok: false, reason: "pouca voz em A", measures: measures) }
        if vocB > maxVocalB { return MashupVerdict(ok: false, reason: "muita voz em B no miolo", measures: measures) }
        if abs(gap) > maxLevelGapDB { return MashupVerdict(ok: false, reason: "volumes das janelas muito diferentes", measures: measures) }
        if camelotScore < minCamelot || tiv < minTIV { return MashupVerdict(ok: false, reason: "tons pouco compatíveis", measures: measures) }
        return MashupVerdict(ok: true, reason: "ok", measures: measures)
    }

    public static func resolvePitch(
        _ a: AutoMixTrackAnalysis,
        _ b: AutoMixTrackAnalysis,
        cueOutA: Int,
        cueInB: Int,
        nBeats: Int,
        style: TransitionStyle,
        pitchA: Int,
        match hm: HarmonicMatch,
        allowPitchShift: Bool,
        bScale: Double,
        hasLoops: Bool,
        creativity: CreativityLevel,
        neuralStems: Bool,
        deliversDropB: Bool = false,
        allowMashups: Bool = true
    ) -> (verdict: MashupVerdict, match: HarmonicMatch) {
        let pitchB = allowPitchShift ? hm.pitchShift : 0
        let base = check(
            a, b, cueOutA: cueOutA, cueInB: cueInB, nBeats: nBeats, style: style,
            pitchA: pitchA, pitchB: pitchB, camelotScore: hm.score, bScale: bScale,
            hasLoops: hasLoops, creativity: creativity, neuralStems: neuralStems,
            deliversDropB: deliversDropB, allowMashups: allowMashups
        )
        if base.ok || !allowPitchShift || base.reason != "tons pouco compatíveis" {
            return (base, hm)
        }
        let effA = (a.hasModulation ? a.keyAtRange(cueOutA - nBeats, cueOutA) : a.key).transposed(by: pitchA)
        let keyB = b.hasModulation ? b.keyAtRange(cueInB, cueInB + nBeats) : b.key
        let wideHM = harmonicCompatibility(effA, keyB, allowPitchShift: true, maxPitchShift: maxPitchShift)
        if wideHM.pitchShift == pitchB && wideHM.score == hm.score {
            return (base, hm)
        }
        let wide = check(
            a, b, cueOutA: cueOutA, cueInB: cueInB, nBeats: nBeats, style: style,
            pitchA: pitchA, pitchB: wideHM.pitchShift, camelotScore: wideHM.score, bScale: bScale,
            hasLoops: hasLoops, creativity: creativity, neuralStems: neuralStems,
            deliversDropB: deliversDropB, allowMashups: allowMashups
        )
        return wide.ok ? (wide, wideHM) : (base, hm)
    }

    public static func findWindow(
        _ fa: TrackFacts,
        _ fb: TrackFacts,
        beats: Int,
        options: PlanOptions,
        neuralStems: Bool,
        pitchA: Int = 0,
        minCueInA: Int = 0,
        sustainUntil: Int? = nil
    ) -> (decision: WindowDecision, verdict: MashupVerdict, match: HarmonicMatch)? {
        let a = fa.analysis, b = fb.analysis
        if !(options.allowMashups && neuralStems && options.creativity != .subtle) || options.mixMode == .full {
            return nil
        }
        if beats < max(minBeats, 3 * fa.beatsPerBar) || tempoScaleFor(bpmA: a.bpm, bpmB: b.bpm) != 1.0 {
            return nil
        }
        if a.bpm <= 0 || b.bpm <= 0 || max(a.bpm, b.bpm) / min(a.bpm, b.bpm) > maxTempoRatio {
            return nil
        }
        let bpb = fa.beatsPerBar
        var floorA = max(minCueInA + beats + 12, beats)
        if let sust = sustainUntil { floorA = max(floorA, sust + beats) }
        let outCands = fa.lattice.map(\.beat).filter {
            $0 >= floorA && $0 <= fa.nBeats && meanRange(fa.cumVocal, start: $0 - beats + bpb, end: $0 - bpb) >= dedicatedMinVocalA
        }.sorted {
            meanRange(fa.cumVocal, start: $0 - beats + bpb, end: $0 - bpb) > meanRange(fa.cumVocal, start: $1 - beats + bpb, end: $1 - bpb)
        }.prefix(10)
        let maxInB = max(0, fb.nBeats - beats - 4)
        let inCands = fb.lattice.map(\.beat).filter { c in
            c >= 0 && c <= maxInB
                && meanRange(fb.cumVocal, start: c + bpb, end: c + beats - bpb) <= dedicatedMaxVocalB
                && !fb.drops.contains { $0 >= c && $0 <= c + beats }
        }.prefix(8)
        guard !outCands.isEmpty && !inCands.isEmpty else { return nil }

        let lvlA = Dictionary(uniqueKeysWithValues: fa.lattice.map { ($0.beat, $0.level) })
        let lvlB = Dictionary(uniqueKeysWithValues: fb.lattice.map { ($0.beat, $0.level) })
        var bestScore = -1e9
        var bestResult: (WindowDecision, MashupVerdict, HarmonicMatch)? = nil
        for cOut in outCands {
            let vbcA = vocalBoundaryCleanliness(a.profile, startBeat: cOut - beats, lengthBeats: beats)
            for cIn in inCands {
                let effA = (a.hasModulation ? a.keyAtRange(cOut - beats, cOut) : a.key).transposed(by: pitchA)
                let keyB = b.hasModulation ? b.keyAtRange(cIn, cIn + beats) : b.key
                let hm0 = harmonicCompatibility(effA, keyB, allowPitchShift: options.allowPitchShift)
                let (verdict, hm) = resolvePitch(
                    a, b, cueOutA: cOut, cueInB: cIn, nBeats: beats, style: .stemVocalBridge,
                    pitchA: pitchA, match: hm0, allowPitchShift: options.allowPitchShift,
                    bScale: 1.0, hasLoops: false, creativity: options.creativity,
                    neuralStems: true, allowMashups: options.allowMashups
                )
                guard verdict.ok,
                      let vocA = verdict.measures["vocal_a"], let vocB = verdict.measures["vocal_b"],
                      let tiv = verdict.measures["tiv"], let gap = verdict.measures["level_gap_db"],
                      vocA >= dedicatedMinVocalA, vocB <= dedicatedMaxVocalB,
                      tiv >= dedicatedMinTIV, abs(gap) <= dedicatedMaxLevelGapDB else { continue }
                let rhythm = strongWeakBeatAlignmentScore(a.profile, b.profile, cueOutA: cOut, cueInB: cIn, nBeats: beats)
                let sc = 0.35 * tiv + 0.30 * vocA - 0.35 * vocB + 0.15 * rhythm + 0.12 * vbcA - 0.02 * abs(gap) - 0.04 * Double(abs(hm.pitchShift))
                if sc > bestScore {
                    bestScore = sc
                    let pa = a.profile.sliceBeats(cOut - beats, cOut)
                    let pb = b.profile.sliceBeats(cIn, cIn + beats)
                    let m = min(pa.count, pb.count)
                    var vocOv = 0.0
                    if m > 0 {
                        for i in 0..<m { vocOv += Double(pa.vocalActivity[i]) * Double(pb.vocalActivity[i]) }
                        vocOv /= Double(m)
                    }
                    let dec = WindowDecision(
                        cueOutA: cOut, cueInB: cIn, beats: beats, archetype: "outro_x_intro",
                        vocalOverlap: vocOv, harmonicClash: max(0.0, 1.0 - tiv), tivSimilarity: tiv,
                        energyJump: 0.0, score: sc, swapBeat: Int(verdict.measures["swap_beat"] ?? Double(beats / 2)),
                        phraseLevel: min(lvlA[cOut] ?? 1, lvlB[cIn] ?? 1)
                    )
                    bestResult = (dec, verdict, hm)
                }
            }
        }
        return bestResult
    }
}
