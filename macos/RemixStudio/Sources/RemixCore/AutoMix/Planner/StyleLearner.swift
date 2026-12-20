import Foundation

public enum PreferenceSource: String, Codable, Sendable {
    case abVote = "ab_vote"
    case manualEdit = "manual_edit"
    case aiReview = "ai_review"
}

/// Traços binários da janela usados pelo modelo convexo Bradley-Terry (6 traços / 17 features).
public enum StylePreferenceFeatures {
    public static let featuresVersion = 1
    public static let stretchEdges = (stretchCostShort, stretchCostCut)
    public static let vocalEdges = (0.12, 0.25)
    public static let percussionEdges = (0.35, 0.40)
    public static let energyEdges = (-0.08, 0.12)
    public static let harmonyEdges = (0.50, 0.80)

    public static let traits: [(name: String, labels: [String])] = [
        ("stretch", ["BPM próximos", "BPM um pouco distantes", "BPM muito distantes"]),
        ("vocal", ["sem vocais juntos", "alguns vocais juntos", "vocais juntos"]),
        ("percussion", ["pouca percussão", "percussão média", "muita percussão"]),
        ("energy", ["energia caindo", "energia estável", "energia subindo"]),
        ("loop_out", ["sem loop de saída", "com loop de saída"]),
        ("harmony", ["tons em choque", "tons razoáveis", "tons compatíveis"]),
    ]
    public static let nFeatures = 17

    private static func bin(_ value: Double, _ edges: (Double, Double)) -> Int {
        if value <= edges.0 { return 0 }
        return value <= edges.1 ? 1 : 2
    }

    public static func encode(
        stretchCost: Double,
        vocalOverlap: Double,
        percAvg: Double,
        energyJump: Double,
        hasLoopOut: Bool,
        camelotScore: Double
    ) -> [Double] {
        let bins = [
            bin(stretchCost, stretchEdges),
            bin(vocalOverlap, vocalEdges),
            bin(percAvg, percussionEdges),
            bin(energyJump, energyEdges),
            hasLoopOut ? 1 : 0,
            bin(camelotScore, harmonyEdges),
        ]
        var z = [Double](repeating: 0.0, count: nFeatures)
        var offset = 0
        for (i, t) in traits.enumerated() {
            z[offset + bins[i]] = 1.0
            offset += t.labels.count
        }
        return z
    }

    public static func transitionFeatures(
        _ a: AutoMixTrackAnalysis,
        _ b: AutoMixTrackAnalysis,
        cueOutA: Int,
        cueInB: Int,
        nBeats: Int,
        bpmA: Double,
        bpmB: Double,
        shiftA: Int = 0,
        shiftB: Int = 0
    ) -> (features: [Double], camelotScore: Double) {
        let n = max(1, nBeats)
        let keyA = a.keyAtRange(cueOutA - n, cueOutA).transposed(by: shiftA)
        let keyB = b.keyAtRange(cueInB, cueInB + n).transposed(by: shiftB)
        let camelot = harmonicCompatibility(keyA, keyB, allowPitchShift: false).score

        let pa = a.profile.sliceBeats(cueOutA - n, cueOutA)
        let pb = b.profile.sliceBeats(cueInB, cueInB + n)
        let m = min(pa.count, pb.count)
        var vocOv = 0.0
        if m > 0 {
            for i in 0..<m { vocOv += Double(pa.vocalActivity[i]) * Double(pb.vocalActivity[i]) }
            vocOv /= Double(m)
        }
        let percA = pa.percussiveRatio.isEmpty ? 0.0 : Double(pa.percussiveRatio.reduce(0, +)) / Double(pa.percussiveRatio.count)
        let percB = pb.percussiveRatio.isEmpty ? 0.0 : Double(pb.percussiveRatio.reduce(0, +)) / Double(pb.percussiveRatio.count)

        let eaFull = a.profile.energyNormalized().map(Double.init)
        let ebFull = b.profile.energyNormalized().map(Double.init)
        let eaLo = max(0, cueOutA - n), eaHi = min(eaFull.count, cueOutA)
        let ebLo = max(0, cueInB), ebHi = min(ebFull.count, cueInB + n)
        let eaMean = eaHi > eaLo ? eaFull[eaLo..<eaHi].reduce(0.0, +) / Double(eaHi - eaLo) : 0.0
        let ebMean = ebHi > ebLo ? ebFull[ebLo..<ebHi].reduce(0.0, +) / Double(ebHi - ebLo) : 0.0
        let hasLoop = findBestLoopOut(track: a, cueOut: cueOutA, transitionBeats: n) != nil

        let z = encode(
            stretchCost: transitionStretchCost(bpmA: bpmA, bpmB: bpmB),
            vocalOverlap: vocOv,
            percAvg: 0.5 * (percA + percB),
            energyJump: ebMean - eaMean,
            hasLoopOut: hasLoop,
            camelotScore: camelot
        )
        return (z, camelot)
    }
}

