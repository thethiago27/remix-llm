import Foundation

// MARK: - Custo de estiramento (Ishizaki, Hoashi & Takishima, ISMIR 2009)

public let ishizakiSpeedupSlope = 0.765
public let ishizakiSlowdownSlope = 1.000

public func stretchDiscomfort(_ factor: Double) -> Double {
    let f = max(1e-6, factor)
    if f >= 1.0 {
        return ishizakiSpeedupSlope * (f - 1.0)
    }
    return ishizakiSlowdownSlope * (1.0 / f - 1.0)
}

public func transitionStretchCost(bpmA: Double, bpmB: Double, split: Bool = false) -> Double {
    let a = max(1e-6, bpmA)
    let b = max(1e-6, bpmB)
    if !split {
        return max(stretchDiscomfort(b / a), stretchDiscomfort(a / b))
    }
    let lo = min(a, b)
    let hi = max(a, b)
    if abs(hi - lo) < 1e-9 { return 0.0 }
    let qa = ishizakiSpeedupSlope / lo
    let qb = ishizakiSlowdownSlope - ishizakiSpeedupSlope
    let qc = ishizakiSlowdownSlope * hi
    let mid = (-qb + (qb * qb + 4.0 * qa * qc).squareRoot()) / (2.0 * qa)
    return max(stretchDiscomfort(mid / lo), stretchDiscomfort(mid / hi))
}

public let stretchCostShort = stretchDiscomfort(1.0 / 1.09)
public let stretchCostBackspin = stretchDiscomfort(1.0 / 1.12)
public let stretchCostCut = stretchDiscomfort(1.0 / 1.16)

// MARK: - Tipos de decisão compartilhados

public enum StyleOrigin: String, Sendable {
    case rule
    case learned
    case directive
    case variety
}

public struct PhrasePoint: Equatable, Hashable, Sendable {
    public let beat: Int
    /// 8 = frase de 8 compassos, 4 = de 4, 1 = compasso simples.
    public let level: Int
    /// "drop", "section", "apple", "grid"
    public let anchor: String

    public init(beat: Int, level: Int, anchor: String) {
        self.beat = beat
        self.level = level
        self.anchor = anchor
    }
}

public struct TrackFacts: Sendable {
    public let analysis: AutoMixTrackAnalysis
    public let nBeats: Int
    public let beatsPerBar: Int
    public let downbeatPhase: Int
    public let drops: [Int]
    public let lattice: [PhrasePoint]
    public let vocal: [Double]
    public let drums: [Double]
    public let cumVocal: [Double]
    public let cumDrums: [Double]
    public let localLU: [Double]
    public let cumEnergy: [Double]
    /// 6 × nBeats valores reais/imaginários para TIV em O(L) sem FFT.
    public let tivReal: [[Double]]
    public let tivImag: [[Double]]
    public let tivZero: [Bool]
    /// 6 × nBeats projeção Tonnetz.
    public let tonnetz: [[Double]]
    /// Potência grave + média por batida (Ishizaki 2009).
    public let beatPower: [Double]
}

public struct WindowRequest: Sendable {
    public let aFree: Int
    public let lengths: [Int]
    public let sustainUntil: Int?
    public let pitchA: Int
    public let bIsLast: Bool
    public let options: PlanOptions
    public let targetEnergyDeltaLU: Double

    public init(
        aFree: Int,
        lengths: [Int],
        sustainUntil: Int?,
        pitchA: Int,
        bIsLast: Bool,
        options: PlanOptions,
        targetEnergyDeltaLU: Double = 0.0
    ) {
        self.aFree = aFree
        self.lengths = lengths
        self.sustainUntil = sustainUntil
        self.pitchA = pitchA
        self.bIsLast = bIsLast
        self.options = options
        self.targetEnergyDeltaLU = targetEnergyDeltaLU
    }
}

public struct ScoredWindow: Sendable {
    public let decision: WindowDecision
    public let clashBeats: Int
    public let measures: [String: Double]
}

