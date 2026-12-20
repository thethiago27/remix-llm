import Foundation

public enum AutoMixSectionLabel: String, Codable, Hashable, Sendable, CaseIterable {
    case intro
    case verse
    case buildup
    case drop
    case breakdown
    case outro
}

public enum LoopCandidateKind: String, Codable, Hashable, Sendable, CaseIterable {
    case instrumentalGroove = "instrumental_groove"
    case vocalHook = "vocal_hook"
    case buildupGroove = "buildup_groove"
}

public struct LoopCandidate: Codable, Equatable, Hashable, Sendable {
    public let startBeat: Int
    public let lengthBeats: Int
    public let kind: LoopCandidateKind
    public let score: Double
    public let vocalMean: Double
    public let energy: Double

    enum CodingKeys: String, CodingKey {
        case startBeat = "start_beat"
        case lengthBeats = "length_beats"
        case kind
        case score
        case vocalMean = "vocal_mean"
        case energy
    }

    public init(startBeat: Int, lengthBeats: Int, kind: LoopCandidateKind = .instrumentalGroove,
                score: Double = 0.5, vocalMean: Double = 0.0, energy: Double = 0.5) throws {
        guard lengthBeats > 0 else {
            throw AutoMixDomainError.invalidValue("length_beats do candidato de loop precisa ser positivo")
        }
        self.startBeat = startBeat
        self.lengthBeats = lengthBeats
        self.kind = kind
        self.score = score
        self.vocalMean = vocalMean
        self.energy = energy
    }
}

public struct HighlightSegment: Codable, Equatable, Hashable, Sendable {
    public let startBeat: Int
    public let endBeat: Int
    public let label: String
    public let score: Double
    public let energy: Double

    enum CodingKeys: String, CodingKey {
        case startBeat = "start_beat"
        case endBeat = "end_beat"
        case label
        case score
        case energy
    }

    public var beats: Int { endBeat - startBeat }

    public init(startBeat: Int, endBeat: Int, label: String = "highlight",
                score: Double = 0.5, energy: Double = 0.5) throws {
        guard endBeat > startBeat else {
            throw AutoMixDomainError.invalidValue("end_beat do highlight precisa ser maior que start_beat")
        }
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.label = label
        self.score = score
        self.energy = energy
    }
}

public struct AutoMixSection: Codable, Equatable, Hashable, Sendable {
    public let startBeat: Int
    public let endBeat: Int
    public let label: AutoMixSectionLabel
    public let energy: Double

    enum CodingKeys: String, CodingKey {
        case startBeat = "start_beat"
        case endBeat = "end_beat"
        case label
        case energy
    }

    public var beats: Int { endBeat - startBeat }

    public init(startBeat: Int, endBeat: Int, label: AutoMixSectionLabel, energy: Double) throws {
        guard endBeat > startBeat else {
            throw AutoMixDomainError.invalidValue("end_beat precisa ser maior que start_beat")
        }
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.label = label
        self.energy = energy
    }
}

public struct AutoMixKeySegment: Codable, Equatable, Hashable, Sendable {
    public let startBeat: Int
    public let endBeat: Int
    public let key: MusicalKey

    enum CodingKeys: String, CodingKey {
        case startBeat = "start_beat"
        case endBeat = "end_beat"
        case key
        case keyName = "key_name"
    }

    public var beats: Int { endBeat - startBeat }

    public init(startBeat: Int, endBeat: Int, key: MusicalKey) throws {
        guard endBeat > startBeat else {
            throw AutoMixDomainError.invalidValue("end_beat do KeySegment precisa ser maior que start_beat")
        }
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.key = key
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let start = try c.decode(Int.self, forKey: .startBeat)
        let end = try c.decode(Int.self, forKey: .endBeat)
        let raw = try c.decodeIfPresent(String.self, forKey: .key)
            ?? c.decodeIfPresent(String.self, forKey: .keyName)
        guard let raw else {
            throw AutoMixDomainError.invalidValue("KeySegment requer 'key' ou 'key_name'")
        }
        try self.init(startBeat: start, endBeat: end, key: MusicalKey.parse(raw))
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(startBeat, forKey: .startBeat)
        try c.encode(endBeat, forKey: .endBeat)
        try c.encode(key.camelot, forKey: .key)
        try c.encode(key.name, forKey: .keyName)
    }
}

/// Perfil espectral e rítmico por batida (1D de comprimento N; chroma 12×N; mfcc K×N).
public struct BeatSpectralProfile: Codable, Equatable, Sendable {
    public let rms: [Float]
    public let lowDB: [Float]
    public let midDB: [Float]
    public let highDB: [Float]
    public let peak: [Float]
    public let centroid: [Float]
    public let flatness: [Float]
    public let percussiveRatio: [Float]
    public let vocalActivity: [Float]
    public let chroma: [[Float]]
    public let mfcc: [[Float]]

