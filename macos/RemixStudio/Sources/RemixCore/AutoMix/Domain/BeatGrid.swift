import Foundation

/// Perfil analítico da rampa de andamento durante uma transição.
public enum RampCurve: String, Codable, Hashable, Sendable, CaseIterable {
    case constant
    case linear
    case sCurve = "s_curve"
}

/// Direção de alinhamento ao compasso.
public enum SnapDirection: String, Sendable {
    case nearest
    case floor
    case ceil
}

/// Grade de batidas e compassos (downbeats) da faixa. Toda a lógica temporal do AutoMix opera em índices de batida.
public struct BeatGrid: Codable, Equatable, Hashable, Sendable {
    public let times: [Double]
    public let downbeats: [Int]
    public let beatsPerBar: Int

    enum CodingKeys: String, CodingKey {
        case times
        case downbeats
        case beatsPerBar = "beats_per_bar"
    }

    public init(times: [Double], downbeats: [Int] = [], beatsPerBar: Int = 4) throws {
        guard times.count >= 2 else {
            throw AutoMixDomainError.invalidValue("a grade precisa de pelo menos 2 batidas")
        }
        for i in 1..<times.count {
            guard times[i].isFinite, times[i - 1].isFinite, times[i] > times[i - 1] else {
                throw AutoMixDomainError.invalidValue("as batidas precisam estar em ordem estritamente crescente")
            }
        }
        guard beatsPerBar >= 1 else {
            throw AutoMixDomainError.invalidValue("beats_per_bar precisa ser >= 1")
        }
        for d in downbeats {
            guard d >= 0, d < times.count else {
                throw AutoMixDomainError.invalidValue("índices de downbeat fora dos limites da grade")
            }
        }
        self.times = times
        self.downbeats = downbeats
        self.beatsPerBar = beatsPerBar
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let times = try c.decode([Double].self, forKey: .times)
        let downbeats = try c.decodeIfPresent([Int].self, forKey: .downbeats) ?? []
        let beatsPerBar = try c.decodeIfPresent(Int.self, forKey: .beatsPerBar) ?? 4
        try self.init(times: times, downbeats: downbeats, beatsPerBar: beatsPerBar)
    }

    public static func regular(
        bpm: Double,
        count: Int,
        offset: Double = 0.0,
        beatsPerBar: Int = 4,
        firstDownbeat: Int = 0
    ) throws -> BeatGrid {
        guard bpm.isFinite, bpm > 0 else {
            throw AutoMixDomainError.invalidValue("BPM precisa ser maior que zero")
        }
        let step = 60.0 / bpm
        let times = (0..<count).map { offset + Double($0) * step }
        let phase = ((firstDownbeat % beatsPerBar) + beatsPerBar) % beatsPerBar
        let downbeats = Array(stride(from: phase, to: count, by: beatsPerBar))
        return try BeatGrid(times: times, downbeats: downbeats, beatsPerBar: beatsPerBar)
    }

    public var count: Int { times.count }

    public var period: Double {
        let diffs = zip(times, times.dropFirst()).map { $1 - $0 }
        return Self.median(diffs)
    }

    public var bpm: Double { 60.0 / period }

    public var downbeatPhase: Int {
        guard !downbeats.isEmpty else { return 0 }
        var counts = Array(repeating: 0, count: beatsPerBar)
        for d in downbeats {
            counts[d % beatsPerBar] += 1
        }
        var best = 0
        for k in 1..<beatsPerBar where counts[k] > counts[best] {
            best = k
        }
        return best
    }

    /// Instante (em segundos) em que a batida `beat` ocorre.
    public func time(atBeat beat: Double) -> Double {
        let last = Double(times.count - 1)
        if beat < 0 { return times[0] + beat * period }
        if beat >= last { return times[times.count - 1] + (beat - last) * period }
        let i = Int(floor(beat))
        let frac = beat - Double(i)
        return times[i] + frac * (times[i + 1] - times[i])
    }

