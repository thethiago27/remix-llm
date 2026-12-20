import Foundation

// Análise estrutural pura (sem I/O): SSM, Novidade de Foote, detecção de drops/hits/risers,
// segmentação de seções, candidatos de cue-in/cue-out, loops e highlights.

public let automixDropWindowBeats = 8
public let automixDropCalmRMS = 0.75
public let automixDropCalmLow = 0.50
public let automixDropTopRMS = 0.85
public let automixDropTopLow = 0.60
public let automixDropMinRMSJump = 1.25
public let automixDropMinLowJumpDB = 6.0
public let automixDropMinScore = 1.20
public let automixDropMinSeparation = 32
public let automixDropRelativeFloor = 0.60

private func mean(_ values: ArraySlice<Double>) -> Double {
    guard !values.isEmpty else { return 0.0 }
    return values.reduce(0, +) / Double(values.count)
}

private func mean(_ values: [Double], _ lo: Int, _ hi: Int) -> Double {
    let a = max(0, lo)
    let b = min(values.count, hi)
    guard b > a else { return 0.0 }
    return mean(values[a..<b])
}

private func meanF(_ values: [Float], _ lo: Int, _ hi: Int) -> Double {
    let a = max(0, lo)
    let b = min(values.count, hi)
    guard b > a else { return 0.0 }
    var s = 0.0
    for i in a..<b { s += Double(values[i]) }
    return s / Double(b - a)
}

private func percentile(_ values: [Double], _ q: Double) -> Double {
    guard !values.isEmpty else { return 0.0 }
    let s = values.sorted()
    let pos = (Double(s.count - 1) * (q / 100.0))
    let lo = max(0, min(s.count - 1, Int(floor(pos))))
    let hi = max(0, min(s.count - 1, lo + 1))
    let frac = pos - Double(lo)
    return s[lo] + frac * (s[hi] - s[lo])
}

private func median(_ values: [Double]) -> Double {
    BeatGrid.median(values)
}

private func stdDev(_ values: [Double]) -> Double {
    guard values.count > 1 else { return 0.0 }
    let m = mean(values[...])
    let v = values.reduce(0.0) { let d = $1 - m; return $0 + d * d } / Double(values.count)
    return sqrt(v)
}

/// Matriz de Auto-Similaridade (SSM) por cosseno a partir de `features` (N × D).
public func selfSimilarityMatrix(_ features: [[Double]]) -> [[Double]] {
    let n = features.count
    guard n > 0 else { return [] }
    let normed = features.map { row -> [Double] in
        let norm = sqrt(row.reduce(0.0) { $0 + $1 * $1 }) + 1e-8
        return row.map { $0 / norm }
    }
    var ssm = Array(repeating: Array(repeating: 0.0, count: n), count: n)
    for i in 0..<n {
        ssm[i][i] = 1.0
        for j in (i + 1)..<n {
            var dot = 0.0
            for k in 0..<normed[i].count { dot += normed[i][k] * normed[j][k] }
            let c = min(max(dot, -1.0), 1.0)
            ssm[i][j] = c
            ssm[j][i] = c
        }
    }
    return ssm
}

private func rbfSSM(_ features: [[Double]]) -> [[Double]] {
    let n = features.count
    guard n > 0 else { return [] }
    var d2 = Array(repeating: Array(repeating: 0.0, count: n), count: n)
    var nz: [Double] = []
    nz.reserveCapacity(n * n / 2)
    for i in 0..<n {
        for j in (i + 1)..<n {
            var s = 0.0
            for k in 0..<features[i].count {
                let d = features[i][k] - features[j][k]
                s += d * d
            }
            d2[i][j] = s
            d2[j][i] = s
            if s > 1e-12 { nz.append(s) }
        }
    }
    let sigma2 = nz.isEmpty ? 1.0 : max(0.05, median(nz))
    let inv = 1.0 / (2.0 * sigma2)
    var out = Array(repeating: Array(repeating: 1.0, count: n), count: n)
    for i in 0..<n {
        for j in (i + 1)..<n {
            let v = exp(-d2[i][j] * inv)
            out[i][j] = v
            out[j][i] = v
        }
    }
    return out
}

/// Kernel xadrez Gaussiano de Foote (2L+1) × (2L+1).
public func checkerboardKernel(halfWidth: Int) -> [[Double]] {
    let w = max(2, halfWidth)
    let span = 2 * w + 1
    let sigma = max(1.0, Double(w) / 2.0)
    let inv = 1.0 / (2.0 * sigma * sigma)
    var kernel = Array(repeating: Array(repeating: 0.0, count: span), count: span)
    var norm = 0.0
    for iy in 0..<span {
        let y = Double(iy - w)
        let sy: Double = y < 0 ? -1 : (y > 0 ? 1 : 0)
        for ix in 0..<span {
            let x = Double(ix - w)
            let sx: Double = x < 0 ? -1 : (x > 0 ? 1 : 0)
            let val = sx * sy * exp(-(x * x + y * y) * inv)
            kernel[iy][ix] = val
            norm += abs(val)
        }
    }
    if norm > 0 {
        for iy in 0..<span {
            for ix in 0..<span { kernel[iy][ix] /= norm }
        }
    }
    return kernel
}