    enum CodingKeys: String, CodingKey {
        case rms
        case lowDB = "low_db"
        case midDB = "mid_db"
        case highDB = "high_db"
        case peak
        case centroid
        case flatness
        case percussiveRatio = "percussive_ratio"
        case vocalActivity = "vocal_activity"
        case chroma
        case mfcc
    }

    public var count: Int { rms.count }

    public init(
        rms: [Float],
        lowDB: [Float],
        midDB: [Float],
        highDB: [Float],
        peak: [Float],
        centroid: [Float],
        flatness: [Float],
        percussiveRatio: [Float],
        vocalActivity: [Float],
        chroma: [[Float]],
        mfcc: [[Float]]
    ) throws {
        let n = rms.count
        guard lowDB.count == n, midDB.count == n, highDB.count == n,
              peak.count == n, centroid.count == n, flatness.count == n,
              percussiveRatio.count == n, vocalActivity.count == n else {
            throw AutoMixDomainError.invalidValue("arrays 1D de BeatSpectralProfile precisam ter comprimento \(n)")
        }
        guard chroma.count == 12, chroma.allSatisfy({ $0.count == n }) else {
            throw AutoMixDomainError.invalidValue("chroma precisa ter forma (12, \(n))")
        }
        guard mfcc.allSatisfy({ $0.count == n }) else {
            throw AutoMixDomainError.invalidValue("mfcc precisa ter \(n) colunas")
        }
        self.rms = rms
        self.lowDB = lowDB
        self.midDB = midDB
        self.highDB = highDB
        self.peak = peak
        self.centroid = centroid
        self.flatness = flatness
        self.percussiveRatio = percussiveRatio
        self.vocalActivity = vocalActivity
        self.chroma = chroma
        self.mfcc = mfcc
    }

    public func energyNormalized() -> [Float] {
        guard !rms.isEmpty else { return [] }
        let sorted = rms.sorted()
        let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * 0.95).rounded())))
        let scale = sorted[idx]
        guard scale > 1e-8 else { return Array(repeating: 0, count: rms.count) }
        return rms.map { min(max($0 / scale, 0), 1) }
    }

    public func sliceBeats(_ start: Int, _ end: Int) -> BeatSpectralProfile {
        let n = rms.count
        guard n > 0, end > start else { return self }
        let indices = (start..<end).map { max(0, min(n - 1, $0)) }
        func take(_ a: [Float]) -> [Float] { indices.map { a[$0] } }
        return try! BeatSpectralProfile(
            rms: take(rms),
            lowDB: take(lowDB),
            midDB: take(midDB),
            highDB: take(highDB),
            peak: take(peak),
            centroid: take(centroid),
            flatness: take(flatness),
            percussiveRatio: take(percussiveRatio),
            vocalActivity: take(vocalActivity),
            chroma: chroma.map(take),
            mfcc: mfcc.map(take)
        )
    }

    public func integratedPowerRef() -> Double {
        guard !rms.isEmpty else { return 1.0 }
        var activeSum = 0.0
        var activeCount = 0
        var totalSum = 0.0
        for i in 0..<rms.count {
            func powLin(_ db: Float) -> Double {
                let a = pow(10.0, min(max(Double(db), -65.0), 0.0) / 20.0)
                return a * a
            }
            let p = powLin(lowDB[i]) + powLin(midDB[i]) + powLin(highDB[i])
            totalSum += p
            if p > 1e-8 { activeSum += p; activeCount += 1 }
        }
        let ref = activeCount > 0 ? activeSum / Double(activeCount) : totalSum / Double(rms.count)
        return max(1e-7, ref)
    }
}

/// Análise completa de uma música para AutoMix, indexada pela grade de batidas.
public struct AutoMixTrackAnalysis: Codable, Equatable, Sendable {
    public let file: String
    public let grid: BeatGrid
    public let duration: Double
    public let key: MusicalKey
    public let keyConfidence: Double
    public let lufs: Double
    public let truePeakDB: Double
    public let profile: BeatSpectralProfile
    public let hits: [Int]
    public let risers: [[Int]]
    public let drop: Int?
    public let sections: [AutoMixSection]
    public let cueInCandidates: [Int]
    public let cueOutCandidates: [Int]
    public let loopCandidates: [LoopCandidate]
    public let highlights: [HighlightSegment]
    public let embedding: [Double]
    public let analysisBackend: String
    public let keySegments: [AutoMixKeySegment]
    public let phraseBoundaries: [Int]
    public let paceByBeat: [Double]
    public let drumActivity: [Double]
    public let bassActivity: [Double]
    public let otherActivity: [Double]
    public let loudnessShortTerm: [Double]

    enum CodingKeys: String, CodingKey {
        case file, grid, duration, key, lufs, profile, hits, risers, drop, sections, highlights, embedding
        case keyConfidence = "key_confidence"
        case truePeakDB = "true_peak_db"
        case cueInCandidates = "cue_in_candidates"
        case cueOutCandidates = "cue_out_candidates"
        case loopCandidates = "loop_candidates"
        case analysisBackend = "analysis_backend"
        case keySegments = "key_segments"
        case phraseBoundaries = "phrase_boundaries"
        case paceByBeat = "pace_by_beat"
        case drumActivity = "drum_activity"
        case bassActivity = "bass_activity"
        case otherActivity = "other_activity"
        case loudnessShortTerm = "loudness_short_term"
    }

