import Foundation

/// Sequenciamento ótimo do setlist v2 (Held-Karp exato até 12 faixas; 2-opt + Or-opt acima).
public enum AutoMixSequencer {
    private static let wStretch = 0.36
    private static let wHarmony = 0.36
    private static let wTimbre = 0.16
    private static let wEnergy = 0.12
    private static let wArcSlot = 0.22
    public static let exactLimit = 12
    private static let maxLocalIters = 400

    private static func timbreSimilarity(_ embA: [Double], _ embB: [Double]) -> Double {
        guard !embA.isEmpty, embA.count == embB.count else { return 0.5 }
        var dot = 0.0, na2 = 0.0, nb2 = 0.0
        for i in embA.indices {
            dot += embA[i] * embB[i]
            na2 += embA[i] * embA[i]
            nb2 += embB[i] * embB[i]
        }
        let den = na2.squareRoot() * nb2.squareRoot() + 1e-8
        return min(1.0, max(0.0, 0.5 * (dot / den + 1.0)))
    }

    /// As partes da nota de um par (A saindo, B entrando), cada uma de 0 a 1, e a nota ponderada que o sequenciador usa.
    public struct PartesDaNota: Sendable, Equatable {
        public let bpm: Double
        public let harmonia: Double
        public let timbre: Double
        public let energia: Double
        /// A relação Camelot e o pitch shift sugerido (semitons em B), do `harmonicCompatibility`.
        public let relacao: String
        public let pitchShift: Int

        public var total: Double { wStretch * bpm + wHarmony * harmonia + wTimbre * timbre + wEnergy * energia }
    }

    public static func pairScore(_ fa: TrackFacts, _ fb: TrackFacts, options: PlanOptions) -> Double {
        partesDaNota(fa.analysis, fb.analysis, options: options).total
    }

    public static func partesDaNota(_ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis, options: PlanOptions) -> PartesDaNota {
        let scale = tempoScaleFor(bpmA: a.bpm, bpmB: b.bpm)
        let stretch = transitionStretchCost(bpmA: a.bpm, bpmB: b.bpm * scale)
        let sBPM = min(1.0, max(0.0, 1.0 - stretch / 0.25))
        let harmonia = harmonicCompatibility(a.key, b.key, allowPitchShift: options.allowPitchShift)
        let sTimbre = timbreSimilarity(a.embedding, b.embedding)
        let eJump = trackEnergy(b) - trackEnergy(a)
        let sEnergy: Double
        if eJump >= 0.0 {
            sEnergy = max(0.75, 1.0 - max(0.0, eJump - 0.45) * 0.5)
        } else {
            sEnergy = max(0.0, 1.0 - max(0.0, -eJump - 0.18) * 1.4)
        }
        return PartesDaNota(bpm: sBPM, harmonia: harmonia.score, timbre: sTimbre, energia: sEnergy, relacao: harmonia.relation,
                            pitchShift: harmonia.pitchShift)
    }

    public static func buildCostMatrices(_ facts: [TrackFacts], options: PlanOptions) -> (edgeCost: [[Double]], slotCost: [[Double]]) {
        let n = facts.count
        var edgeCost = Array(repeating: [Double](repeating: 1e6, count: n), count: n)
        for i in 0..<n {
            for j in 0..<n where i != j {
                edgeCost[i][j] = 1.0 - pairScore(facts[i], facts[j], options: options)
            }
        }
        let energies = facts.map { trackEnergy($0.analysis) }
        let eMin = energies.min() ?? 0.5
        let eMax = energies.max() ?? 0.5
        let eRel: [Double] = (eMax - eMin > 1e-4)
            ? energies.map { 0.25 + 0.70 * ($0 - eMin) / (eMax - eMin) }
            : [Double](repeating: 0.65, count: n)
        let arcTarget = targetEnergyCurve(count: n, arc: options.energyArc)
        var slotCost = Array(repeating: [Double](repeating: 0.0, count: n), count: n)
        for pos in 0..<n {
            for idx in 0..<n {
                slotCost[pos][idx] = wArcSlot * abs(eRel[idx] - arcTarget[pos])
            }
        }
        return (edgeCost, slotCost)
    }

    public static func pathCost(_ order: [Int], edgeCost: [[Double]], slotCost: [[Double]]) -> Double {
        var total = 0.0
        for (pos, idx) in order.enumerated() {
            total += slotCost[pos][idx]
        }
        if order.count > 1 {
            for i in 0..<(order.count - 1) {
                total += edgeCost[order[i]][order[i + 1]]
            }
        }
        return total
    }

    public static func orderCost(_ facts: [TrackFacts], order: [Int], options: PlanOptions) -> Double {
        guard facts.count > 1 else { return 0.0 }
        let (edgeCost, slotCost) = buildCostMatrices(facts, options: options)
        return pathCost(order, edgeCost: edgeCost, slotCost: slotCost)
    }