public struct StylePreference: Codable, Equatable, Sendable {
    public let winner: TransitionStyle
    public let loser: TransitionStyle
    public let features: [Double]
    public let weight: Double
    public let source: PreferenceSource
    public let window: String
    public let timestamp: Double

    public init(
        winner: TransitionStyle,
        loser: TransitionStyle,
        features: [Double],
        weight: Double? = nil,
        source: PreferenceSource,
        window: String = "",
        timestamp: Double = Date().timeIntervalSince1970
    ) {
        self.winner = winner
        self.loser = loser
        self.features = features
        self.weight = weight ?? StyleLearner.sourceWeights[source] ?? 1.0
        self.source = source
        self.window = window
        self.timestamp = timestamp
    }
}

public struct PreferenceStats: Codable, Equatable, Sendable {
    public var votes: Int = 0
    public var edits: Int = 0
    public var reviews: Int = 0
    public var total: Int { votes + edits + reviews }
}

/// Modelo ajustado Bradley-Terry com contexto (`u_s(z) = b_s + w_s · z`).
public struct StylePreferenceModel: Codable, Equatable, Sendable {
    public static let overrideProbability = 0.70
    public static let l2Penalty = 2.0

    public let styles: [String]
    public let featuresVersion: Int
    public let nPreferences: Int
    public let observed: [[String]]
    public let bias: [Double]
    public let weights: [[Double]]

    private static let allStyles = TransitionStyle.allCases
    private static let styleIndex: [TransitionStyle: Int] = Dictionary(uniqueKeysWithValues: allStyles.enumerated().map { ($1, $0) })

    public static func empty() -> StylePreferenceModel {
        let s = allStyles.count
        return StylePreferenceModel(
            styles: allStyles.map(\.rawValue),
            featuresVersion: StylePreferenceFeatures.featuresVersion,
            nPreferences: 0,
            observed: [],
            bias: [Double](repeating: 0.0, count: s),
            weights: Array(repeating: [Double](repeating: 0.0, count: StylePreferenceFeatures.nFeatures), count: s)
        )
    }

    public var isEmpty: Bool { nPreferences == 0 }

    private static func sigmoid(_ x: Double) -> Double {
        if x >= 0 {
            let e = exp(-x)
            return 1.0 / (1.0 + e)
        } else {
            let e = exp(x)
            return e / (1.0 + e)
        }
    }

    private static func logAddExpZero(_ x: Double) -> Double {
        if x > 0 { return x + log1p(exp(-x)) }
        return log1p(exp(x))
    }

    public func strengths(features z: [Double]) -> [Double] {
        let s = Self.allStyles.count
        var out = bias
        let fCount = min(z.count, StylePreferenceFeatures.nFeatures)
        for i in 0..<s {
            var dot = 0.0
            for f in 0..<fCount { dot += weights[i][f] * z[f] }
            out[i] += dot
        }
        return out
    }

    public func winProbability(_ style: TransitionStyle, over other: TransitionStyle, features z: [Double]) -> Double {
        guard let i = Self.styleIndex[style], let j = Self.styleIndex[other] else { return 0.5 }
        let u = strengths(features: z)
        return Self.sigmoid(u[i] - u[j])
    }