/// Curva de novidade de Foote normalizada [0, 1] ao longo da diagonal principal da SSM.
public func footeNovelty(_ ssm: [[Double]], halfWidth: Int = 8) -> [Double] {
    let n = ssm.count
    guard n >= 4 else { return Array(repeating: 0.0, count: n) }
    let w = min(halfWidth, max(2, n / 4))
    let kernel = checkerboardKernel(halfWidth: w)
    let span = 2 * w + 1
    var nov = Array(repeating: 0.0, count: n)
    var maxVal = 0.0
    for i in 0..<n {
        var acc = 0.0
        for ky in 0..<span {
            let ri = max(0, min(n - 1, i + ky - w))
            for kx in 0..<span {
                let ci = max(0, min(n - 1, i + kx - w))
                acc += ssm[ri][ci] * kernel[ky][kx]
            }
        }
        let v = max(0.0, acc)
        nov[i] = v
        if v > maxVal { maxVal = v }
    }
    if maxVal > 1e-8 {
        for i in 0..<n { nov[i] /= maxVal }
    }
    return nov
}

private func scoreDropCandidates(_ profile: BeatSpectralProfile, grid: BeatGrid?) -> [Double] {
    let n = profile.count
    var scores = Array(repeating: 0.0, count: n)
    guard n >= 24 else { return scores }
    let w = automixDropWindowBeats
    let rms = profile.rms.map(Double.init)
    let lowLin = profile.lowDB.map { pow(10.0, min(max(Double($0), -80.0), 0.0) / 20.0) }
    let p85RMS = percentile(rms, 85.0) + 1e-8
    let p90Low = percentile(lowLin, 90.0) + 1e-8
    let bpb = max(1, grid?.beatsPerBar ?? 4)
    let phase = grid?.downbeatPhase ?? 0

    for b in w..<(n - w) {
        let prevRMS = mean(rms, b - w, b) + 1e-8
        let postRMS = mean(rms, b, b + w)
        let rmsRatio = postRMS / prevRMS
        let prevLow = mean(lowLin, b - w, b) + 1e-8
        let postLow = mean(lowLin, b, b + w)
        let lowRatio = postLow / prevLow
        let immPrevLow = mean(lowLin, b - 4, b) + 1e-8
        let immPostLow = mean(lowLin, b, b + 4)
        let sharpLowRatio = immPostLow / immPrevLow
        let lowDBJump = meanF(profile.lowDB, b, b + 4) - meanF(profile.lowDB, b - 4, b)

        let calmBefore = prevRMS <= automixDropCalmRMS * p85RMS || prevLow <= automixDropCalmLow * p90Low
        let topAfter = postRMS >= automixDropTopRMS * p85RMS && postLow >= automixDropTopLow * p90Low
        let realJump = rmsRatio >= automixDropMinRMSJump || lowDBJump >= automixDropMinLowJumpDB
        guard calmBefore && topAfter && realJump else { continue }

        var sc = 0.45 * min(3.5, rmsRatio) + 0.35 * min(3.5, lowRatio) + 0.20 * min(3.5, sharpLowRatio)
        if grid != nil && ((b - phase) % bpb == 0) { sc += 0.03 }
        if sc >= automixDropMinScore { scores[b] = sc }
    }
    return scores
}

public func detectAllDrops(
    _ profile: BeatSpectralProfile,
    grid: BeatGrid? = nil,
    minSeparation: Int = automixDropMinSeparation
) -> [Int] {
    let n = profile.count
    guard n >= 24 else { return [] }
    let scores = scoreDropCandidates(profile, grid: grid)
    let ranked = (automixDropWindowBeats..<(n - automixDropWindowBeats))
        .filter { scores[$0] > 0.0 }
        .sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
    guard let best = ranked.first else { return [] }
    let floor = automixDropRelativeFloor * scores[best]
    var chosen: [Int] = []
    for b in ranked {
        if scores[b] < floor { break }
        if chosen.allSatisfy({ abs(b - $0) >= minSeparation }) { chosen.append(b) }
    }
    return chosen.sorted()
}

public func trackDrops(_ track: AutoMixTrackAnalysis) -> [Int] {
    var drops = detectAllDrops(track.profile, grid: track.grid)
    if let extra = track.drop, extra >= 0, extra < track.profile.count,
       drops.allSatisfy({ abs(extra - $0) >= automixDropMinSeparation }) {
        drops.append(extra)
    }
    return Array(Set(drops)).sorted()
}

public func strongestDrop(_ profile: BeatSpectralProfile, drops: [Int], grid: BeatGrid? = nil) -> Int? {
    guard !drops.isEmpty else { return nil }
    let scores = scoreDropCandidates(profile, grid: grid)
    return drops.max { a, b in
        let sa = (0..<scores.count).contains(a) ? scores[a] : 0.0
        let sb = (0..<scores.count).contains(b) ? scores[b] : 0.0
        if sa != sb { return sa < sb }
        return a > b
    }
}