public struct RuleFacts: Equatable, Sendable {
    public let beats: Int
    public let swapBeat: Int
    public let stretchCost: Double
    public let tempoScale: Double
    public let archetype: String
    public let deliversDropB: Bool
    public let drumsA: Double
    public let drumsB: Double
    public let vocalAExit: Double
    public let vocalClashBeats: Int
    public let loudnessJumpLU: Double
    public let tiv: Double
    public let phraseLevel: Int
    public let hasLoopOut: Bool
    public let hasLoopIn: Bool
    public let stemsNeural: Bool
    public let mashupOK: Bool
}

public struct StyleDecision: Equatable, Sendable {
    public let style: TransitionStyle
    public let ruleID: String
    public let reason: String
}

public struct TransitionDecision: Sendable {
    public let ids: (String, String)
    public let window: WindowDecision
    public let facts: RuleFacts
    public let style: TransitionStyle
    public let rule: StyleDecision
    public let origin: StyleOrigin
    public let mashup: Bool
    public let pitchA: Int
    public let pitchB: Int
    public let camelotScore: Double
    public let loopA: LoopSpec?
    public let loopB: LoopSpec?
    public let mashupSwapBeat: Int?

    public func replacing(style newStyle: TransitionStyle, origin newOrigin: StyleOrigin) -> TransitionDecision {
        TransitionDecision(
            ids: ids, window: window, facts: facts, style: newStyle, rule: rule, origin: newOrigin,
            mashup: mashup, pitchA: pitchA, pitchB: pitchB, camelotScore: camelotScore,
            loopA: loopA, loopB: loopB, mashupSwapBeat: mashupSwapBeat
        )
    }
}

public struct SoloProgram: Sendable {
    public let cuts: [BeatCut]
    public let fx: [EffectSpec]
    public let loops: [LoopSpec]

    public init(cuts: [BeatCut] = [], fx: [EffectSpec] = [], loops: [LoopSpec] = []) {
        self.cuts = cuts
        self.fx = fx
        self.loops = loops
    }
}

// MARK: - Funções auxiliares de análise rápida

public func clampedIndices(n: Int, start: Int, length: Int) -> [Int] {
    let hi = max(0, n - 1)
    return (start..<(start + length)).map { max(0, min(hi, $0)) }
}

public func cumSum(_ xs: [Double]) -> [Double] {
    var out = [Double](repeating: 0.0, count: xs.count + 1)
    for i in xs.indices { out[i + 1] = out[i] + xs[i] }
    return out
}

public func meanRange(_ cum: [Double], start: Int, end: Int) -> Double {
    let n = cum.count - 1
    guard n > 0 else { return 0.0 }
    let lo = max(0, min(n, start))
    let hi = max(lo, min(n, end))
    if hi <= lo {
        let idx = max(0, min(n - 1, lo))
        return cum[idx + 1] - cum[idx]
    }
    return (cum[hi] - cum[lo]) / Double(hi - lo)
}

public func localLURange(_ facts: TrackFacts, start: Int, end: Int) -> Double {
    let nBars = facts.localLU.count
    guard nBars > 0 else { return 0.0 }
    let bpb = max(1, facts.beatsPerBar)
    let lo = max(0, min(nBars - 1, start / bpb))
    let hi = max(lo + 1, min(nBars, (max(start + 1, end) + bpb - 1) / bpb))
    let slice = facts.localLU[lo..<hi]
    return slice.reduce(0.0, +) / Double(slice.count)
}

public func rollChroma(_ chroma: [[Float]], indices: [Int], shift: Int) -> [[Double]] {
    guard !chroma.isEmpty, chroma.count == 12 else { return chroma.map { $0.map(Double.init) } }
    let s = ((shift % 12) + 12) % 12
    var out = Array(repeating: [Double](repeating: 0.0, count: indices.count), count: 12)
    for p in 0..<12 {
        let src = (p - s + 12) % 12
        for (j, idx) in indices.enumerated() {
            if idx < chroma[src].count {
                out[p][j] = Double(chroma[src][idx])
            }
        }
    }
    return out
}