    public func shouldOverride(candidate: TransitionStyle, ruleStyle: TransitionStyle, features z: [Double]) -> Bool {
        guard !isEmpty, candidate != ruleStyle else { return false }
        let hasDirect = observed.contains { $0.count == 2 && $0[0] == candidate.rawValue && $0[1] == ruleStyle.rawValue }
        guard hasDirect else { return false }
        return winProbability(candidate, over: ruleStyle, features: z) >= Self.overrideProbability
    }

    public func decide(features z: [Double], ruleStyle: TransitionStyle, allowed: [TransitionStyle]? = nil) -> TransitionStyle {
        guard !isEmpty, let rIdx = Self.styleIndex[ruleStyle] else { return ruleStyle }
        let obsSet = Set(observed.compactMap { $0.count == 2 ? "\($0[0])|\($0[1])" : nil })
        let pool = (allowed ?? Self.allStyles).filter { $0 != ruleStyle && obsSet.contains("\($0.rawValue)|\(ruleStyle.rawValue)") }
        guard !pool.isEmpty else { return ruleStyle }
        let u = strengths(features: z)
        var best = pool[0]
        var bestU = u[Self.styleIndex[best]!]
        for cand in pool.dropFirst() {
            let cu = u[Self.styleIndex[cand]!]
            if cu > bestU + 1e-12 {
                best = cand; bestU = cu
            }
        }
        return Self.sigmoid(bestU - u[rIdx]) >= Self.overrideProbability ? best : ruleStyle
    }