    public init(
        file: String,
        grid: BeatGrid,
        duration: Double,
        key: MusicalKey,
        keyConfidence: Double,
        lufs: Double,
        truePeakDB: Double,
        profile: BeatSpectralProfile,
        hits: [Int] = [],
        risers: [[Int]] = [],
        drop: Int? = nil,
        sections: [AutoMixSection] = [],
        cueInCandidates: [Int] = [],
        cueOutCandidates: [Int] = [],
        loopCandidates: [LoopCandidate] = [],
        highlights: [HighlightSegment] = [],
        embedding: [Double] = [],
        analysisBackend: String = "native",
        keySegments: [AutoMixKeySegment] = [],
        phraseBoundaries: [Int] = [],
        paceByBeat: [Double] = [],
        drumActivity: [Double] = [],
        bassActivity: [Double] = [],
        otherActivity: [Double] = [],
        loudnessShortTerm: [Double] = []
    ) {
        self.file = file
        self.grid = grid
        self.duration = duration
        self.key = key
        self.keyConfidence = keyConfidence
        self.lufs = lufs
        self.truePeakDB = truePeakDB
        self.profile = profile
        self.hits = hits
        self.risers = risers
        self.drop = drop
        self.sections = sections
        self.cueInCandidates = cueInCandidates
        self.cueOutCandidates = cueOutCandidates
        self.loopCandidates = loopCandidates
        self.highlights = highlights
        self.embedding = embedding
        self.analysisBackend = analysisBackend
        self.keySegments = keySegments
        self.phraseBoundaries = phraseBoundaries
        self.paceByBeat = paceByBeat
        self.drumActivity = drumActivity
        self.bassActivity = bassActivity
        self.otherActivity = otherActivity
        self.loudnessShortTerm = loudnessShortTerm
    }

    public var bpm: Double { grid.bpm }

    public var meanEnergy: Double {
        guard profile.count > 0 else { return 0.0 }
        let rmsRaw = Double(profile.rms.reduce(0, +)) / Double(profile.rms.count)
        let rmsE = rmsRaw / (rmsRaw + 0.35)
        let lufsE = min(max((lufs + 24.0) / 18.0, 0.0), 1.0)
        let percE = Double(profile.percussiveRatio.reduce(0, +)) / Double(profile.percussiveRatio.count)
        return 0.45 * rmsE + 0.35 * lufsE + 0.20 * percE
    }

    public var meanPaceIntensity: Double? {
        guard !paceByBeat.isEmpty else { return nil }
        let finite = paceByBeat.filter(\.isFinite)
        guard !finite.isEmpty else { return nil }
        return min(max(finite.reduce(0, +) / Double(finite.count), 0.0), 1.0)
    }

    public var hasInstrumentActivity: Bool {
        !drumActivity.isEmpty && !bassActivity.isEmpty
    }

    public var hasModulation: Bool {
        Set(keySegments.map { $0.key.camelot }).count > 1
    }

    public func keyAtRange(_ startBeat: Int, _ endBeat: Int) -> MusicalKey {
        guard !keySegments.isEmpty else { return key }
        let lo = startBeat
        let hi = max(lo + 1, endBeat)
        var scores: [String: (key: MusicalKey, overlap: Int)] = [:]
        for seg in keySegments {
            let ov = max(0, min(hi, seg.endBeat) - max(lo, seg.startBeat))
            if ov > 0 {
                let k = seg.key.camelot
                scores[k] = (seg.key, (scores[k]?.overlap ?? 0) + ov)
            }
        }
        return scores.values.max(by: { $0.overlap < $1.overlap })?.key ?? key
    }

    public func localLUFSAtRange(_ startBeat: Int, _ endBeat: Int) -> Double {
        guard !loudnessShortTerm.isEmpty else { return lufs }
        let lo = max(0, min(loudnessShortTerm.count - 1, startBeat))
        let hi = max(lo + 1, min(loudnessShortTerm.count, endBeat))
        let vals = loudnessShortTerm[lo..<hi].filter(\.isFinite)
        guard !vals.isEmpty else { return lufs }
        return vals.reduce(0.0, +) / Double(vals.count)
    }

    public func instrumentMean(_ kind: String, from startBeat: Int, to endBeat: Int) -> Double? {
        let arr: [Double]
        switch kind {
        case "drum": arr = drumActivity
        case "bass": arr = bassActivity
        case "other": arr = otherActivity
        default: return nil
        }
        guard !arr.isEmpty else { return nil }
        let lo = max(0, min(arr.count - 1, startBeat))
        let hi = max(lo + 1, min(arr.count, endBeat))
        let vals = arr[lo..<hi].filter(\.isFinite)
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
}
