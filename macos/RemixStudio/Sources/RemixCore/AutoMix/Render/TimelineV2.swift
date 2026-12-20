import Foundation

public enum DeckSegmentKind: String, Sendable {
    case raw
    case warp
    case loop
    case cut
}

public struct DeckSegment: Equatable, Sendable {
    public let kind: DeckSegmentKind
    public let srcStartS: Double
    public let srcEndS: Double
    public let outStartS: Double
    public let outEndS: Double
    public let window: Int?
    public let loop: LoopSpec?

    public var outputDurationS: Double { max(0.0, outEndS - outStartS) }
}

public struct DeckProgram: Equatable, Sendable {
    public let trackIndex: Int
    public let entryS: Double
    public let exitS: Double
    public let segments: [DeckSegment]
    public let pitchSemitones: Int
}

public struct TransitionWindow: Equatable, Sendable {
    public let index: Int
    public let startS: Double
    public let endS: Double
    public let ramp: TempoRamp
    public let aStartBeat: Double
    public let bStartBeat: Double
    public let tempoScale: Double
    public let swapS: Double?

    public var durationS: Double { max(0.0, endS - startS) }
}

public struct SetTimeline: Equatable, Sendable {
    public let sampleRate: Int
    public let durationS: Double
    public let decks: [DeckProgram]
    public let windows: [TransitionWindow]
    public let trackOffsetsS: [Double]
}

public enum TimelineError: Error, LocalizedError, Sendable {
    case invalidGridCount(expected: Int, got: Int)
    case invalidSampleRate(Int)
    case negativeSolo(trackID: String, missingBeats: Int)

    public var errorDescription: String? {
        switch self {
        case let .invalidGridCount(exp, got):
            return "esperadas \(exp) grades de batida, recebidas \(got)"
        case let .invalidSampleRate(sr):
            return "sample_rate inválido: \(sr)"
        case let .negativeSolo(id, miss):
            return "A música \(id) não tem tempo sozinha entre as transições (faltam \(miss) batidas)."
        }
    }
}

public enum TimelineCompiler {
    public static func regularGrids(for plan: MixPlan) throws -> [BeatGrid] {
        try plan.tracks.map { entry in
            try BeatGrid.regular(bpm: entry.bpm, count: max(entry.cueOut + 16, 64))
        }
    }

    private static func loopBExtra(_ tr: TransitionSpec, scale: Double) -> Double {
        guard let lb = tr.loopB else { return 0.0 }
        let spanB = Double(tr.beats) / scale
        let maxExtra = max(0.0, spanB - lb.lengthBeats)
        return min(lb.extraBeats, maxExtra)
    }

    private static func makeWindow(plan: MixPlan, grids: [BeatGrid], index: Int, startS: Double) throws -> TransitionWindow {
        let ea = plan.tracks[index]
        let eb = plan.tracks[index + 1]
        let ga = grids[index]
        let gb = grids[index + 1]
        let tr = plan.transitions[index]
        let aStart = Double(ea.cueOut - tr.beats)
        let bStart = Double(eb.cueIn)
        let beats = Double(tr.beats)

        var scale = tempoScaleFor(bpmA: ga.localBPM(atBeat: aStart), bpmB: gb.localBPM(atBeat: bStart))
        if scale == 0.5 && (gb.count < 4 || bStart + 2.0 * beats > Double(eb.cueOut) + 1e-6) {
            scale = 1.0
        }
        let bpmStart = ga.localBPM(atBeat: aStart)
        let bLastBeat = bStart + max(0.0, beats / scale - 1e-6)
        let bpmEnd = gb.localBPM(atBeat: bLastBeat) * scale
        let ramp = try TempoRamp(bpmStart: bpmStart, bpmEnd: bpmEnd, beats: beats, curve: tr.tempoRamp)
        let endS = startS + ramp.duration
        let swapS = tr.swapBeat.map { startS + ramp.time(atBeat: Double($0)) }
        return TransitionWindow(
            index: index, startS: startS, endS: endS, ramp: ramp,
            aStartBeat: aStart, bStartBeat: bStart, tempoScale: scale, swapS: swapS
        )
    }

    private static func activeCuts(_ cuts: [BeatCut], lo: Double, hi: Double) -> [BeatCut] {
        cuts.sorted { $0.startBeat < $1.startBeat }.filter {
            Double($0.startBeat) > lo + 0.5 && Double($0.endBeat) < hi - 0.5
        }
    }

