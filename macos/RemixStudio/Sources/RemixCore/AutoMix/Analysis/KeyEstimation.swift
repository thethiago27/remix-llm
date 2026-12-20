import Foundation

private let shaathMaj: [Double] = [6.6, 2.0, 3.5, 2.3, 4.6, 4.0, 2.5, 5.2, 2.4, 3.7, 2.3, 3.4]
private let shaathMin: [Double] = [6.5, 2.7, 3.5, 5.4, 2.6, 3.5, 2.5, 5.2, 4.0, 2.7, 4.3, 3.2]
private let ksMaj: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
private let ksMin: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]
private let tempMaj: [Double] = [5.0, 2.0, 3.5, 2.0, 4.5, 4.0, 2.0, 4.5, 2.0, 3.5, 1.5, 4.0]
private let tempMin: [Double] = [5.0, 2.0, 3.5, 4.5, 2.0, 4.0, 2.0, 4.5, 3.5, 2.0, 1.5, 4.0]

private func normProfile(_ p: [Double]) -> [Double] {
    let mean = p.reduce(0, +) / Double(max(1, p.count))
    let z = p.map { $0 - mean }
    let norm = sqrt(z.reduce(0) { $0 + $1 * $1 }) + 1e-8
    return z.map { $0 / norm }
}

private let ensembleMaj: [Double] = {
    let a = normProfile(shaathMaj), b = normProfile(ksMaj), c = normProfile(tempMaj)
    return normProfile((0..<12).map { 0.45 * a[$0] + 0.35 * b[$0] + 0.20 * c[$0] })
}()

private let ensembleMin: [Double] = {
    let a = normProfile(shaathMin), b = normProfile(ksMin), c = normProfile(tempMin)
    return normProfile((0..<12).map { 0.45 * a[$0] + 0.35 * b[$0] + 0.20 * c[$0] })
}()

/// Estima a tonalidade musical (24 chaves) a partir de um cromagrama `(12, T)` usando o ensemble
/// Sha'ath (0,45) + Krumhansl-Schmuckler (0,35) + Temperley (0,20).
public func estimateKeyFromChroma(_ chroma: [[Float]]) -> (key: MusicalKey, confidence: Double) {
    guard chroma.count == 12, let n = chroma.first?.count, n > 0 else {
        return (try! MusicalKey(tonic: 0, mode: .minor), 0.0)
    }
    var weights = Array(repeating: 0.0, count: n)
    for t in 0..<n {
        var s = 0.0
        for r in 0..<12 { s += Double(chroma[r][t]) }
        weights[t] = s + 1e-8
    }
    let wSum = weights.reduce(0, +)
    let vec = (0..<12).map { r in
        var acc = 0.0
        for t in 0..<n { acc += Double(chroma[r][t]) * weights[t] }
        return acc / wSum
    }
    let vecN = normProfile(vec)
    var scores: [(Double, MusicalKey)] = []
    scores.reserveCapacity(24)
    for tonic in 0..<12 {
        var sMaj = 0.0, sMin = 0.0
        for k in 0..<12 {
            let src = (k - tonic + 12) % 12
            sMaj += vecN[k] * ensembleMaj[src]
            sMin += vecN[k] * ensembleMin[src]
        }
        scores.append((sMaj, try! MusicalKey(tonic: tonic, mode: .major)))
        scores.append((sMin, try! MusicalKey(tonic: tonic, mode: .minor)))
    }
    scores.sort { $0.0 > $1.0 }
    let bestScore = scores[0].0
    let secondScore = scores[1].0
    let margin = max(0.0, bestScore - secondScore)
    let confidence = min(max(0.55 * max(0.0, bestScore) + 2.2 * margin, 0.0), 1.0)
    return (scores[0].1, confidence)
}

/// Embedding timbral normalizado a partir dos MFCCs e métricas espectrais médias.
public func computeTimbreEmbedding(_ profile: BeatSpectralProfile) -> [Double] {
    var emb: [Double] = []
    for row in profile.mfcc {
        guard !row.isEmpty else { emb.append(0); emb.append(0); continue }
        let mean = Double(row.reduce(0, +)) / Double(row.count)
        let variance = row.reduce(0.0) { let d = Double($1) - mean; return $0 + d * d } / Double(row.count)
        emb.append(mean / 100.0)
        emb.append(sqrt(variance) / 50.0)
    }
    func avg(_ v: [Float]) -> Double { v.isEmpty ? 0.0 : Double(v.reduce(0, +)) / Double(v.count) }
    emb.append(avg(profile.centroid) / 8000.0)
    emb.append(avg(profile.flatness))
    emb.append(avg(profile.percussiveRatio))
    emb.append((avg(profile.lowDB) + 60.0) / 60.0)
    emb.append((avg(profile.midDB) + 60.0) / 60.0)
    emb.append((avg(profile.highDB) + 60.0) / 60.0)
    let norm = sqrt(emb.reduce(0.0) { $0 + $1 * $1 })
    return norm > 1e-8 ? emb.map { $0 / norm } : emb
}