public func detectEvents(
    _ profile: BeatSpectralProfile,
    rise: Double = 1.12,
    peakFactor: Double = 1.15,
    riserBrightness: Double = 1.05,
    grid: BeatGrid? = nil,
    drops: [Int]? = nil
) -> (hits: [Int], risers: [[Int]], drop: Int?) {
    let n = profile.count
    guard n >= 8 else { return ([], [], nil) }
    let rms = profile.rms.map(Double.init)
    let peak = profile.peak.map(Double.init)
    let cent = profile.centroid.map(Double.init)
    let flat = profile.flatness.map(Double.init)
    let highDB = profile.highDB.map(Double.init)
    let lowLin = profile.lowDB.map { pow(10.0, min(max(Double($0), -80.0), 0.0) / 20.0) }

    var rawHits: [Int] = []
    for b in 3..<(n - 2) {
        let after = mean(rms, b, b + 2)
        let before = mean(rms, b - 3, b)
        if before <= 1e-8 { continue }
        let medPeak = median(Array(peak[max(0, b - 16)..<min(n, b + 16)]))
        let strong = peak[b] >= peakFactor * medPeak
        if (after / before >= rise && strong) || peak[b] >= 1.55 * medPeak {
            rawHits.append(b)
        }
    }
    var hits: [Int] = []
    for h in rawHits {
        if let last = hits.last, h - last <= 2 {
            if peak[h] > peak[last] { hits[hits.count - 1] = h }
        } else {
            hits.append(h)
        }
    }

    var risers: [[Int]] = []
    for h in hits where h >= 8 {
        let lo = max(0, h - 16)
        let (baseLo, baseHi) = lo >= 4 ? (max(0, lo - 8), lo) : (0, max(1, h - 4))
        let refCent = median(Array(cent[baseLo..<baseHi]))
        let refFlat = median(Array(flat[baseLo..<baseHi]))
        let refHigh = median(Array(highDB[baseLo..<baseHi]))
        let refPeak = median(Array(peak[baseLo..<baseHi]))
        let refLow = median(Array(lowLin[baseLo..<baseHi]))
        let refCent4 = median(Array(cent[max(0, h - 16)..<(h - 4)]))
        let brightCount = refCent4 > 0 ? cent[(h - 4)..<h].filter { $0 > riserBrightness * refCent4 }.count : 0
        let preLow = mean(lowLin, h - 4, h)
        let postLow = mean(lowLin, h, min(n, h + 4))
        let bassDrop = preLow > 1e-8 && (postLow / preLow) >= 1.35

        var g = Array(repeating: 0.0, count: h - lo)
        for t in lo..<h {
            let cSc = refCent > 0 ? min(1.0, max(0.0, (cent[t] / max(1e-6, refCent) - 1.0) / 0.35)) : 0.0
            let fSc = max(
                refFlat > 0 ? min(1.0, max(0.0, (flat[t] / max(1e-6, refFlat) - 1.0) / 0.40)) : 0.0,
                min(1.0, max(0.0, (highDB[t] - refHigh) / 6.0))
            )
            let pSc = refPeak > 0 ? min(1.0, max(0.0, (peak[t] / max(1e-6, refPeak) - 1.0) / 0.35)) : 0.0
            let lSc = refLow > 0 ? min(1.0, max(0.0, (1.0 - lowLin[t] / max(1e-6, refLow)) / 0.35)) : 0.0
            g[t - lo] = 0.35 * cSc + 0.25 * fSc + 0.20 * pSc + 0.20 * lSc
        }
        let tailGestalt = mean(g, g.count - 4, g.count) >= 0.20
        guard tailGestalt || brightCount >= 3 || bassDrop else { continue }
        var start = h - 4
        for t in stride(from: h - 5, through: lo, by: -1) {
            let active = g[t - lo] >= 0.14
                || (refCent > 0 && cent[t] > riserBrightness * refCent)
                || (refFlat > 0 && flat[t] > 1.15 * refFlat)
                || (refPeak > 0 && peak[t] > 1.10 * refPeak)
                || (refLow > 0 && lowLin[t] < 0.78 * refLow)
            if active { start = t } else { break }
        }
        risers.append([start, h])
    }

    let allDrops = drops ?? detectAllDrops(profile, grid: grid)
    let mainDrop = strongestDrop(profile, drops: allDrops, grid: grid)
    return (hits, risers, mainDrop)
}

private func pickNoveltyPeaks(_ novelty: [Double], minDistance: Int = 8, threshold: Double = 0.22) -> [Int] {
    let n = novelty.count
    var peaks: [Int] = []
    guard n > 2 * minDistance else { return peaks }
    let half = max(1, minDistance / 2)
    for i in minDistance..<(n - minDistance) {
        let val = novelty[i]
        if val < threshold { continue }
        let leftMax = novelty[max(0, i - half)..<i].max() ?? -1.0
        let rightMax = novelty[(i + 1)..<min(n, i + half + 1)].max() ?? -1.0
        if val >= leftMax && val > rightMax {
            if let last = peaks.last, i - last < minDistance {
                if val > novelty[last] { peaks[peaks.count - 1] = i }
            } else {
                peaks.append(i)
            }
        }
    }
    return peaks
}

