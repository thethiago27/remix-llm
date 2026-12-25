import Foundation

/// Valor dinâmico tipado (`Codable`, `Hashable`, `Sendable`) para parâmetros livres de efeitos e loops do AutoMix.
public enum AutoMixParam: Codable, Equatable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([AutoMixParam])
    case object([String: AutoMixParam])

    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let i = try? c.decode(Int.self) { self = .int(i); return }
        if let d = try? c.decode(Double.self) { self = .double(d); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([AutoMixParam].self) { self = .array(a); return }
        if let o = try? c.decode([String: AutoMixParam].self) { self = .object(o); return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "valor inválido em parâmetro AutoMix")
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// Os 11 estilos de transição DJ do motor AutoMix v2.
public enum TransitionStyle: String, Codable, Hashable, Sendable, CaseIterable {
    case bassSwap = "bass_swap"
    case eqBlend = "eq_blend"
    case filterSweep = "filter_sweep"
    case echoOut = "echo_out"
    case stemVocalBridge = "stem_vocal_bridge"
    case dropSwap = "drop_swap"
    case vinylBrakeCut = "vinyl_brake_cut"
    case loopOutBlend = "loop_out_blend"
    case backspinCut = "backspin_cut"
    case riserDropSwap = "riser_drop_swap"
    case crossfade
}

/// Os 13 efeitos DJ sincronizados ao BPM: todos tratam o áudio das faixas, nenhum sintetiza som.
public enum EffectKind: String, Codable, Hashable, Sendable, CaseIterable {
    case filterSweep = "filter_sweep"
    case echoOut = "echo_out"
    case reverbWash = "reverb_wash"
    case beatRepeat = "beat_repeat"
    case vinylBrake = "vinyl_brake"
    case flanger
    case eqKill = "eq_kill"
    case backspin
    case transGate = "trans_gate"
    case phaser
    case spiralEcho = "spiral_echo"
    case bitcrush
    case slipRoll = "slip_roll"

    public var isPostFader: Bool {
        self == .echoOut || self == .spiralEcho || self == .reverbWash
    }

    public var isStopDeck: Bool {
        self == .vinylBrake || self == .backspin
    }
}

extension KeyedDecodingContainer {
    /// Um efeito, ou `nil` se falta ou se é um dos que sintetizavam som (`noise_riser`, `sub_drop`), que saíram em 24/12/2026: um set salvo antes
    /// abre sem eles. Outro efeito desconhecido ainda é erro.
    fileprivate func efeito(_ chave: Key) throws -> EffectSpec? { try decodeIfPresent(EfeitoSalvo.self, forKey: chave)?.efeito }
    fileprivate func efeitos(_ chave: Key) throws -> [EffectSpec] { try decodeIfPresent([EfeitoSalvo].self, forKey: chave)?.compactMap(\.efeito) ?? [] }
}

private struct EfeitoSalvo: Decodable {
    static let removidos: Set<String> = ["noise_riser", "sub_drop"]
    let efeito: EffectSpec?

    init(from decoder: any Decoder) throws {
        let tipo = try decoder.container(keyedBy: EffectSpec.CodingKeys.self).decode(String.self, forKey: .kind)
        efeito = Self.removidos.contains(tipo) ? nil : try EffectSpec(from: decoder)
    }
}

public enum EnergyArc: String, Codable, Hashable, Sendable, CaseIterable {
    case warmupPeakCooldown = "warmup_peak_cooldown"
    case ascending
    case clubPeak = "club_peak"
    case chill
    case keepOrder = "keep_order"
}

public enum MixMode: String, Codable, Hashable, Sendable, CaseIterable {
    case full
    case club
    case quickMix = "quick_mix"
    case festival
}

public enum CreativityLevel: String, Codable, Hashable, Sendable, CaseIterable {
    case subtle
    case club
    case festival
}

public enum LoopMode: String, Codable, Hashable, Sendable, CaseIterable {
    case `repeat`
    case rampHPF = "ramp_hpf"
    case rampLPF = "ramp_lpf"
    case rollHalving = "roll_halving"
    case echoFade = "echo_fade"
}

public enum LoopRole: String, Codable, Hashable, Sendable, CaseIterable {
    case soloHook = "solo_hook"
    case buildupRoll = "buildup_roll"
    case loopOut = "loop_out"
    case loopIn = "loop_in"
}

public enum StemMode: String, Codable, Hashable, Sendable, CaseIterable {
    case none
    case vocalDuckA = "vocal_duck_a"
    case vocalBridgeA = "vocal_bridge_a"
    case drumSwap = "drum_swap"
    case vocalMashupA = "vocal_mashup_a"
}

/// Configuração global do master AutoMix (motor único `v2`).
public struct AutoMixMasterConfig: Codable, Equatable, Hashable, Sendable {
    public var sampleRate: Int
    public var targetLUFS: Double
    public var truePeakDB: Double
    public var energyArc: EnergyArc
    public var mixMode: MixMode
    public var creativity: CreativityLevel
    public var crossoverLowHZ: Double
    public var crossoverHighHZ: Double

    enum CodingKeys: String, CodingKey {
        case sampleRate = "sample_rate"
        case targetLUFS = "target_lufs"
        case truePeakDB = "true_peak_db"
        case energyArc = "energy_arc"
        case mixMode = "mix_mode"
        case creativity
        case crossoverLowHZ = "crossover_low_hz"
        case crossoverHighHZ = "crossover_high_hz"
    }

    public init(
        sampleRate: Int = 44100,
        targetLUFS: Double = -14.0,
        truePeakDB: Double = -1.0,
        energyArc: EnergyArc = .warmupPeakCooldown,
        mixMode: MixMode = .club,
        creativity: CreativityLevel = .club,
        crossoverLowHZ: Double = 250.0,
        crossoverHighHZ: Double = 2500.0
    ) throws {
        guard sampleRate > 0 else {
            throw AutoMixDomainError.invalidValue("sample_rate precisa ser positivo")
        }
        guard crossoverLowHZ > 20.0, crossoverLowHZ < crossoverHighHZ, crossoverHighHZ < Double(sampleRate) * 0.45 else {
            throw AutoMixDomainError.invalidValue("frequências de crossover inválidas")
        }
        self.sampleRate = sampleRate
        self.targetLUFS = targetLUFS
        self.truePeakDB = truePeakDB
        self.energyArc = energyArc
        self.mixMode = mixMode
        self.creativity = creativity
        self.crossoverLowHZ = crossoverLowHZ
        self.crossoverHighHZ = crossoverHighHZ
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            sampleRate: c.decodeIfPresent(Int.self, forKey: .sampleRate) ?? 44100,
            targetLUFS: c.decodeIfPresent(Double.self, forKey: .targetLUFS) ?? -14.0,
            truePeakDB: c.decodeIfPresent(Double.self, forKey: .truePeakDB) ?? -1.0,
            energyArc: c.decodeIfPresent(EnergyArc.self, forKey: .energyArc) ?? .warmupPeakCooldown,
            mixMode: c.decodeIfPresent(MixMode.self, forKey: .mixMode) ?? .club,
            creativity: c.decodeIfPresent(CreativityLevel.self, forKey: .creativity) ?? .club,
            crossoverLowHZ: c.decodeIfPresent(Double.self, forKey: .crossoverLowHZ) ?? 250.0,
            crossoverHighHZ: c.decodeIfPresent(Double.self, forKey: .crossoverHighHZ) ?? 2500.0
        )
    }
}