    /// Inverso de `time(atBeat:)`: índice fracionário de batida no instante `t`.
    public func beat(atTime t: Double) -> Double {
        if t < times[0] { return (t - times[0]) / period }
        if t >= times[times.count - 1] { return Double(times.count - 1) + (t - times[times.count - 1]) / period }
        // Busca binária: primeiro índice com times[idx] > t
        var lo = 0
        var hi = times.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if times[mid] <= t { lo = mid + 1 } else { hi = mid }
        }
        let i = max(0, lo - 1)
        return Double(i) + (t - times[i]) / (times[i + 1] - times[i])
    }

    public func localBPM(atBeat beat: Double) -> Double {
        let lastInterval = times.count - 2
        let i = min(max(Int(floor(beat)), 0), lastInterval)
        return 60.0 / (times[i + 1] - times[i])
    }

    public func shifted(by offsetSeconds: Double) -> BeatGrid {
        guard abs(offsetSeconds) >= 1e-12 else { return self }
        return (try? BeatGrid(times: times.map { $0 + offsetSeconds }, downbeats: downbeats, beatsPerBar: beatsPerBar)) ?? self
    }

    public func halfTempo(phase: Int = 0) throws -> BeatGrid {
        let p = ((phase % 2) + 2) % 2
        let sub = stride(from: p, to: times.count, by: 2).map { times[$0] }
        guard sub.count >= 2 else {
            throw AutoMixDomainError.invalidValue("grade muito curta para reduzir andamento pela metade")
        }
        let db = downbeats.compactMap { d -> Int? in
            guard d >= p, (d - p) % 2 == 0 else { return nil }
            return (d - p) / 2
        }
        return try BeatGrid(times: sub, downbeats: db, beatsPerBar: beatsPerBar)
    }

    public func doubleTempo() -> BeatGrid {
        var doubled = Array(repeating: 0.0, count: 2 * times.count - 1)
        for i in 0..<times.count {
            doubled[2 * i] = times[i]
            if i + 1 < times.count {
                doubled[2 * i + 1] = 0.5 * (times[i] + times[i + 1])
            }
        }
        let db = downbeats.map { $0 * 2 }.filter { $0 < doubled.count }
        return (try? BeatGrid(times: doubled, downbeats: db, beatsPerBar: beatsPerBar)) ?? self
    }

    /// Remove jitter de quantização e outliers por ajuste linear local robusto (MAD).
    public func regularized(
        halfWindow: Int = 12,
        clipSigma: Double = 2.5,
        floorSeconds: Double = 0.002,
        maxIter: Int = 4
    ) -> BeatGrid {
        let n = times.count
        guard n >= 4 else { return self }
        let wLen = min(n, 2 * halfWindow + 1)
        var out = Array(repeating: 0.0, count: n)

        for i in 0..<n {
            let lo = max(0, min(i - halfWindow, n - wLen))
            let x = (0..<wLen).map { Double(lo + $0 - i) }
            let y = (0..<wLen).map { times[lo + $0] }
            var keep = Array(repeating: true, count: wLen)
            var value = times[i]
            for _ in 0..<maxIter {
                var s0 = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
                for j in 0..<wLen where keep[j] {
                    s0 += 1.0
                    sx += x[j]
                    sy += y[j]
                    sxx += x[j] * x[j]
                    sxy += x[j] * y[j]
                }
                let den = s0 * sxx - sx * sx
                guard s0 >= 3.0, den > 0.0 else { break }
                let slope = (s0 * sxy - sx * sy) / den
                value = (sy - slope * sx) / s0
                var absRes: [Double] = []
                absRes.reserveCapacity(Int(s0))
                for j in 0..<wLen where keep[j] {
                    absRes.append(abs(y[j] - (value + slope * x[j])))
                }
                let scale = max(floorSeconds, 1.4826 * Self.median(absRes))
                var newKeep = keep
                var keptCount = 0
                for j in 0..<wLen {
                    let ok = abs(y[j] - (value + slope * x[j])) <= clipSigma * scale
                    newKeep[j] = ok
                    if ok { keptCount += 1 }
                }
                if keptCount < 3 || newKeep == keep { break }
                keep = newKeep
            }
            out[i] = value
        }

        let minStep = 0.25 * period
        for i in 1..<n where out[i] < out[i - 1] + minStep {
            out[i] = out[i - 1] + minStep
        }
        return (try? BeatGrid(times: out, downbeats: downbeats, beatsPerBar: beatsPerBar)) ?? self
    }

    public func snapToBar(_ beat: Double, direction: SnapDirection = .nearest) -> Int {
        let p = Double(downbeatPhase)
        let bpb = Double(beatsPerBar)
        let shifted = (beat - p) / bpb
        let bar: Double
        switch direction {
        case .floor: bar = floor(shifted)
        case .ceil: bar = ceil(shifted)
        case .nearest: bar = shifted.rounded()
        }
        let snapped = Int(p + bar * bpb)
        return max(0, min(times.count - 1, snapped))
    }

    public func snapToPhrase(_ beat: Double, phraseBars: Int = 4) -> Int {
        let p = Double(downbeatPhase)
        let step = Double(beatsPerBar * phraseBars)
        let barGroup = ((beat - p) / step).rounded()
        let snapped = Int(p + barGroup * step)
        return max(0, min(times.count - 1, snapped))
    }

    public func phraseBoundaries(phraseBars: Int = 8) -> [Int] {
        let step = beatsPerBar * phraseBars
        return Array(stride(from: downbeatPhase, to: times.count, by: step))
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0.0 }
        let sorted = values.sorted()
        let m = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[m] }
        return 0.5 * (sorted[m - 1] + sorted[m])
    }
}