public func segmentStructure(
    _ profile: BeatSpectralProfile,
    grid: BeatGrid,
    dropBeat: Int? = nil,
    drops: [Int]? = nil,
    sectionBoundaries: [Int]? = nil,
    paceByBeat: [Double]? = nil,
    bassActivity: [Double]? = nil,
    drumActivity: [Double]? = nil
) -> [AutoMixSection] {
    let n = profile.count
    let eNorm = profile.energyNormalized().map(Double.init)
    if n < 8 {
        let e = n > 0 ? mean(eNorm[...]) : 0.0
        return [try! AutoMixSection(startBeat: 0, endBeat: max(1, n), label: .verse, energy: e)]
    }
    let bpb = max(1, grid.beatsPerBar)
    let lowN = profile.lowDB.map { min(max((Double($0) + 60.0) / 60.0, 0.0), 1.0) }
    let midN = profile.midDB.map { min(max((Double($0) + 60.0) / 60.0, 0.0), 1.0) }
    let highN = profile.highDB.map { min(max((Double($0) + 60.0) / 60.0, 0.0), 1.0) }

    let rmsFeats = (0..<n).map { [eNorm[$0], lowN[$0], midN[$0], highN[$0]] }
    let ssmRMS = rbfSSM(rmsFeats)

    // SSM de timbre/harmonia (chroma + MFCC z-scored)
    var chromaMFCCFeats: [[Double]] = Array(repeating: [], count: n)
    var mfccZ: [[Double]] = Array(repeating: Array(repeating: 0.0, count: profile.mfcc.count), count: n)
    if !profile.mfcc.isEmpty {
        for r in 0..<profile.mfcc.count {
            let col = profile.mfcc[r].map(Double.init)
            let m = mean(col[...])
            let sd = stdDev(col) + 1e-6
            for i in 0..<n { mfccZ[i][r] = 0.45 * (col[i] - m) / sd }
        }
    }
    for i in 0..<n {
        let cVec = profile.chroma.map { Double($0[i]) }
        let cNorm = sqrt(cVec.reduce(0.0) { $0 + $1 * $1 }) + 1e-8
        chromaMFCCFeats[i] = cVec.map { $0 / cNorm } + mfccZ[i]
    }
    let ssmMFCC = selfSimilarityMatrix(chromaMFCCFeats)

    func geomNov(_ hw: Int) -> [Double] {
        let nr = footeNovelty(ssmRMS, halfWidth: hw)
        let nm = footeNovelty(ssmMFCC, halfWidth: hw)
        let mr = nr.max() ?? 0.0
        let mm = nm.max() ?? 0.0
        if mr > 1e-8 && mm > 1e-8 {
            var g = (0..<n).map { sqrt(max(0.0, nr[$0]) * max(0.0, nm[$0])) }
            let mg = g.max() ?? 0.0
            if mg > 1e-8 { for i in 0..<n { g[i] /= mg } }
            return g
        }
        return mr >= mm ? nr : nm
    }

    let hw4 = n < 128 ? bpb * 2 : bpb * 4
    let hw8 = n < 128 ? bpb * 4 : bpb * 8
    let nov4 = geomNov(hw4)
    let nov8 = geomNov(hw8)
    var novelty = (0..<n).map { 0.45 * nov4[$0] + 0.55 * nov8[$0] }
    if let mn = novelty.max(), mn > 1e-8 {
        for i in 0..<n { novelty[i] /= mn }
    }

    let rawPeaks = pickNoveltyPeaks(novelty, minDistance: max(8, bpb * 2), threshold: 0.22)
    var ssmSnapped: Set<Int> = []
    for p in rawPeaks {
        let bBar = grid.snapToBar(Double(p))
        let bPhrase = grid.snapToPhrase(Double(p), phraseBars: 4)
        let b: Int
        if abs(bBar - bPhrase) <= bpb {
            let sharp = bBar != bPhrase && novelty[bBar] >= 0.72 && novelty[bPhrase] < 0.25
            b = sharp ? bBar : bPhrase
        } else {
            b = bBar
        }
        if b >= 4 && b <= n - 4 { ssmSnapped.insert(b) }
    }

    let allDrops = drops ?? detectAllDrops(profile, grid: grid)
    var dropAnchors = Set(allDrops)
    if let d = dropBeat { dropAnchors.insert(d) }
    var snappedDrops: Set<Int> = []
    for d in dropAnchors {
        let db = grid.snapToBar(Double(d))
        if db >= 4 && db <= n - 4 { snappedDrops.insert(db) }
    }

    let minSec = bpb * 2
    let merged: [Int]
    if let sb = sectionBoundaries, !sb.isEmpty {
        var chosen: [Int] = []
        for b in snappedDrops.sorted() where b >= minSec && b <= n - minSec && chosen.allSatisfy({ abs(b - $0) >= minSec }) {
            chosen.append(b)
        }
        for raw in sb {
            let ab = grid.snapToBar(Double(raw))
            if ab >= minSec && ab <= n - minSec && chosen.allSatisfy({ abs(ab - $0) >= minSec }) {
                chosen.append(ab)
            }
        }
        for b in ssmSnapped.sorted() where b >= minSec && b <= n - minSec && chosen.allSatisfy({ abs(b - $0) >= minSec }) {
            chosen.append(b)
        }
        merged = [0] + chosen.sorted() + [n]
    } else {
        let bounds = ([0, n] + Array(ssmSnapped) + Array(snappedDrops)).sorted()
        var m = [bounds[0]]
        for b in bounds.dropFirst().dropLast() {
            if b - m.last! >= minSec && bounds.last! - b >= minSec { m.append(b) }
        }
        m.append(bounds.last!)
        merged = m
    }

    let lowLin = profile.lowDB.map { pow(10.0, Double($0) / 20.0) }
    let p90Low = percentile(lowLin, 90.0) + 1e-8
    let lowNorm = lowLin.map { $0 / p90Low }
    let globalE = mean(eNorm[...])

    let paceArr = (paceByBeat?.count == n) ? paceByBeat : nil
    let bassArr = (bassActivity?.count == n) ? bassActivity : nil
    let drumArr = (drumActivity?.count == n) ? drumActivity : nil
    let globalPace: Double = {
        guard let p = paceArr else { return 0.0 }
        let pos = p.filter { $0 > 0 }
        return pos.isEmpty ? mean(p[...]) : mean(pos[...])
    }()
    let globalBass = bassArr.map { mean($0[...]) } ?? 0.0
    let globalDrum = drumArr.map { mean($0[...]) } ?? 0.0

    var sections: [AutoMixSection] = []
    let nSecs = merged.count - 1
    for i in 0..<nSecs {
        let s0 = merged[i], s1 = merged[i + 1]
        let segE = mean(eNorm, s0, s1)
        let segLow = mean(lowNorm, s0, s1)
        let segSlope = (s1 - s0 >= 4) ? (eNorm[s1 - 1] - eNorm[s0]) : 0.0
        let nextE = (i + 1 < nSecs) ? mean(eNorm, merged[i + 1], merged[i + 2]) : segE
        let hasDrop = dropAnchors.contains { $0 >= s0 && $0 < s1 }

        let segPace = paceArr.map { mean($0, s0, s1) }
        let nextPace = (i + 1 < nSecs) ? paceArr.map { mean($0, merged[i + 1], merged[i + 2]) } : nil
        var paceSlope = 0.0
        if let p = paceArr, s1 - s0 >= 4, globalPace > 1e-6 {
            let mid = (s0 + s1) / 2
            paceSlope = (mean(p, mid, s1) - mean(p, s0, mid)) / globalPace
        }
        let segBass = bassArr.map { mean($0, s0, s1) }
        let nextBass = (i + 1 < nSecs) ? bassArr.map { mean($0, merged[i + 1], merged[i + 2]) } : nil
        let segDrum = drumArr.map { mean($0, s0, s1) }

        let noRhythm = (segBass ?? 1) < 0.20 && (segDrum ?? 1) < 0.20 && segBass != nil && segDrum != nil
        let appleDrop = segBass != nil && segDrum != nil
            && segBass! >= max(0.55, globalBass * 1.15)
            && segDrum! >= max(0.55, globalDrum * 1.10)
            && segE >= globalE
            && (segPace == nil || globalPace <= 1e-6 || segPace! >= globalPace * 0.95)
        let appleBuildup = i < nSecs - 1 && (
            paceSlope > 0.10
            || (nextBass != nil && segBass != nil && (nextBass! - segBass!) >= 0.30 && (segDrum ?? 0) >= 0.30)
            || (nextPace != nil && segPace != nil && globalPace > 1e-6 && (nextPace! - segPace!) / globalPace >= 0.18 && nextPace! >= globalPace * 0.95 && nextE >= segE && segE >= globalE * 0.65)
        )
        let appleBreakdown = (segDrum != nil && segDrum! < 0.28 && (segBass ?? 0) < 0.30 && segE < globalE * 0.98)
            || (segPace != nil && globalPace > 1e-6 && segPace! < globalPace * 0.78 && segE < globalE * 0.92 && (segDrum ?? 0) < 0.45)

        let label: AutoMixSectionLabel
        if i == 0 && (segE < globalE * 0.95 || s1 <= min(64, n / 4)) {
            label = .intro
        } else if i == nSecs - 1 && (segE < globalE * 0.95 || (n - s0) <= min(64, n / 4)) {
            label = .outro
        } else if hasDrop && segE >= globalE * 0.90 && !(appleBuildup && (segBass ?? 1) < 0.25) {
            label = .drop
        } else if (!noRhythm && segE >= globalE * 1.08 && segLow >= 0.72) || appleDrop {
            label = .drop
        } else if ((segSlope > 0.12 || nextE > segE * 1.25) && i < nSecs - 1) || appleBuildup {
            label = .buildup
        } else if (segE < globalE * 0.78 && segLow < 0.65) || appleBreakdown {
            label = .breakdown
        } else {
            label = .verse
        }
        sections.append(try! AutoMixSection(startBeat: s0, endBeat: s1, label: label, energy: segE))
    }
    return sections
}