public struct LoopSpec: Codable, Equatable, Hashable, Sendable {
    public var atBeat: Double
    public var lengthBeats: Double
    public var repeats: Int
    public var mode: LoopMode
    public var role: LoopRole
    public var params: [String: AutoMixParam]

    enum CodingKeys: String, CodingKey {
        case atBeat = "at_beat"
        case lengthBeats = "length_beats"
        case repeats
        case mode
        case role
        case params
    }

    public var extraBeats: Double { Double(repeats - 1) * lengthBeats }
    public var totalBeats: Double { Double(repeats) * lengthBeats }

    public init(
        atBeat: Double,
        lengthBeats: Double,
        repeats: Int = 2,
        mode: LoopMode = .repeat,
        role: LoopRole = .soloHook,
        params: [String: AutoMixParam] = [:]
    ) throws {
        guard atBeat >= 0 else { throw AutoMixDomainError.invalidValue("at_beat do loop não pode ser negativo") }
        guard lengthBeats > 0 else { throw AutoMixDomainError.invalidValue("length_beats do loop precisa ser maior que zero") }
        guard repeats >= 2 else { throw AutoMixDomainError.invalidValue("repeats do loop precisa ser >= 2") }
        self.atBeat = atBeat
        self.lengthBeats = lengthBeats
        self.repeats = repeats
        self.mode = mode
        self.role = role
        self.params = params
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            atBeat: c.decode(Double.self, forKey: .atBeat),
            lengthBeats: c.decode(Double.self, forKey: .lengthBeats),
            repeats: c.decodeIfPresent(Int.self, forKey: .repeats) ?? 2,
            mode: c.decodeIfPresent(LoopMode.self, forKey: .mode) ?? .repeat,
            role: c.decodeIfPresent(LoopRole.self, forKey: .role) ?? .soloHook,
            params: c.decodeIfPresent([String: AutoMixParam].self, forKey: .params) ?? [:]
        )
    }
}

