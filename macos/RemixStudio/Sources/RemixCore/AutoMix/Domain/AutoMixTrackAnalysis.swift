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
}

/// A grade medida contra os ataques da música pelo motor: `fit` é a força deles no pente da grade dividida pela do melhor andamento constante.
/// Nas grades certas fica acima de 0,9; Padam Padam a 173 BPM (a música tem 128) deu 0,14.
public struct GridCheck: Codable, Equatable, Sendable {
    public let bpm: Double
    public let measuredBPM: Double
    public let fit: Double

    public init(bpm: Double, measuredBPM: Double, fit: Double) {
        self.bpm = bpm
        self.measuredBPM = measuredBPM
        self.fit = fit
    }

    enum CodingKeys: String, CodingKey { case bpm, fit, measuredBPM = "measured_bpm" }

    /// Abaixo disto a grade não é a da música, salvo se for a mesma na metade ou no dobro.
    public static let minimumFit = 0.6
    public var disagrees: Bool { fit < Self.minimumFit && !GradeNeural.andamentosConcordam(measuredBPM, bpm) }
}

/// Análise completa de uma música para AutoMix, indexada pela grade de batidas.
public struct AutoMixTrackAnalysis: Codable, Equatable, Sendable {
    public let file: String
    public let grid: BeatGrid
    public let duration: Double
    public let key: MusicalKey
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
    /// Atividade por batida (0...1) dos stems `drums`, `bass` e `other`; vazias quando a faixa foi analisada sem stems.
    public let drumActivity: [Double]
    public let bassActivity: [Double]
    public let otherActivity: [Double]
    public let loudnessShortTerm: [Double]
    /// A conferência da grade contra os ataques da música; nula nas análises antigas.
    public let gridCheck: GridCheck?
    /// A versão da montagem da grade; nula nas análises de antes de 24/12/2026, sem a conferência contra o áudio. A 3 (26/12/2026) anda a grade
    /// inteira até os primeiros tempos do Beat This! quando a análise a deixou deslocada.
    public let gridVersion: Int?
    public static let currentGridVersion = 3

    enum CodingKeys: String, CodingKey {
        case file, grid, duration, key, lufs, profile, hits, risers, drop, sections, highlights, embedding
        case truePeakDB = "true_peak_db"
        case cueInCandidates = "cue_in_candidates"
        case cueOutCandidates = "cue_out_candidates"
        case loopCandidates = "loop_candidates"
        case drumActivity = "drum_activity"
        case bassActivity = "bass_activity"
        case otherActivity = "other_activity"
        case loudnessShortTerm = "loudness_short_term"
        case gridCheck = "grid_check"
        case gridVersion = "grid_version"
    }

    public init(
        file: String,
        grid: BeatGrid,
        duration: Double,
        key: MusicalKey,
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
        drumActivity: [Double] = [],
        bassActivity: [Double] = [],
        otherActivity: [Double] = [],
        loudnessShortTerm: [Double] = [],
        gridCheck: GridCheck? = nil,
        gridVersion: Int? = AutoMixTrackAnalysis.currentGridVersion
    ) {
        self.file = file
        self.grid = grid
        self.duration = duration
        self.key = key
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
        self.drumActivity = drumActivity
        self.bassActivity = bassActivity
        self.otherActivity = otherActivity
        self.loudnessShortTerm = loudnessShortTerm
        self.gridCheck = gridCheck
        self.gridVersion = gridVersion
    }

    public var bpm: Double { grid.bpm }

    /// As batidas da grade não caem nas batidas da música.
    public var gridDisagreesWithAudio: Bool { gridCheck?.disagrees ?? false }

    public var meanEnergy: Double {
        guard profile.count > 0 else { return 0.0 }
        let rmsRaw = Double(profile.rms.reduce(0, +)) / Double(profile.rms.count)
        let rmsE = rmsRaw / (rmsRaw + 0.35)
        let lufsE = min(max((lufs + 24.0) / 18.0, 0.0), 1.0)
        let percE = Double(profile.percussiveRatio.reduce(0, +)) / Double(profile.percussiveRatio.count)
        return 0.45 * rmsE + 0.35 * lufsE + 0.20 * percE
    }

    public var hasInstrumentActivity: Bool {
        !drumActivity.isEmpty && !bassActivity.isEmpty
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