public func fastTIVAndTonnetz(
    _ fa: TrackFacts,
    _ fb: TrackFacts,
    indicesA: [Int],
    indicesB: [Int],
    pitchA: Int,
    pitchB: Int
) -> (tiv: Double, harmonicClash: Double) {
    let m = min(indicesA.count, indicesB.count)
    guard m > 0, fa.tivReal.count == 6, fb.tivReal.count == 6 else {
        return (0.7, 0.3)
    }
    let diffP = ((pitchA - pitchB) % 12 + 12) % 12
    var cosP = [Double](repeating: 1.0, count: 6)
    var sinP = [Double](repeating: 0.0, count: 6)
    if diffP != 0 {
        for k in 0..<6 {
            let ang = -2.0 * Double.pi * Double(k + 1) * Double(diffP) / 12.0
            cosP[k] = cos(ang)
            sinP[k] = sin(ang)
        }
    }
    var tivSum = 0.0
    for j in 0..<m {
        let ia = indicesA[j]
        let ib = indicesB[j]
        let za = fa.tivZero[ia]
        let zb = fb.tivZero[ib]
        let sim: Double
        if za && zb {
            sim = 1.0
        } else if za || zb {
            sim = 0.0
        } else {
            var dot = 0.0
            for k in 0..<6 {
                let ar = fa.tivReal[k][ia]
                let ai = fa.tivImag[k][ia]
                let rotR = ar * cosP[k] - ai * sinP[k]
                let rotI = ar * sinP[k] + ai * cosP[k]
                dot += rotR * fb.tivReal[k][ib] + rotI * fb.tivImag[k][ib]
            }
            sim = dot
        }
        tivSum += min(1.0, max(0.0, 0.5 * (sim + 1.0)))
    }
    let tiv = tivSum / Double(m)

    let harmClash: Double
    if pitchA == 0 && pitchB == 0 && fa.tonnetz.count == 6 && fb.tonnetz.count == 6 {
        var distSum = 0.0
        for j in 0..<m {
            let ia = indicesA[j]
            let ib = indicesB[j]
            var sq = 0.0
            for k in 0..<6 {
                let d = fa.tonnetz[k][ia] - fb.tonnetz[k][ib]
                sq += d * d
            }
            distSum += min(1.0, max(0.0, sq.squareRoot() / 3.0))
        }
        harmClash = distSum / Double(m)
    } else {
        let ca = rollChroma(fa.analysis.profile.chroma, indices: indicesA, shift: pitchA)
        let cb = rollChroma(fb.analysis.profile.chroma, indices: indicesB, shift: pitchB)
        var distSum = 0.0
        for j in 0..<m {
            let colA = (0..<12).map { ca[$0][j] }
            let colB = (0..<12).map { cb[$0][j] }
            distSum += tonnetzDistance(colA, colB)
        }
        harmClash = distSum / Double(m)
    }
    return (tiv, harmClash)
}

public func fastRhythm(
    _ fa: TrackFacts,
    _ fb: TrackFacts,
    indicesA: [Int],
    indicesB: [Int]
) -> Double {
    let m = min(indicesA.count, indicesB.count)
    guard m > 0, !fa.beatPower.isEmpty, !fb.beatPower.isEmpty else { return 0.5 }
    var ma = 0.0, mb = 0.0
    for j in 0..<m {
        ma += fa.beatPower[indicesA[j]]
        mb += fb.beatPower[indicesB[j]]
    }
    ma /= Double(m)
    mb /= Double(m)
    var num = 0.0, na2 = 0.0, nb2 = 0.0
    for j in 0..<m {
        let da = fa.beatPower[indicesA[j]] - ma
        let db = fb.beatPower[indicesB[j]] - mb
        num += da * db
        na2 += da * da
        nb2 += db * db
    }
    let na = na2.squareRoot(), nb = nb2.squareRoot()
    if na <= 1e-8 && nb <= 1e-8 { return 1.0 }
    if na <= 1e-8 || nb <= 1e-8 { return 0.5 }
    return min(1.0, max(0.0, 0.5 * (num / (na * nb) + 1.0)))
}

// MARK: - Construção de TrackFacts e grade de frases