public struct BeatCut: Codable, Equatable, Hashable, Sendable {
    public var startBeat: Int
    public var endBeat: Int
    public var reason: String

    enum CodingKeys: String, CodingKey {
        case startBeat = "start_beat"
        case endBeat = "end_beat"
        case reason
    }

    public var skippedBeats: Int { endBeat - startBeat }

    public init(startBeat: Int, endBeat: Int, reason: String = "") throws {
        guard startBeat >= 0 else { throw AutoMixDomainError.invalidValue("start_beat do corte não pode ser negativo") }
        guard endBeat > startBeat else { throw AutoMixDomainError.invalidValue("end_beat precisa ser maior que start_beat") }
        self.startBeat = startBeat
        self.endBeat = endBeat
        self.reason = reason
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            startBeat: c.decode(Int.self, forKey: .startBeat),
            endBeat: c.decode(Int.self, forKey: .endBeat),
            reason: c.decodeIfPresent(String.self, forKey: .reason) ?? ""
        )
    }
}

public struct EffectSpec: Codable, Equatable, Hashable, Sendable {
    public var kind: EffectKind
    public var atBeat: Double
    public var durationBeats: Double
    public var params: [String: AutoMixParam]

    enum CodingKeys: String, CodingKey {
        case kind
        case atBeat = "at_beat"
        case durationBeats = "duration_beats"
        case params
    }

    public init(
        kind: EffectKind,
        atBeat: Double,
        durationBeats: Double,
        params: [String: AutoMixParam] = [:]
    ) throws {
        guard durationBeats > 0 else { throw AutoMixDomainError.invalidValue("duration_beats precisa ser maior que zero") }
        self.kind = kind
        self.atBeat = atBeat
        self.durationBeats = durationBeats
        self.params = params
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            kind: c.decode(EffectKind.self, forKey: .kind),
            atBeat: c.decode(Double.self, forKey: .atBeat),
            durationBeats: c.decode(Double.self, forKey: .durationBeats),
            params: c.decodeIfPresent([String: AutoMixParam].self, forKey: .params) ?? [:]
        )
    }
}

public struct AutomationCurves: Codable, Equatable, Hashable, Sendable {
    public var u: [Double]
    public var gainA: [Double]
    public var gainB: [Double]
    public var eqALow: [Double]
    public var eqAMid: [Double]
    public var eqAHigh: [Double]
    public var eqBLow: [Double]
    public var eqBMid: [Double]
    public var eqBHigh: [Double]
    public var filterAKnob: [Double]
    public var filterBKnob: [Double]
    public var fxAWet: [Double]
    public var fxBWet: [Double]

    enum CodingKeys: String, CodingKey {
        case u
        case gainA = "gain_a"
        case gainB = "gain_b"
        case eqALow = "eq_a_low"
        case eqAMid = "eq_a_mid"
        case eqAHigh = "eq_a_high"
        case eqBLow = "eq_b_low"
        case eqBMid = "eq_b_mid"
        case eqBHigh = "eq_b_high"
        case filterAKnob = "filter_a_knob"
        case filterBKnob = "filter_b_knob"
        case fxAWet = "fx_a_wet"
        case fxBWet = "fx_b_wet"
    }

    public init(
        u: [Double],
        gainA: [Double],
        gainB: [Double],
        eqALow: [Double],
        eqAMid: [Double],
        eqAHigh: [Double],
        eqBLow: [Double],
        eqBMid: [Double],
        eqBHigh: [Double],
        filterAKnob: [Double],
        filterBKnob: [Double],
        fxAWet: [Double],
        fxBWet: [Double]
    ) throws {
        let n = u.count
        guard n >= 2 else { throw AutoMixDomainError.invalidValue("curvas precisam de pelo menos 2 pontos") }
        let all = [gainA, gainB, eqALow, eqAMid, eqAHigh, eqBLow, eqBMid, eqBHigh, filterAKnob, filterBKnob, fxAWet, fxBWet]
        guard all.allSatisfy({ $0.count == n }) else {
            throw AutoMixDomainError.invalidValue("todas as curvas precisam ter \(n) pontos")
        }
        self.u = u
        self.gainA = gainA
        self.gainB = gainB
        self.eqALow = eqALow
        self.eqAMid = eqAMid
        self.eqAHigh = eqAHigh
        self.eqBLow = eqBLow
        self.eqBMid = eqBMid
        self.eqBHigh = eqBHigh
        self.filterAKnob = filterAKnob
        self.filterBKnob = filterBKnob
        self.fxAWet = fxAWet
        self.fxBWet = fxBWet
    }