public func findCueCandidates(
    _ profile: BeatSpectralProfile,
    sections: [AutoMixSection],
    grid: BeatGrid,
    transitionBeats: Int = 16,
    maxCandidates: Int = 5,
    phraseBoundaries: [Int]? = nil
) -> (cueIn: [Int], cueOut: [Int]) {
    let n = profile.count
    let bpb = grid.beatsPerBar
    let win = min(transitionBeats, max(4, n / 4))
    let eNorm = profile.energyNormalized().map(Double.init)

    var secLabel = Array(repeating: AutoMixSectionLabel.verse, count: n)
    var secStarts: Set<Int> = []
    for sec in sections {
        secStarts.insert(sec.startBeat)
        for b in sec.startBeat..<min(n, sec.endBeat) { secLabel[b] = sec.label }
    }
    var applePhraseSet: Set<Int> = []
    if let pbs = phraseBoundaries {
        for pb in pbs {
            applePhraseSet.insert(pb)
            let sn = grid.snapToBar(Double(pb))
            if abs(sn - pb) <= 1 { applePhraseSet.insert(sn) }
        }
    }

    let inLimit = max(bpb * 2, min(n - win - bpb, Int(Double(n) * 0.45)))
    var inScored: [(Double, Int)] = []
    for b in stride(from: grid.downbeatPhase, to: max(grid.downbeatPhase + 1, inLimit), by: bpb) {
        if b + win > n { break }
        let wVoc = meanF(profile.vocalActivity, b, b + win)
        let wPerc = meanF(profile.percussiveRatio, b, b + win)
        let wE = mean(eNorm, b, b + win)
        if wE < 0.06 { continue }
        let isPhrase = ((b - grid.downbeatPhase) % (bpb * 4) == 0) ? 1.0 : 0.0
        let isApple = applePhraseSet.contains(b) ? 1.0 : 0.0
        let isSec = secStarts.contains(b) ? 1.0 : 0.0
        let lblBonus: Double = secLabel[b] == .intro ? 0.25 : ((secLabel[b] == .verse || secLabel[b] == .buildup) ? 0.12 : 0.0)
        let earlyBonus = 0.20 * (1.0 - Double(b) / max(1.0, Double(inLimit)))
        let score = 0.35 * (1.0 - wVoc) + 0.20 * wPerc + 0.15 * isPhrase + 0.18 * isApple + 0.20 * isSec + lblBonus + earlyBonus
        inScored.append((score, b))
    }
    inScored.sort { $0.0 > $1.0 }
    var cueIn: [Int] = []
    for (_, b) in inScored {
        if cueIn.allSatisfy({ abs(b - $0) >= bpb * 2 }) { cueIn.append(b) }
        if cueIn.count >= maxCandidates { break }
    }
    if cueIn.isEmpty { cueIn = [grid.downbeatPhase] }

    let outStart = max(win + bpb, Int(Double(n) * 0.50))
    let outEnd = max(outStart + 1, n - bpb)
    var outScored: [(Double, Int)] = []
    for b in stride(from: grid.snapToBar(Double(outStart), direction: .ceil), through: min(n, outEnd), by: bpb) {
        if b - win < 0 { continue }
        let wVoc = meanF(profile.vocalActivity, b - win, b)
        let wPerc = meanF(profile.percussiveRatio, b - win, b)
        let wE = mean(eNorm, b - win, b)
        if wE < 0.05 { continue }
        let isPhrase = ((b - grid.downbeatPhase) % (bpb * 4) == 0) ? 1.0 : 0.0
        let isApple = (applePhraseSet.contains(b) || applePhraseSet.contains(b - win)) ? 1.0 : 0.0
        let isSec = (secStarts.contains(b) || secStarts.contains(b - win)) ? 1.0 : 0.0
        let lbl = secLabel[min(n - 1, max(0, b - 1))]
        let lblBonus: Double = lbl == .outro ? 0.30 : (lbl == .breakdown ? 0.18 : 0.05)
        let posRatio = Double(b) / max(1.0, Double(n))
        let posBonus = max(0.0, 0.20 * (1.0 - abs(posRatio - 0.85) / 0.35))
        let score = 0.35 * (1.0 - wVoc) + 0.15 * wPerc + 0.15 * isPhrase + 0.18 * isApple + 0.20 * isSec + lblBonus + posBonus
        outScored.append((score, b))
    }
    outScored.sort { $0.0 > $1.0 }
    var cueOut: [Int] = []
    for (_, b) in outScored {
        if cueOut.allSatisfy({ abs(b - $0) >= bpb * 2 }) { cueOut.append(b) }
        if cueOut.count >= maxCandidates { break }
    }
    if cueOut.isEmpty {
        cueOut = [max(grid.downbeatPhase + bpb * 2, grid.snapToBar(Double(n - bpb), direction: .floor))]
    }
    return (cueIn, cueOut)
}