private func collectAnchors(_ a: AutoMixTrackAnalysis, drops: [Int]) -> [(Int, String)] {
    let g = a.grid
    let n = a.profile.count
    var pts: [Int: String] = [:]
    for p in a.phraseBoundaries {
        let b = g.snapToBar(Double(p))
        if b >= 0 && b <= n && pts[b] == nil { pts[b] = "apple" }
    }
    for s in a.sections {
        let b = g.snapToBar(Double(s.startBeat))
        if b >= 0 && b <= n { pts[b] = "section" }
    }
    for d in drops {
        let b = g.snapToBar(Double(d))
        if b >= 0 && b <= n { pts[b] = "drop" }
    }
    if pts.isEmpty {
        let b0 = g.downbeatPhase <= n ? g.downbeatPhase : 0
        return [(b0, "grid")]
    }
    return pts.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
}

public func buildLattice(_ a: AutoMixTrackAnalysis, drops: [Int]) -> [PhrasePoint] {
    let g = a.grid
    let n = a.profile.count
    let bpb = max(1, g.beatsPerBar)
    let anchors = collectAnchors(a, drops: drops)
    var best: [Int: PhrasePoint] = [:]
    var b = g.downbeatPhase
    while b <= n {
        best[b] = PhrasePoint(beat: b, level: 1, anchor: "grid")
        b += bpb
    }

    var bounds: [Int] = [0]
    for (bt, _) in anchors.dropFirst() { bounds.append(bt) }
    bounds.append(n + 1)

    for i in anchors.indices {
        let (beat0, kind) = anchors[i]
        let lo = bounds[i]
        let hi = bounds[i + 1]
        for bars in [4, 8] {
            let step = bars * bpb
            var fwd = beat0
            while fwd < hi {
                if fwd >= 0 && fwd <= n && ((fwd - g.downbeatPhase) % bpb == 0) {
                    best[fwd] = PhrasePoint(beat: fwd, level: bars, anchor: kind)
                }
                fwd += step
            }
            var bwd = beat0 - step
            while bwd >= lo {
                if bwd >= 0 && bwd <= n && ((bwd - g.downbeatPhase) % bpb == 0) {
                    best[bwd] = PhrasePoint(beat: bwd, level: bars, anchor: kind)
                }
                bwd -= step
            }
        }
    }

    for d in drops {
        let db = g.snapToBar(Double(d))
        guard db >= 0 && db <= n else { continue }
        for bars in [4, 8] {
            let prevB = db - bars * bpb
            if prevB >= 0 && prevB <= n && ((prevB - g.downbeatPhase) % bpb == 0) {
                if let cur = best[prevB] {
                    if bars >= cur.level {
                        best[prevB] = PhrasePoint(beat: prevB, level: bars, anchor: "drop")
                    }
                } else {
                    best[prevB] = PhrasePoint(beat: prevB, level: bars, anchor: "drop")
                }
            }
        }
        best[db] = PhrasePoint(beat: db, level: 8, anchor: "drop")
    }
    return best.keys.sorted().compactMap { best[$0] }
}

private func computeLocalLU(_ a: AutoMixTrackAnalysis, bpb: Int) -> [Double] {
    let n = a.profile.count
    let nBars = max(1, (n + bpb - 1) / bpb)
    guard n > 0 else { return [Double](repeating: 0.0, count: nBars) }
    var out = [Double](repeating: 0.0, count: nBars)
    if !a.loudnessShortTerm.isEmpty {
        let ref = a.lufs
        for k in 0..<nBars {
            let b0 = k * bpb
            let b1 = min(n, (k + 1) * bpb)
            out[k] = min(12.0, max(-24.0, a.localLUFSAtRange(b0, b1) - ref))
        }
        return out
    }
    let rms = a.profile.rms.map(Double.init)
    let meanSq = rms.reduce(0.0) { $0 + $1 * $1 } / Double(max(1, rms.count))
    let refRMS = max(1e-7, meanSq.squareRoot())
    for k in 0..<nBars {
        let b0 = k * bpb
        let b1 = min(n, (k + 1) * bpb)
        let slice = rms[b0..<b1]
        let val = slice.isEmpty ? refRMS : max(1e-7, (slice.reduce(0.0) { $0 + $1 * $1 } / Double(slice.count)).squareRoot())
        out[k] = min(12.0, max(-24.0, 20.0 * log10(val / refRMS)))
    }
    return out
}