    public static func equalPower(points nPoints: Int = 33) -> AutomationCurves {
        let u = (0..<nPoints).map { Double($0) / Double(max(1, nPoints - 1)) }
        let ga = u.map { cos(0.5 * .pi * $0) }
        let gb = u.map { sin(0.5 * .pi * $0) }
        let ones = Array(repeating: 1.0, count: nPoints)
        let zeros = Array(repeating: 0.0, count: nPoints)
        return try! AutomationCurves(
            u: u, gainA: ga, gainB: gb,
            eqALow: ones, eqAMid: ones, eqAHigh: ones,
            eqBLow: ones, eqBMid: ones, eqBHigh: ones,
            filterAKnob: zeros, filterBKnob: zeros,
            fxAWet: zeros, fxBWet: zeros
        )
    }

    public static func bassSwapTemplate(points nPoints: Int = 33, swapU: Double = 0.5) -> AutomationCurves {
        let u = (0..<nPoints).map { Double($0) / Double(max(1, nPoints - 1)) }
        func sig(_ x: Double, center: Double, sharpness: Double = 24.0) -> Double {
            1.0 / (1.0 + exp(-sharpness * (x - center)))
        }
        var gb = u.map { pow(min(max($0 / 0.30, 0.0), 1.0), 0.8) }
        var ga = u.map { pow(min(max((1.0 - $0) / 0.35, 0.0), 1.0), 0.8) }
        ga[0] = 1.0; ga[nPoints - 1] = 0.0
        gb[0] = 0.0; gb[nPoints - 1] = 1.0

        let swap = u.map { sig($0, center: swapU, sharpness: 24.0) }
        let eqALow = swap.map { 1.0 - $0 }
        let eqBLow = swap
        let eqAMid = u.map { pow(max(0.0, cos(0.5 * .pi * $0)), 0.8) }
        let eqBMid = u.map { pow(max(0.0, sin(0.5 * .pi * $0)), 0.8) }
        let eqAHigh = u.map { min(max(1.0 - 0.85 * $0, 0.0), 1.0) }
        let eqBHigh = u.map { min(max(0.25 + 0.75 * $0, 0.0), 1.0) }
        let zeros = Array(repeating: 0.0, count: nPoints)

        return try! AutomationCurves(
            u: u, gainA: ga, gainB: gb,
            eqALow: eqALow, eqAMid: eqAMid, eqAHigh: eqAHigh,
            eqBLow: eqBLow, eqBMid: eqBMid, eqBHigh: eqBHigh,
            filterAKnob: zeros, filterBKnob: zeros,
            fxAWet: zeros, fxBWet: zeros
        )
    }

    public static func stemMashupTemplate(points nPoints: Int = 33) -> AutomationCurves {
        let u = (0..<nPoints).map { Double($0) / Double(max(1, nPoints - 1)) }
        let ga = u.map { min(max(2.0 * (1.0 - $0), 0.0), 1.0) }
        let ones = Array(repeating: 1.0, count: nPoints)
        let zeros = Array(repeating: 0.0, count: nPoints)
        return try! AutomationCurves(
            u: u, gainA: ga, gainB: ones,
            eqALow: ones, eqAMid: ones, eqAHigh: ones,
            eqBLow: ones, eqBMid: ones, eqBHigh: ones,
            filterAKnob: zeros, filterBKnob: zeros,
            fxAWet: zeros, fxBWet: zeros
        )
    }