    private static func spanWithLoops(
        grid: BeatGrid, b0: Double, b1: Double, loops: [LoopSpec], outT: Double
    ) -> ([DeckSegment], Double) {
        var segs: [DeckSegment] = []
        var curB = b0
        var curT = outT
        let valid = loops.sorted { $0.atBeat < $1.atBeat }.filter {
            $0.atBeat >= b0 - 1e-6 && $0.atBeat + $0.lengthBeats <= b1 + 1e-6
        }
        for lp in valid {
            if lp.atBeat < curB - 1e-6 { continue }
            if lp.atBeat > curB + 1e-6 {
                let s0 = grid.time(atBeat: curB)
                let s1 = grid.time(atBeat: lp.atBeat)
                let dur = max(0.0, s1 - s0)
                segs.append(DeckSegment(kind: .raw, srcStartS: s0, srcEndS: s1, outStartS: curT, outEndS: curT + dur, window: nil, loop: nil))
                curT += dur
            }
            let ls0 = grid.time(atBeat: lp.atBeat)
            let ls1 = grid.time(atBeat: lp.atBeat + lp.lengthBeats)
            let ldur = max(0.0, ls1 - ls0) * Double(lp.repeats)
            segs.append(DeckSegment(kind: .loop, srcStartS: ls0, srcEndS: ls1, outStartS: curT, outEndS: curT + ldur, window: nil, loop: lp))
            curT += ldur
            curB = lp.atBeat + lp.lengthBeats
        }
        if b1 > curB + 1e-6 {
            let s0 = grid.time(atBeat: curB)
            let s1 = grid.time(atBeat: b1)
            let dur = max(0.0, s1 - s0)
            segs.append(DeckSegment(kind: .raw, srcStartS: s0, srcEndS: s1, outStartS: curT, outEndS: curT + dur, window: nil, loop: nil))
            curT += dur
        }
        return (segs, curT)
    }

    private static func soloSegments(
        entry: TrackEntry, grid: BeatGrid, soloStart: Double, soloEnd: Double, outStart: Double
    ) -> [DeckSegment] {
        guard soloEnd > soloStart + 1e-9 else { return [] }
        let cuts = activeCuts(entry.cuts, lo: soloStart, hi: soloEnd)
        var spans: [(Double, Double)] = []
        var curB = soloStart
        for c in cuts {
            if Double(c.startBeat) > curB + 1e-6 { spans.append((curB, Double(c.startBeat))) }
            curB = max(curB, Double(c.endBeat))
        }
        if soloEnd > curB + 1e-6 { spans.append((curB, soloEnd)) }

        var out: [DeckSegment] = []
        var curT = outStart
        for (idx, (b0, b1)) in spans.enumerated() {
            if idx > 0, let prevEnd = out.last?.srcEndS {
                out.append(DeckSegment(kind: .cut, srcStartS: prevEnd, srcEndS: grid.time(atBeat: b0), outStartS: curT, outEndS: curT, window: nil, loop: nil))
            }
            let (piece, nextT) = spanWithLoops(grid: grid, b0: b0, b1: b1, loops: entry.loops, outT: curT)
            out.append(contentsOf: piece)
            curT = nextT
        }
        return out
    }

    public static func compile(plan: MixPlan, grids: [BeatGrid], sampleRate: Int) throws -> SetTimeline {
        try plan.validate()
        guard grids.count == plan.tracks.count else {
            throw TimelineError.invalidGridCount(expected: plan.tracks.count, got: grids.count)
        }
        guard sampleRate > 0 else { throw TimelineError.invalidSampleRate(sampleRate) }

        var windows: [TransitionWindow] = []
        var decks: [DeckProgram] = []
        var t = 0.0
        var resume = plan.tracks.map { Double($0.cueIn) }

        for (i, entry) in plan.tracks.enumerated() {
            let grid = grids[i]
            let wIn = i > 0 ? windows[i - 1] : nil
            let trOut = i < plan.tracks.count - 1 ? plan.transitions[i] : nil
            let soloEnd = Double(entry.cueOut - (trOut?.beats ?? 0))
            if soloEnd < resume[i] - 1e-9 {
                let missing = max(1, Int(ceil(resume[i] - soloEnd)))
                throw TimelineError.negativeSolo(trackID: entry.id, missingBeats: missing)
            }
            let solo = soloSegments(entry: entry, grid: grid, soloStart: resume[i], soloEnd: soloEnd, outStart: t)
            if let lastOut = solo.last?.outEndS { t = lastOut }
            var wOut: TransitionWindow? = nil
            if let trOut {
                let w = try makeWindow(plan: plan, grids: grids, index: i, startS: t)
                windows.append(w)
                wOut = w
                resume[i + 1] = w.bStartBeat + Double(trOut.beats) / w.tempoScale - loopBExtra(trOut, scale: w.tempoScale)
                t = w.endS
            }
            var segs: [DeckSegment] = []
            if let wIn {
                segs.append(DeckSegment(kind: .warp, srcStartS: grid.time(atBeat: wIn.bStartBeat), srcEndS: grid.time(atBeat: resume[i]), outStartS: wIn.startS, outEndS: wIn.endS, window: wIn.index, loop: nil))
            }
            segs.append(contentsOf: solo)
            if let wOut {
                segs.append(DeckSegment(kind: .warp, srcStartS: grid.time(atBeat: wOut.aStartBeat), srcEndS: grid.time(atBeat: Double(entry.cueOut)), outStartS: wOut.startS, outEndS: wOut.endS, window: wOut.index, loop: nil))
            }
            let entryS = segs.first?.outStartS ?? 0.0
            let exitS = segs.last?.outEndS ?? entryS
            decks.append(DeckProgram(trackIndex: i, entryS: entryS, exitS: exitS, segments: segs, pitchSemitones: entry.pitchShiftSemitones))
        }
        let offsets = [0.0] + windows.map(\.startS)
        return SetTimeline(sampleRate: sampleRate, durationS: t, decks: decks, windows: windows, trackOffsetsS: offsets)
    }
}