public func buildTrackFacts(_ a: AutoMixTrackAnalysis) -> TrackFacts {
    let n = a.profile.count
    let bpb = max(1, a.grid.beatsPerBar)
    let rawDrops = trackDrops(a)
    let drops = Array(Set(rawDrops.compactMap { d -> Int? in
        guard d >= 0 && d < n else { return nil }
        return a.grid.snapToBar(Double(d))
    })).sorted()
    let lattice = buildLattice(a, drops: drops)
    let vocal = a.profile.vocalActivity.map(Double.init)
    let drums: [Double] = a.hasInstrumentActivity ? a.drumActivity : a.profile.percussiveRatio.map(Double.init)
    let cumVocal = cumSum(vocal)
    let cumDrums = cumSum(drums)
    let localLU = computeLocalLU(a, bpb: bpb)
    let cumEnergy = cumSum(a.profile.energyNormalized().map(Double.init))

    var tivReal = Array(repeating: [Double](repeating: 0.0, count: n), count: 6)
    var tivImag = Array(repeating: [Double](repeating: 0.0, count: n), count: 6)
    var tivZero = [Bool](repeating: true, count: n)
    var tonnetz = Array(repeating: [Double](repeating: 0.0, count: n), count: 6)
    var beatPower = [Double](repeating: 0.0, count: n)

    if n > 0 && a.profile.chroma.count == 12 {
        for j in 0..<n {
            let col = (0..<12).map { Double(a.profile.chroma[$0][j]) }
            let rawTIV = chromaToTIV(col)
            var normSq = 0.0
            for k in 0..<6 {
                normSq += rawTIV[k].re * rawTIV[k].re + rawTIV[k].im * rawTIV[k].im
            }
            let norm = normSq.squareRoot()
            if norm <= 1e-6 {
                tivZero[j] = true
            } else {
                tivZero[j] = false
                for k in 0..<6 {
                    tivReal[k][j] = rawTIV[k].re / norm
                    tivImag[k][j] = rawTIV[k].im / norm
                }
            }
            let tn = chromaToTonnetz(col)
            for k in 0..<6 { tonnetz[k][j] = tn[k] }
        }
    }

    for j in 0..<n {
        let lowDB = j < a.profile.lowDB.count ? min(0.0, max(-80.0, Double(a.profile.lowDB[j]))) : -60.0
        let midDB = j < a.profile.midDB.count ? min(0.0, max(-80.0, Double(a.profile.midDB[j]))) : -60.0
        let amp = pow(10.0, lowDB / 20.0) + 0.5 * pow(10.0, midDB / 20.0)
        beatPower[j] = amp * amp
    }

    return TrackFacts(
        analysis: a, nBeats: n, beatsPerBar: bpb, downbeatPhase: a.grid.downbeatPhase,
        drops: drops, lattice: lattice, vocal: vocal, drums: drums,
        cumVocal: cumVocal, cumDrums: cumDrums, localLU: localLU,
        cumEnergy: cumEnergy, tivReal: tivReal, tivImag: tivImag,
        tivZero: tivZero, tonnetz: tonnetz, beatPower: beatPower
    )
}

/// Cache thread-safe de `TrackFacts` em memória.
public final class FactsCache: @unchecked Sendable {
    private let lock = NSLock()
    private let maxEntries: Int
    private var items: [String: TrackFacts] = [:]
    private var order: [String] = []

    public init(maxEntries: Int = 128) {
        self.maxEntries = max(1, maxEntries)
    }

    public func get(_ analysis: AutoMixTrackAnalysis) -> TrackFacts {
        let key = "\(analysis.file)|\(analysis.profile.count)|\(analysis.bpm)|\(analysis.key.camelot)"
        lock.lock()
        if let hit = items[key] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        let facts = buildTrackFacts(analysis)
        lock.lock()
        items[key] = facts
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > maxEntries, let old = order.first {
            order.removeFirst()
            items.removeValue(forKey: old)
        }
        lock.unlock()
        return facts
    }

    public func clear() {
        lock.lock()
        items.removeAll()
        order.removeAll()
        lock.unlock()
    }
}