    public func resampled(to count: Int) -> AutomationCurves {
        func interp(_ vals: [Double]) -> [Double] {
            guard count > 1 else { return [vals.first ?? 0.0] }
            return (0..<count).map { idx in
                let targetU = Double(idx) / Double(count - 1)
                if targetU <= u[0] { return vals[0] }
                if targetU >= u[u.count - 1] { return vals[vals.count - 1] }
                var lo = 0
                var hi = u.count - 1
                while lo + 1 < hi {
                    let mid = (lo + hi) / 2
                    if u[mid] <= targetU { lo = mid } else { hi = mid }
                }
                let span = max(1e-12, u[hi] - u[lo])
                let frac = (targetU - u[lo]) / span
                return vals[lo] + frac * (vals[hi] - vals[lo])
            }
        }
        let nextU = (0..<count).map { Double($0) / Double(max(1, count - 1)) }
        return try! AutomationCurves(
            u: nextU,
            gainA: interp(gainA), gainB: interp(gainB),
            eqALow: interp(eqALow), eqAMid: interp(eqAMid), eqAHigh: interp(eqAHigh),
            eqBLow: interp(eqBLow), eqBMid: interp(eqBMid), eqBHigh: interp(eqBHigh),
            filterAKnob: interp(filterAKnob), filterBKnob: interp(filterBKnob),
            fxAWet: interp(fxAWet), fxBWet: interp(fxBWet)
        )
    }
}

public struct TrackEntry: Codable, Equatable, Hashable, Sendable {
    public var id: String
    public var file: String
    public var bpm: Double
    public var key: String
    public var lufs: Double
    public var cueIn: Int
    public var cueOut: Int
    public var analysis: String?
    public var pitchShiftSemitones: Int
    public var gainDB: Double
    public var fx: [EffectSpec]
    public var loops: [LoopSpec]
    public var cuts: [BeatCut]

    enum CodingKeys: String, CodingKey {
        case id, file, bpm, key, lufs, analysis, fx, loops, cuts
        case cueIn = "cue_in"
        case cueOut = "cue_out"
        case pitchShiftSemitones = "pitch_shift_semitones"
        case gainDB = "gain_db"
    }

    public var effectiveBeats: Double {
        let base = Double(cueOut - cueIn)
        let skipped = cuts.reduce(0.0) { $0 + Double($1.skippedBeats) }
        let added = loops.reduce(0.0) { $0 + $1.extraBeats }
        return max(1.0, base - skipped + added)
    }

    public init(
        id: String,
        file: String,
        bpm: Double,
        key: String,
        lufs: Double = -14.0,
        cueIn: Int,
        cueOut: Int,
        analysis: String? = nil,
        pitchShiftSemitones: Int = 0,
        gainDB: Double = 0.0,
        fx: [EffectSpec] = [],
        loops: [LoopSpec] = [],
        cuts: [BeatCut] = []
    ) throws {
        guard bpm > 0 else { throw AutoMixDomainError.invalidValue("BPM inválido em \(id): \(bpm)") }
        guard cueOut > cueIn else {
            throw AutoMixDomainError.invalidValue("cue_out (\(cueOut)) precisa ser maior que cue_in (\(cueIn)) em \(id)")
        }
        if !cuts.isEmpty {
            let ordered = cuts.sorted { $0.startBeat < $1.startBeat }
            var prevEnd = cueIn
            for c in ordered {
                guard c.startBeat > cueIn, c.endBeat < cueOut else {
                    throw AutoMixDomainError.invalidValue("corte [\(c.startBeat)..\(c.endBeat)] fora de (\(cueIn), \(cueOut)) em \(id)")
                }
                guard c.startBeat >= prevEnd else {
                    throw AutoMixDomainError.invalidValue("cortes sobrepostos em \(id)")
                }
                prevEnd = c.endBeat
            }
        }
        self.id = id
        self.file = file
        self.bpm = bpm
        self.key = key
        self.lufs = lufs
        self.cueIn = cueIn
        self.cueOut = cueOut
        self.analysis = analysis
        self.pitchShiftSemitones = pitchShiftSemitones
        self.gainDB = gainDB
        self.fx = fx
        self.loops = loops
        self.cuts = cuts
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: c.decode(String.self, forKey: .id),
            file: c.decode(String.self, forKey: .file),
            bpm: c.decode(Double.self, forKey: .bpm),
            key: c.decode(String.self, forKey: .key),
            lufs: c.decodeIfPresent(Double.self, forKey: .lufs) ?? -14.0,
            cueIn: c.decode(Int.self, forKey: .cueIn),
            cueOut: c.decode(Int.self, forKey: .cueOut),
            analysis: c.decodeIfPresent(String.self, forKey: .analysis),
            pitchShiftSemitones: c.decodeIfPresent(Int.self, forKey: .pitchShiftSemitones) ?? 0,
            gainDB: c.decodeIfPresent(Double.self, forKey: .gainDB) ?? 0.0,
            fx: c.efeitos(.fx),
            loops: c.decodeIfPresent([LoopSpec].self, forKey: .loops) ?? [],
            cuts: c.decodeIfPresent([BeatCut].self, forKey: .cuts) ?? []
        )
    }
}