    /// Ajuste convexo MLE com penalidade L2 via L-BFGS determinístico em Swift puro.
    public static func fit(_ preferences: [StylePreference], l2: Double = l2Penalty) -> StylePreferenceModel {
        let usable = preferences.filter {
            $0.winner != $0.loser && $0.weight > 0 && $0.features.count == StylePreferenceFeatures.nFeatures
        }
        guard !usable.isEmpty else { return .empty() }

        let nS = allStyles.count
        let nF = StylePreferenceFeatures.nFeatures
        let dim = nS * (1 + nF)
        let wi = usable.map { styleIndex[$0.winner]! }
        let li = usable.map { styleIndex[$0.loser]! }
        let om = usable.map(\.weight)

        func objectiveAndGrad(_ theta: [Double]) -> (loss: Double, grad: [Double]) {
            var loss = 0.0
            var grad = [Double](repeating: 0.0, count: dim)
            for k in 0..<dim {
                loss += 0.5 * l2 * theta[k] * theta[k]
                grad[k] = l2 * theta[k]
            }
            for n in usable.indices {
                let w = wi[n], l = li[n], z = usable[n].features, wt = om[n]
                var d = theta[w] - theta[l]
                let wOff = nS + w * nF
                let lOff = nS + l * nF
                for f in 0..<nF where z[f] != 0.0 {
                    d += (theta[wOff + f] - theta[lOff + f]) * z[f]
                }
                loss += wt * logAddExpZero(-d)
                let g = -wt * sigmoid(-d)
                grad[w] += g
                grad[l] -= g
                for f in 0..<nF where z[f] != 0.0 {
                    let gz = g * z[f]
                    grad[wOff + f] += gz
                    grad[lOff + f] -= gz
                }
            }
            return (loss, grad)
        }

        // L-BFGS com memória m = 8 e busca em linha Armijo (problema estritamente convexo).
        var x = [Double](repeating: 0.0, count: dim)
        var (fVal, g) = objectiveAndGrad(x)
        let mMem = 8
        var sList: [[Double]] = []
        var yList: [[Double]] = []
        var rhoList: [Double] = []

        func dot(_ a: [Double], _ b: [Double]) -> Double {
            var s = 0.0
            for i in a.indices { s += a[i] * b[i] }
            return s
        }

        for _ in 0..<250 {
            let gNorm = dot(g, g).squareRoot()
            if gNorm < 1e-8 { break }

            // two-loop recursion
            var q = g
            let kCount = sList.count
            var alpha = [Double](repeating: 0.0, count: kCount)
            for i in stride(from: kCount - 1, through: 0, by: -1) {
                alpha[i] = rhoList[i] * dot(sList[i], q)
                for j in 0..<dim { q[j] -= alpha[i] * yList[i][j] }
            }
            var gamma = 1.0
            if kCount > 0 {
                let yy = dot(yList[kCount - 1], yList[kCount - 1])
                if yy > 1e-16 { gamma = dot(sList[kCount - 1], yList[kCount - 1]) / yy }
            }
            var r = q.map { gamma * $0 }
            for i in 0..<kCount {
                let beta = rhoList[i] * dot(yList[i], r)
                for j in 0..<dim { r[j] += sList[i][j] * (alpha[i] - beta) }
            }
            let dir = r.map { -$0 }
            let dg = dot(dir, g)
            var step = 1.0
            var nextX = x
            var nextF = fVal
            var nextG = g
            var accepted = false
            for _ in 0..<25 {
                for j in 0..<dim { nextX[j] = x[j] + step * dir[j] }
                let eval = objectiveAndGrad(nextX)
                if eval.loss <= fVal + 1e-4 * step * dg {
                    nextF = eval.loss; nextG = eval.grad; accepted = true; break
                }
                step *= 0.5
            }
            if !accepted { break }
            let sVec = (0..<dim).map { nextX[$0] - x[$0] }
            let yVec = (0..<dim).map { nextG[$0] - g[$0] }
            let sy = dot(sVec, yVec)
            if sy > 1e-12 {
                if sList.count >= mMem { sList.removeFirst(); yList.removeFirst(); rhoList.removeFirst() }
                sList.append(sVec); yList.append(yVec); rhoList.append(1.0 / sy)
            }
            x = nextX; fVal = nextF; g = nextG
        }

        let bias = Array(x[0..<nS])
        var weights = Array(repeating: [Double](repeating: 0.0, count: nF), count: nS)
        for i in 0..<nS {
            let off = nS + i * nF
            weights[i] = Array(x[off..<(off + nF)])
        }
        let obs = Set(usable.map { "\($0.winner.rawValue)|\($0.loser.rawValue)" }).sorted().map { $0.split(separator: "|").map(String.init) }
        return StylePreferenceModel(
            styles: allStyles.map(\.rawValue),
            featuresVersion: StylePreferenceFeatures.featuresVersion,
            nPreferences: usable.count,
            observed: obs,
            bias: bias,
            weights: weights
        )
    }
}

/// Serviço thread-safe de aprendizado contínuo de estilo (Bradley-Terry + persistência JSONL).
public final class StyleLearner: @unchecked Sendable {
    public static let sourceWeights: [PreferenceSource: Double] = [
        .abVote: 1.0,
        .manualEdit: 1.0,
        .aiReview: 0.5,
    ]
    public let trainingDir: URL
    public var eventsURL: URL { trainingDir.appendingPathComponent("style_preferences.jsonl") }
    public var stateURL: URL { trainingDir.appendingPathComponent("style_model_v2.json") }

    private let lock = NSLock()
    private var preferences: [StylePreference] = []
    private var cachedModel: StylePreferenceModel = .empty()
    private var stats = PreferenceStats()

    public init(trainingDir: URL) {
        self.trainingDir = trainingDir
        loadFromDisk()
    }

    public func currentModel() -> StylePreferenceModel {
        lock.lock(); defer { lock.unlock() }
        return cachedModel
    }

    public func currentStats() -> PreferenceStats {
        lock.lock(); defer { lock.unlock() }
        return stats
    }

    public func recordVote(winner: TransitionStyle, loser: TransitionStyle, features: [Double], window: String = "") {
        appendPreference(StylePreference(winner: winner, loser: loser, features: features, source: .abVote, window: window))
    }

    public func recordManualEdit(from oldStyle: TransitionStyle, to newStyle: TransitionStyle, features: [Double], window: String = "") {
        guard oldStyle != newStyle else { return }
        appendPreference(StylePreference(winner: newStyle, loser: oldStyle, features: features, source: .manualEdit, window: window))
    }