/// Rampa contínua de andamento B(φ) com integração analítica exata de fase.
public struct TempoRamp: Codable, Equatable, Hashable, Sendable {
    public let bpmStart: Double
    public let bpmEnd: Double
    public let beats: Double
    public let curve: RampCurve

    enum CodingKeys: String, CodingKey {
        case bpmStart = "bpm_start"
        case bpmEnd = "bpm_end"
        case beats
        case curve
    }

    public init(bpmStart: Double, bpmEnd: Double, beats: Double, curve: RampCurve = .sCurve) throws {
        guard bpmStart.isFinite, bpmStart > 0, bpmEnd.isFinite, bpmEnd > 0 else {
            throw AutoMixDomainError.invalidValue("BPMs da rampa precisam ser maiores que zero")
        }
        guard beats.isFinite, beats > 0 else {
            throw AutoMixDomainError.invalidValue("duração em batidas da rampa precisa ser maior que zero")
        }
        self.bpmStart = bpmStart
        self.bpmEnd = bpmEnd
        self.beats = beats
        self.curve = curve
    }

    public var isFlat: Bool {
        curve == .constant || abs(bpmEnd - bpmStart) < 1e-6
    }

    /// Duração exata (em segundos) da transição completa de `beats` batidas.
    public var duration: Double { time(atBeat: beats) }

    public func bpm(atBeat phi: Double) -> Double {
        let u = min(max(phi / beats, 0.0), 1.0)
        if isFlat { return bpmStart }
        if curve == .linear { return bpmStart + (bpmEnd - bpmStart) * u }
        let a = 0.5 * (bpmStart + bpmEnd)
        let b = 0.5 * (bpmEnd - bpmStart)
        return a - b * cos(.pi * u)
    }

    public func time(atBeat phi: Double) -> Double {
        let p = min(max(phi, 0.0), beats)
        let u = p / beats
        if isFlat {
            return 60.0 * p / bpmStart
        }
        if curve == .linear {
            let delta = bpmEnd - bpmStart
            return (60.0 * beats / delta) * log1p((delta / bpmStart) * u)
        }
        // S-curve analítica via substituição de Weierstrass
        let geom = sqrt(bpmStart * bpmEnd)
        let ratio = sqrt(bpmEnd / bpmStart)
        let halfAngle = 0.5 * .pi * u
        let ang = atan2(ratio * sin(halfAngle), cos(halfAngle))
        return (120.0 * beats / (.pi * geom)) * ang
    }

    public func beat(atTime t: Double) -> Double {
        let dur = duration
        let ts = min(max(t, 0.0), dur)
        if isFlat {
            return ts * (bpmStart / 60.0)
        }
        if curve == .linear {
            let delta = bpmEnd - bpmStart
            return (beats * bpmStart / delta) * expm1(delta * ts / (60.0 * beats))
        }
        let geom = sqrt(bpmStart * bpmEnd)
        let invRatio = sqrt(bpmStart / bpmEnd)
        let theta = (.pi * geom / (120.0 * beats)) * ts
        let u = (2.0 / .pi) * atan2(invRatio * sin(theta), cos(theta))
        return beats * u
    }

    public func speedRatio(atBeat phi: Double, sourceBPM: Double) throws -> Double {
        guard sourceBPM.isFinite, sourceBPM > 0 else {
            throw AutoMixDomainError.invalidValue("source_bpm precisa ser maior que zero")
        }
        return bpm(atBeat: phi) / sourceBPM
    }
}

/// Fator para alinhar B a A em half-time/double-time sem esticar 2×/0.5×.
public func tempoScaleFor(bpmA: Double, bpmB: Double) -> Double {
    guard bpmA > 0, bpmB > 0 else { return 1.0 }
    let ratio = bpmB / bpmA
    if ratio > 1.45 { return 0.5 }
    if ratio < 0.68 { return 2.0 }
    return 1.0
}

public enum AutoMixDomainError: Error, LocalizedError, Equatable, Sendable {
    case invalidValue(String)

    public var errorDescription: String? {
        switch self {
        case .invalidValue(let msg): msg
        }
    }
}