public struct TransitionSpec: Codable, Equatable, Hashable, Sendable {
    public var fromID: String
    public var toID: String
    public var style: TransitionStyle
    public var beats: Int
    public var tempoRamp: RampCurve
    public var useStems: Bool
    public var stemMode: StemMode
    public var fxOut: EffectSpec?
    public var fxIn: EffectSpec?
    public var loopA: LoopSpec?
    public var loopB: LoopSpec?
    public var curves: AutomationCurves?
    public var metrics: [String: Double]
    public var swapBeat: Int?

    enum CodingKeys: String, CodingKey {
        case fromID = "from"
        case toID = "to"
        case style
        case beats
        case tempoRamp = "tempo_ramp"
        case useStems = "use_stems"
        case stemMode = "stem_mode"
        case fxOut = "fx_out"
        case fxIn = "fx_in"
        case loopA = "loop_a"
        case loopB = "loop_b"
        case curves
        case metrics
        case swapBeat = "swap_beat"
    }

    public init(
        fromID: String,
        toID: String,
        style: TransitionStyle,
        beats: Int,
        tempoRamp: RampCurve = .sCurve,
        useStems: Bool = false,
        stemMode: StemMode = .none,
        fxOut: EffectSpec? = nil,
        fxIn: EffectSpec? = nil,
        loopA: LoopSpec? = nil,
        loopB: LoopSpec? = nil,
        curves: AutomationCurves? = nil,
        metrics: [String: Double] = [:],
        swapBeat: Int? = nil
    ) throws {
        guard beats >= 2 else {
            throw AutoMixDomainError.invalidValue("transição precisa de pelo menos 2 batidas")
        }
        if let sb = swapBeat, !(0 < sb && sb < beats) {
            throw AutoMixDomainError.invalidValue("swap_beat (\(sb)) precisa ficar entre 1 e \(beats - 1)")
        }
        self.fromID = fromID
        self.toID = toID
        self.style = style
        self.beats = beats
        self.tempoRamp = tempoRamp
        self.useStems = useStems
        self.stemMode = stemMode
        self.fxOut = fxOut
        self.fxIn = fxIn
        self.loopA = loopA
        self.loopB = loopB
        self.curves = curves
        self.metrics = metrics
        self.swapBeat = swapBeat
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            fromID: c.decode(String.self, forKey: .fromID),
            toID: c.decode(String.self, forKey: .toID),
            style: c.decode(TransitionStyle.self, forKey: .style),
            beats: c.decode(Int.self, forKey: .beats),
            tempoRamp: c.decodeIfPresent(RampCurve.self, forKey: .tempoRamp) ?? .sCurve,
            useStems: c.decodeIfPresent(Bool.self, forKey: .useStems) ?? false,
            stemMode: c.decodeIfPresent(StemMode.self, forKey: .stemMode) ?? .none,
            fxOut: c.efeito(.fxOut),
            fxIn: c.efeito(.fxIn),
            loopA: c.decodeIfPresent(LoopSpec.self, forKey: .loopA),
            loopB: c.decodeIfPresent(LoopSpec.self, forKey: .loopB),
            curves: c.decodeIfPresent(AutomationCurves.self, forKey: .curves),
            metrics: c.decodeIfPresent([String: Double].self, forKey: .metrics) ?? [:],
            swapBeat: c.decodeIfPresent(Int.self, forKey: .swapBeat)
        )
    }
}

/// Roteiro completo de mixagem DJ (serializável em JSON).
/// Um loop do Catálogo de Sons por cima de uma transição: entra até 32 batidas antes da janela e sai até 32 depois, na grade do set.
public struct LoopLayer: Codable, Equatable, Hashable, Sendable {
    /// Quantas batidas a camada pode passar da janela, de cada lado.
    public static let margem = 32
    /// Quantas camadas cabem numa transição.
    public static let maximoPorTransicao = 4

    public var soundID: String
    public var name: String
    public var sha256: String
    public var transition: Int
    /// Em batidas da janela, a partir do começo dela; negativo começa antes.
    public var startBeat: Int
    public var beats: Int
    public var role: PapelDoLoop
    /// Relativo ao nível padrão das camadas, 8 dB abaixo dos decks.
    public var gainDB: Double
    public var semitones: Int
    public var fadeInBeats: Int
    public var fadeOutBeats: Int

    enum CodingKeys: String, CodingKey {
        case soundID = "sound_id", name, sha256, transition, startBeat = "start_beat", beats, role, gainDB = "gain_db", semitones
        case fadeInBeats = "fade_in_beats", fadeOutBeats = "fade_out_beats"
    }