public func vocalBoundaryCleanliness(_ profile: BeatSpectralProfile, startBeat: Int, lengthBeats: Int) -> Double {
    let n = profile.count
    let endBeat = startBeat + lengthBeats - 1
    guard n > 0, lengthBeats > 0, startBeat >= 0, endBeat < n else { return 0.0 }
    let vStart = min(max(Double(profile.vocalActivity[startBeat]), 0.0), 1.0)
    let vEnd = min(max(Double(profile.vocalActivity[endBeat]), 0.0), 1.0)
    let maxVoc = max(vStart, vEnd)
    let edgeVoc = 0.5 * (vStart + vEnd)
    let seamGrad = abs(vEnd - vStart)
    let prevGrad = startBeat > 0 ? abs(vStart - min(max(Double(profile.vocalActivity[startBeat - 1]), 0.0), 1.0)) : 0.0
    let nextGrad = (endBeat + 1 < n) ? abs(min(max(Double(profile.vocalActivity[endBeat + 1]), 0.0), 1.0) - vEnd) : 0.0
    let edgeGrad = max(seamGrad, prevGrad, nextGrad)
    let penalty = 0.70 * min(1.0, maxVoc * 1.25) + 0.20 * edgeVoc + 0.15 * min(1.0, edgeGrad)
    return min(max(1.0 - penalty, 0.0), 1.0)
}