    private static func heldKarp(edgeCost: [[Double]], slotCost: [[Double]]) -> [Int] {
        let n = edgeCost.count
        let totalMasks = 1 << n
        let fullMask = totalMasks - 1
        let inf = 1e18
        var dp = [Double](repeating: inf, count: totalMasks * n)
        var parent = [Int](repeating: -1, count: totalMasks * n)

        for i in 0..<n {
            dp[(1 << i) * n + i] = slotCost[0][i]
        }
        for mask in 1...fullMask {
            let pos = mask.nonzeroBitCount
            if pos >= n { continue }
            let rowBase = mask * n
            for last in 0..<n {
                let cur = dp[rowBase + last]
                if cur >= inf * 0.5 { continue }
                var rem = fullMask ^ mask
                while rem != 0 {
                    let lsb = rem & -rem
                    let nxt = lsb.trailingZeroBitCount
                    rem ^= lsb
                    let cand = cur + edgeCost[last][nxt] + slotCost[pos][nxt]
                    let nidx = (mask | lsb) * n + nxt
                    if cand < dp[nidx] {
                        dp[nidx] = cand
                        parent[nidx] = last
                    }
                }
            }
        }
        var cur = 0
        var best = inf
        let fullBase = fullMask * n
        for i in 0..<n {
            if dp[fullBase + i] < best {
                best = dp[fullBase + i]
                cur = i
            }
        }
        var order = [Int](repeating: 0, count: n)
        var mask = fullMask
        for idx in stride(from: n - 1, through: 0, by: -1) {
            order[idx] = cur
            let prev = parent[mask * n + cur]
            mask ^= (1 << cur)
            cur = prev
        }
        return order
    }

    private static func greedyMultistart(edgeCost: [[Double]], slotCost: [[Double]]) -> ([Int], Double) {
        let n = edgeCost.count
        var bestOrder = Array(0..<n)
        var bestC = pathCost(bestOrder, edgeCost: edgeCost, slotCost: slotCost)
        for start in 0..<n {
            var order = [start]
            order.reserveCapacity(n)
            var used = [Bool](repeating: false, count: n)
            used[start] = true
            for pos in 1..<n {
                let last = order[order.count - 1]
                var bestNext = -1
                var bestStep = Double.infinity
                for j in 0..<n where !used[j] {
                    let step = edgeCost[last][j] + slotCost[pos][j]
                    if step < bestStep {
                        bestStep = step
                        bestNext = j
                    }
                }
                order.append(bestNext)
                used[bestNext] = true
            }
            let c = pathCost(order, edgeCost: edgeCost, slotCost: slotCost)
            if c + 1e-12 < bestC {
                bestC = c
                bestOrder = order
            }
        }
        return (bestOrder, bestC)
    }

    private static func try2Opt(_ order: [Int], bestC: Double, edgeCost: [[Double]], slotCost: [[Double]]) -> ([Int], Double, Bool) {
        let n = order.count
        guard n >= 2 else { return (order, bestC, false) }
        for i in 0..<(n - 1) {
            for j in (i + 2)...n {
                var cand = order
                cand[i..<j].reverse()
                let c = pathCost(cand, edgeCost: edgeCost, slotCost: slotCost)
                if c + 1e-9 < bestC {
                    return (cand, c, true)
                }
            }
        }
        return (order, bestC, false)
    }

    private static func tryOrOpt(_ order: [Int], bestC: Double, edgeCost: [[Double]], slotCost: [[Double]]) -> ([Int], Double, Bool) {
        let n = order.count
        for segLen in [1, 2, 3] where segLen < n {
            for i in 0...(n - segLen) {
                let block = Array(order[i..<(i + segLen)])
                var rest = order
                rest.removeSubrange(i..<(i + segLen))
                for k in 0...rest.count where k != i {
                    var cand = rest
                    cand.insert(contentsOf: block, at: k)
                    let c = pathCost(cand, edgeCost: edgeCost, slotCost: slotCost)
                    if c + 1e-9 < bestC {
                        return (cand, c, true)
                    }
                }
            }
        }
        return (order, bestC, false)
    }

    private static func heuristicSequence(edgeCost: [[Double]], slotCost: [[Double]]) -> [Int] {
        var (order, bestC) = greedyMultistart(edgeCost: edgeCost, slotCost: slotCost)
        for _ in 0..<maxLocalIters {
            let (o2, c2, imp2) = try2Opt(order, bestC: bestC, edgeCost: edgeCost, slotCost: slotCost)
            if imp2 { order = o2; bestC = c2; continue }
            let (o3, c3, imp3) = tryOrOpt(order, bestC: bestC, edgeCost: edgeCost, slotCost: slotCost)
            order = o3; bestC = c3
            if !imp3 { break }
        }
        return order
    }

    public static func sequence(_ facts: [TrackFacts], options: PlanOptions) -> [Int] {
        let n = facts.count
        if n <= 1 || options.energyArc == .keepOrder {
            return Array(0..<n)
        }
        let (edgeCost, slotCost) = buildCostMatrices(facts, options: options)
        if n <= exactLimit {
            return heldKarp(edgeCost: edgeCost, slotCost: slotCost)
        }
        return heuristicSequence(edgeCost: edgeCost, slotCost: slotCost)
    }
}