    public init(soundID: String, name: String = "", sha256: String = "", transition: Int, startBeat: Int, beats: Int, role: PapelDoLoop,
                gainDB: Double = 0, semitones: Int = 0, fadeInBeats: Int = 0, fadeOutBeats: Int = 0) {
        self.soundID = soundID
        self.name = name
        self.sha256 = sha256
        self.transition = transition
        self.startBeat = startBeat
        self.beats = beats
        self.role = role
        self.gainDB = gainDB
        self.semitones = semitones
        self.fadeInBeats = fadeInBeats
        self.fadeOutBeats = fadeOutBeats
    }

    public var endBeat: Int { startBeat + beats }
}

public struct MixPlan: Codable, Equatable, Hashable, Sendable {
    public var tracks: [TrackEntry]
    public var transitions: [TransitionSpec]
    public var master: AutoMixMasterConfig
    public var notes: [String]
    /// Os loops do Catálogo por cima das transições. Vazio, não aparece no JSON: os planos sem camadas ficam com os mesmos bytes.
    public var layers: [LoopLayer]

    enum CodingKeys: String, CodingKey { case tracks, transitions, master, notes, layers }

    public init(
        tracks: [TrackEntry],
        transitions: [TransitionSpec],
        master: AutoMixMasterConfig = try! AutoMixMasterConfig(),
        notes: [String] = [],
        layers: [LoopLayer] = []
    ) {
        self.layers = layers
        self.tracks = tracks
        self.transitions = transitions
        self.master = master
        self.notes = notes
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.tracks = try c.decode([TrackEntry].self, forKey: .tracks)
        self.transitions = try c.decodeIfPresent([TransitionSpec].self, forKey: .transitions) ?? []
        self.master = try c.decodeIfPresent(AutoMixMasterConfig.self, forKey: .master) ?? (try AutoMixMasterConfig())
        self.notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        self.layers = try c.decodeIfPresent([LoopLayer].self, forKey: .layers) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(tracks, forKey: .tracks)
        try c.encode(transitions, forKey: .transitions)
        try c.encode(master, forKey: .master)
        try c.encode(notes, forKey: .notes)
        if !layers.isEmpty { try c.encode(layers, forKey: .layers) }
    }

    /// Por que a camada não cabe no plano; `nil` se cabe. Antes da janela ela toca sobre a faixa que sai e, depois, sobre a que entra: os
    /// trechos delas ali não podem ter corte nem loop, que mudariam a grade.
    public func problema(da l: LoopLayer) -> String? {
        guard transitions.indices.contains(l.transition), tracks.indices.contains(l.transition + 1) else { return "a transição não existe" }
        let tr = transitions[l.transition], a = tracks[l.transition], b = tracks[l.transition + 1]
        guard !l.soundID.isEmpty else { return "falta o som" }
        guard l.beats >= 4, l.beats % 4 == 0, l.startBeat % 4 == 0 else { return "start_beat e beats são múltiplos de 4, com beats >= 4" }
        guard l.startBeat >= -LoopLayer.margem, l.endBeat <= tr.beats + LoopLayer.margem else {
            return "a camada passa mais de \(LoopLayer.margem) batidas da janela (de 0 a \(tr.beats))"
        }
        guard l.startBeat < tr.beats, l.endBeat > 0 else { return "a camada não encosta na janela (de 0 a \(tr.beats))" }
        guard l.fadeInBeats >= 0, l.fadeOutBeats >= 0, l.fadeInBeats + l.fadeOutBeats <= l.beats else { return "os fades não cabem na camada" }
        guard l.gainDB.isFinite, (-24...6).contains(l.gainDB) else { return "gain_db vai de -24 a 6" }
        guard (-12...12).contains(l.semitones) else { return "semitones vai de -12 a 12" }
        func livre(_ t: TrackEntry, _ de: Double, _ ate: Double) -> Bool {
            !t.cuts.contains { Double($0.startBeat) < ate && Double($0.endBeat) > de }
                && !t.loops.contains { $0.atBeat < ate && $0.atBeat + $0.lengthBeats > de }
        }
        if l.startBeat < 0 {
            let fim = a.cueOut - tr.beats, inicio = fim + l.startBeat
            guard inicio >= a.cueIn + (l.transition > 0 ? transitions[l.transition - 1].beats : 0) else {
                return "antes da janela não há \(-l.startBeat) batidas da faixa que sai tocando sozinha"
            }
            guard livre(a, Double(inicio), Double(fim)) else { return "há um corte ou um loop da faixa que sai no trecho antes da janela" }
        }
        if l.endBeat > tr.beats {
            // a mesma regra de oitava do motor: B a quase o dobro de A gasta duas batidas por batida da janela
            let razao = b.bpm / a.bpm, escala = razao > 1.45 ? 0.5 : razao < 0.68 ? 2.0 : 1.0
            let repetido = tr.loopB.map { min(Double($0.repeats - 1) * $0.lengthBeats, max(0, Double(tr.beats) / escala - $0.lengthBeats)) } ?? 0
            let inicio = Double(b.cueIn) + Double(tr.beats) / escala - repetido
            let fim = inicio + Double(l.endBeat - tr.beats) / escala
            guard fim <= Double(b.cueOut - (l.transition + 1 < transitions.count ? transitions[l.transition + 1].beats : 0)) else {
                return "depois da janela não há \(l.endBeat - tr.beats) batidas da faixa que entra tocando sozinha"
            }
            guard livre(b, inicio, fim) else { return "há um corte ou um loop da faixa que entra no trecho depois da janela" }
        }
        return nil
    }