public func strongWeakBeatAlignmentScore(
    _ profileA: BeatSpectralProfile,
    _ profileB: BeatSpectralProfile,
    cueOutA: Int,
    cueInB: Int,
    nBeats: Int
) -> Double {
    guard nBeats > 0, profileA.count > 0, profileB.count > 0 else { return 0.0 }
    let pa = profileA.sliceBeats(cueOutA - nBeats, cueOutA)
    let pb = profileB.sliceBeats(cueInB, cueInB + nBeats)
    func powBand(_ p: BeatSpectralProfile) -> [Double] {
        (0..<p.count).map { i in
            let l = pow(10.0, min(max(Double(p.lowDB[i]), -80.0), 0.0) / 20.0)
            let m = pow(10.0, min(max(Double(p.midDB[i]), -80.0), 0.0) / 20.0)
            let v = l + 0.5 * m
            return v * v
        }
    }
    let a = powBand(pa), b = powBand(pb)
    let ma = mean(a[...]), mb = mean(b[...])
    let da = a.map { $0 - ma }, db = b.map { $0 - mb }
    let na = sqrt(da.reduce(0.0) { $0 + $1 * $1 })
    let nb = sqrt(db.reduce(0.0) { $0 + $1 * $1 })
    if na <= 1e-8 && nb <= 1e-8 { return 1.0 }
    if na <= 1e-8 || nb <= 1e-8 { return 0.5 }
    let dot = zip(da, db).reduce(0.0) { $0 + $1.0 * $1.1 }
    return min(max(0.5 * (dot / (na * nb) + 1.0), 0.0), 1.0)
}

public func findLoopCandidates(
    _ profile: BeatSpectralProfile,
    sections: [AutoMixSection],
    grid: BeatGrid,
    maxCandidates: Int = 12
) -> [LoopCandidate] {
    let n = profile.count
    let bpb = max(1, grid.beatsPerBar)
    guard n >= bpb else { return [] }
    let eNorm = profile.energyNormalized().map(Double.init)

    let chromaN: [[Double]] = (0..<n).map { i in
        let col = profile.chroma.map { Double($0[i]) }
        let norm = sqrt(col.reduce(0.0) { $0 + $1 * $1 }) + 1e-8
        return col.map { $0 / norm }
    }
    var secLabel = Array(repeating: AutoMixSectionLabel.verse, count: n)
    for sec in sections {
        for b in sec.startBeat..<min(n, sec.endBeat) { secLabel[b] = sec.label }
    }
    let lengths = [bpb, bpb * 2, bpb * 4, bpb * 8].filter { $0 <= n }
    var scored: [LoopCandidate] = []
    for length in lengths {
        for b in stride(from: grid.downbeatPhase, through: n - length, by: bpb) {
            if profile.vocalActivity[b] > 0.35 || profile.vocalActivity[b + length - 1] > 0.35 { continue }
            let eWin = Array(eNorm[b..<(b + length)])
            let meanE = mean(eWin[...])
            if meanE < 0.14 { continue }
            let vocMean = meanF(profile.vocalActivity, b, b + length)
            let percMean = meanF(profile.percussiveRatio, b, b + length)
            let rmsStd = stdDev(eWin)
            let eSeam = 1.0 - min(1.0, abs(eWin.last! - eWin.first!) * 1.8)
            let cSeam = min(max(zip(chromaN[b + length - 1], chromaN[b]).reduce(0.0) { $0 + $1.0 * $1.1 }, 0.0), 1.0)
            let steadiness = min(max(1.0 - rmsStd * 2.2, 0.0), 1.0)
            let vbc = vocalBoundaryCleanliness(profile, startBeat: b, lengthBeats: length)
            let seamQuality = 0.35 * eSeam + 0.25 * cSeam + 0.20 * steadiness + 0.20 * vbc
            let lbl = secLabel[b]
            let lenBonus: Double = length == bpb * 2 ? 0.06 : (length == bpb * 4 ? 0.04 : (length == bpb * 8 ? 0.02 : 0.0))

            let kind: LoopCandidateKind
            let score: Double
            if lbl == .buildup {
                kind = .buildupGroove
                score = 0.34 * meanE + 0.24 * percMean + 0.24 * seamQuality + lenBonus
            } else if vocMean >= 0.25 && meanE >= 0.35 {
                kind = .vocalHook
                score = 0.32 * vocMean + 0.26 * meanE + 0.24 * seamQuality + lenBonus
            } else {
                kind = .instrumentalGroove
                let lblBonus: Double = (lbl == .outro || lbl == .intro) ? 0.12 : (lbl == .drop ? 0.08 : 0.0)
                score = 0.32 * (1.0 - vocMean) + 0.22 * percMean + 0.22 * seamQuality + 0.08 * min(1.0, meanE * 1.2) + lblBonus + lenBonus
            }
            scored.append(try! LoopCandidate(startBeat: b, lengthBeats: length, kind: kind,
                                             score: min(max(score, 0.0), 1.2), vocalMean: vocMean, energy: meanE))
        }
    }
    scored.sort { $0.score > $1.score }
    func conflicts(_ a: LoopCandidate, _ b: LoopCandidate) -> Bool {
        if a.kind != b.kind { return false }
        let inter = max(0, min(a.startBeat + a.lengthBeats, b.startBeat + b.lengthBeats) - max(a.startBeat, b.startBeat))
        if a.lengthBeats == b.lengthBeats {
            return abs(a.startBeat - b.startBeat) < bpb || inter > (b.lengthBeats >= bpb * 8 ? b.lengthBeats / 2 : 0)
        }
        return a.startBeat == b.startBeat || Double(inter) / Double(max(a.lengthBeats, b.lengthBeats)) > 0.75
    }
    var chosen: [LoopCandidate] = []
    for cand in scored {
        if chosen.count >= maxCandidates { break }
        if chosen.contains(where: { conflicts(cand, $0) }) { continue }
        chosen.append(cand)
    }
    return chosen.sorted { $0.score > $1.score }
}

