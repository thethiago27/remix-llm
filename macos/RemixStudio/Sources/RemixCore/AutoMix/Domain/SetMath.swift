import Foundation

/// Matemática pura de setlist: distância de andamento, energia e curva de arco.
public func effectiveBPMDistance(bpmA: Double, bpmB: Double) -> Double {
    guard bpmA > 0, bpmB > 0 else { return 1.0 }
    let d1 = abs(log(bpmB / bpmA))
    let d2 = abs(log((bpmB * 2.0) / bpmA)) + 0.04
    let d3 = abs(log((bpmB * 0.5) / bpmA)) + 0.04
    return min(d1, d2, d3)
}

/// Pontuação [0, 1] de facilidade de beatmatching entre duas faixas.
public func bpmCompatibility(bpmA: Double, bpmB: Double) -> Double {
    let diff = effectiveBPMDistance(bpmA: bpmA, bpmB: bpmB)
    return exp(-pow(diff / 0.13, 1.6))
}

/// Energia [0, 1] para o arco do set: `meanEnergy`, misturada com `pace` da Apple quando disponível.
public func trackEnergy(_ analysis: AutoMixTrackAnalysis) -> Double {
    guard let pace = analysis.meanPaceIntensity else { return analysis.meanEnergy }
    return 0.65 * analysis.meanEnergy + 0.35 * pace
}

/// Energia alvo [0, 1] por posição do setlist.
public func targetEnergyCurve(count n: Int, arc: EnergyArc) -> [Double] {
    guard n > 1 else { return [0.7] }
    let u = (0..<n).map { Double($0) / Double(n - 1) }
    let cycles = max(1.0, Double(n) / 4.0)
    switch arc {
    case .ascending:
        if n <= 4 {
            return u.map { 0.30 + 0.65 * $0 }
        }
        return u.map { x in
            let wave = 0.07 * sin(2.0 * .pi * cycles * x)
            return min(max(0.30 + 0.62 * x + wave, 0.20), 0.98)
        }
    case .clubPeak:
        return u.map { x in
            let wave = 0.16 * sin(2.0 * .pi * cycles * x - 0.35) + 0.06 * sin(.pi * x)
            return min(max(0.76 + wave, 0.45), 0.98)
        }
    case .chill:
        return u.map { x in
            let wave = 0.12 * sin(2.0 * .pi * cycles * x) + 0.06 * sin(.pi * x)
            return min(max(0.36 + wave, 0.20), 0.62)
        }
    case .warmupPeakCooldown, .keepOrder:
        return u.map { x in
            let base = 0.35 + 0.60 * exp(-pow(x - 0.68, 2.0) / (2.0 * 0.28 * 0.28))
            if n >= 5 {
                let wave = 0.09 * sin(2.0 * .pi * max(1.5, cycles) * x)
                return min(max(base + wave, 0.25), 0.98)
            }
            return base
        }
    }
}