    /// O plano depois de uma edição nas faixas ou nas transições: a camada que passou do limite é encurtada até caber na janela, e a que nem
    /// assim cabe sai.
    func ajustandoCamadas() -> MixPlan {
        var p = self
        p.layers = layers.compactMap { l in
            if problema(da: l) == nil { return l }
            guard transitions.indices.contains(l.transition) else { return nil }
            var menor = l
            menor.startBeat = max(0, l.startBeat)
            menor.beats = (min(l.endBeat, transitions[l.transition].beats) - menor.startBeat) / 4 * 4
            menor.fadeInBeats = min(l.fadeInBeats, max(0, menor.beats / 2))
            menor.fadeOutBeats = min(l.fadeOutBeats, max(0, menor.beats / 2))
            return problema(da: menor) == nil ? menor : nil
        }
        return p
    }

    public func validate() throws {
        guard !tracks.isEmpty else {
            throw AutoMixDomainError.invalidValue("o plano de mixagem não contém faixas")
        }
        let ids = tracks.map(\.id)
        guard Set(ids).count == ids.count else {
            throw AutoMixDomainError.invalidValue("IDs de faixa duplicados no plano")
        }
        guard transitions.count == tracks.count - 1 else {
            throw AutoMixDomainError.invalidValue(
                "esperadas \(tracks.count - 1) transições para \(tracks.count) faixas, recebidas \(transitions.count)"
            )
        }
        for (idx, tr) in transitions.enumerated() {
            let a = tracks[idx], b = tracks[idx + 1]
            guard tr.fromID == a.id, tr.toID == b.id else {
                throw AutoMixDomainError.invalidValue("transição #\(idx) liga (\(tr.fromID)->\(tr.toID)), esperado (\(a.id)->\(b.id))")
            }
            guard tr.beats <= (a.cueOut - a.cueIn) else {
                throw AutoMixDomainError.invalidValue("transição #\(idx) (\(tr.beats) batidas) excede duração útil de \(a.id)")
            }
            guard tr.beats <= (b.cueOut - b.cueIn) else {
                throw AutoMixDomainError.invalidValue("transição #\(idx) (\(tr.beats) batidas) excede duração útil de \(b.id)")
            }
        }
        for (idx, entry) in tracks.enumerated() where !entry.cuts.isEmpty {
            let trIn = idx > 0 ? transitions[idx - 1].beats : 0
            let trOut = idx < tracks.count - 1 ? transitions[idx].beats : 0
            let soloStart = entry.cueIn + trIn
            let soloEnd = entry.cueOut - trOut
            for c in entry.cuts {
                guard c.startBeat >= soloStart, c.endBeat <= soloEnd else {
                    throw AutoMixDomainError.invalidValue(
                        "corte [\(c.startBeat)..\(c.endBeat)] em \(entry.id) invade zona de transição (zona solo: [\(soloStart)..\(soloEnd)])"
                    )
                }
            }
        }
        for l in layers {
            if let motivo = problema(da: l) { throw AutoMixDomainError.invalidValue("camada de loop \(l.name.isEmpty ? l.soundID : l.name): \(motivo)") }
        }
        for (t, lista) in Dictionary(grouping: layers, by: \.transition) where lista.count > LoopLayer.maximoPorTransicao {
            throw AutoMixDomainError.invalidValue("a transição #\(t) tem \(lista.count) camadas de loop; o máximo é \(LoopLayer.maximoPorTransicao)")
        }
    }
}