public func findHighlights(
    _ profile: BeatSpectralProfile,
    sections: [AutoMixSection],
    grid: BeatGrid,
    dropBeat: Int? = nil,
    maxHighlights: Int = 4,
    drops: [Int]? = nil
) -> [HighlightSegment] {
    let n = profile.count
    let bpb = max(1, grid.beatsPerBar)
    guard n >= bpb * 4 else { return [] }
    let eNorm = profile.energyNormalized().map(Double.init)
    let lowLin = profile.lowDB.map { pow(10.0, Double($0) / 20.0) }
    let p95Low = percentile(lowLin, 95.0) + 1e-8
    let lowNorm = lowLin.map { $0 / p95Low }

    var candidates: [HighlightSegment] = []
    var dropList = drops ?? (dropBeat.map { [$0] } ?? [])
    if let d = dropBeat, !dropList.contains(d) { dropList.insert(d, at: 0) }
    for dIdx in dropList {
        let dBar = grid.snapToBar(Double(dIdx))
        let pre = min(dBar, bpb * 2)
        let hStart = max(grid.downbeatPhase, dBar - pre)
        let hEnd = min(n, grid.snapToBar(Double(min(n, dBar + bpb * 10)), direction: .floor))
        if hEnd - hStart >= bpb * 4 {
            let segE = mean(eNorm, hStart, hEnd)
            let segL = mean(lowNorm, dBar, min(n, dBar + bpb * 4))
            candidates.append(try! HighlightSegment(startBeat: hStart, endBeat: hEnd, label: "buildup_to_drop",
                                                      score: min(max(0.55 * segE + 0.35 * min(1.0, segL) + 0.20, 0.0), 1.2), energy: segE))
        }
    }
    for sec in sections where sec.beats >= bpb * 3 {
        let segE = mean(eNorm, sec.startBeat, sec.endBeat)
        let segP = meanF(profile.percussiveRatio, sec.startBeat, sec.endBeat)
        if sec.label == .drop {
            candidates.append(try! HighlightSegment(startBeat: sec.startBeat, endBeat: sec.endBeat, label: "main_drop",
                                                      score: min(max(0.65 * segE + 0.25 * segP + 0.15, 0.0), 1.2), energy: segE))
        } else if (sec.label == .verse || sec.label == .buildup) && segE >= 0.55 {
            candidates.append(try! HighlightSegment(startBeat: sec.startBeat, endBeat: sec.endBeat,
                                                      label: sec.label == .verse ? "peak_chorus" : "buildup_groove",
                                                      score: min(max(0.60 * segE + 0.30 * segP, 0.0), 1.1), energy: segE))
        }
    }
    let win = min(bpb * 8, max(bpb * 4, n / 2))
    var bestWScore = -1.0
    var bestWStart = grid.downbeatPhase
    for b in stride(from: grid.downbeatPhase, through: max(grid.downbeatPhase, n - win), by: bpb) {
        let sc = 0.70 * mean(eNorm, b, b + win) + 0.30 * meanF(profile.percussiveRatio, b, b + win)
        if sc > bestWScore { bestWScore = sc; bestWStart = b }
    }
    if bestWScore > 0 {
        let hEnd = min(n, bestWStart + win)
        candidates.append(try! HighlightSegment(startBeat: bestWStart, endBeat: hEnd, label: "peak_energy",
                                                  score: bestWScore, energy: mean(eNorm, bestWStart, hEnd)))
    }
    candidates.sort { $0.score > $1.score }
    var selected: [HighlightSegment] = []
    for cand in candidates {
        if selected.contains(where: { abs(cand.startBeat - $0.startBeat) < bpb * 2 && abs(cand.endBeat - $0.endBeat) < bpb * 2 }) { continue }
        selected.append(cand)
        if selected.count >= maxHighlights { break }
    }
    return selected
}