    public func recordAIReview(from oldStyle: TransitionStyle, to newStyle: TransitionStyle, features: [Double], window: String = "") {
        guard oldStyle != newStyle else { return }
        appendPreference(StylePreference(winner: newStyle, loser: oldStyle, features: features, source: .aiReview, window: window))
    }

    public func learnFromPlanEdit(oldPlan: MixPlan, newPlan: MixPlan, analyses: [String: AutoMixTrackAnalysis]) {
        let count = min(oldPlan.transitions.count, newPlan.transitions.count)
        for i in 0..<count {
            let oldT = oldPlan.transitions[i]
            let newT = newPlan.transitions[i]
            guard oldT.fromID == newT.fromID && oldT.toID == newT.toID && oldT.style != newT.style else { continue }
            guard let ea = newPlan.tracks.first(where: { $0.id == newT.fromID }),
                  let eb = newPlan.tracks.first(where: { $0.id == newT.toID }),
                  let aa = analyses[ea.id] ?? analyses[ea.file],
                  let ab = analyses[eb.id] ?? analyses[eb.file] else { continue }
            let scale = tempoScaleFor(bpmA: ea.bpm, bpmB: eb.bpm)
            let (z, _) = StylePreferenceFeatures.transitionFeatures(
                aa, ab, cueOutA: ea.cueOut, cueInB: eb.cueIn, nBeats: newT.beats,
                bpmA: ea.bpm, bpmB: eb.bpm * scale,
                shiftA: ea.pitchShiftSemitones, shiftB: eb.pitchShiftSemitones
            )
            recordManualEdit(from: oldT.style, to: newT.style, features: z, window: "\(ea.id)->\(eb.id)")
        }
    }

    public func appendPreference(_ pref: StylePreference) {
        guard pref.winner != pref.loser, pref.features.count == StylePreferenceFeatures.nFeatures else { return }
        lock.lock()
        preferences.append(pref)
        switch pref.source {
        case .abVote: stats.votes += 1
        case .manualEdit: stats.edits += 1
        case .aiReview: stats.reviews += 1
        }
        let model = StylePreferenceModel.fit(preferences)
        cachedModel = model
        let snapshot = stats
        lock.unlock()
        persistEvent(pref)
        persistState(model: model, stats: snapshot)
    }

    public func reset() {
        lock.lock()
        preferences.removeAll()
        cachedModel = .empty()
        stats = PreferenceStats()
        lock.unlock()
        try? FileManager.default.removeItem(at: eventsURL)
        try? FileManager.default.removeItem(at: stateURL)
    }

    private func loadFromDisk() {
        guard let text = try? String(contentsOf: eventsURL, encoding: .utf8) else { return }
        let dec = JSONDecoder()
        var loaded: [StylePreference] = []
        var st = PreferenceStats()
        for line in text.split(whereSeparator: \.isNewline) {
            if let p = try? dec.decode(StylePreference.self, from: Data(line.utf8)) {
                loaded.append(p)
                switch p.source {
                case .abVote: st.votes += 1
                case .manualEdit: st.edits += 1
                case .aiReview: st.reviews += 1
                }
            }
        }
        preferences = loaded
        stats = st
        cachedModel = StylePreferenceModel.fit(loaded)
    }

    private func persistEvent(_ pref: StylePreference) {
        try? FileManager.default.createDirectory(at: trainingDir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(pref), var line = String(data: data, encoding: .utf8) else { return }
        line.append("\n")
        if FileManager.default.fileExists(atPath: eventsURL.path),
           let fh = try? FileHandle(forWritingTo: eventsURL) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: eventsURL, options: .atomic)
        }
    }

    private func persistState(model: StylePreferenceModel, stats: PreferenceStats) {
        struct Payload: Codable { let model: StylePreferenceModel; let stats: PreferenceStats }
        try? FileManager.default.createDirectory(at: trainingDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Payload(model: model, stats: stats)) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }
}
