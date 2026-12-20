import Foundation

/// Opções de planejamento do motor DJ `v2` (equivalente nativo de `engine/options.py`).
public struct PlanOptions: Sendable {
    public var energyArc: EnergyArc
    public var mixMode: MixMode
    public var creativity: CreativityLevel
    public var targetLUFS: Double
    public var truePeakDB: Double
    public var sampleRate: Int
    public var transitionBeats: Int?
    public var allowPitchShift: Bool
    public var useStems: Bool
    public var addTrackFX: Bool
    public var allowLoops: Bool
    public var allowCuts: Bool
    public var allowMashups: Bool
    public var ddspSteps: Int
    public var baseDir: URL?
    /// Modelo embutido Bradley-Terry (`StyleLearner`). `nil` ou vazio = regra fixa.
    public var styleModel: StylePreferenceModel?
    /// Rascunho: pula o otimizador DDSP (usa curvas da gramática + avaliação rápida).
    public var dryRun: Bool

    public init(
        energyArc: EnergyArc = .warmupPeakCooldown,
        mixMode: MixMode = .club,
        creativity: CreativityLevel = .club,
        targetLUFS: Double = -14.0,
        truePeakDB: Double = -1.0,
        sampleRate: Int = 44100,
        transitionBeats: Int? = nil,
        allowPitchShift: Bool = true,
        useStems: Bool = false,
        addTrackFX: Bool = true,
        allowLoops: Bool = true,
        allowCuts: Bool = true,
        allowMashups: Bool = true,
        ddspSteps: Int = 120,
        baseDir: URL? = nil,
        styleModel: StylePreferenceModel? = nil,
        dryRun: Bool = false
    ) {
        self.energyArc = energyArc
        self.mixMode = mixMode
        self.creativity = creativity
        self.targetLUFS = targetLUFS
        self.truePeakDB = truePeakDB
        self.sampleRate = sampleRate
        self.transitionBeats = transitionBeats
        self.allowPitchShift = allowPitchShift
        self.useStems = useStems
        self.addTrackFX = addTrackFX
        self.allowLoops = allowLoops
        self.allowCuts = allowCuts
        self.allowMashups = allowMashups
        self.ddspSteps = ddspSteps
        self.baseDir = baseDir
        self.styleModel = styleModel
        self.dryRun = dryRun
    }
}

/// Janela e estilo decididos para uma transição (ex.: compositor por IA).
public struct TransitionChoice: Equatable, Hashable, Sendable {
    public let cueOutA: Int
    public let cueInB: Int
    public let beats: Int
    public let style: TransitionStyle?
    public let mashup: Bool?

    public init(cueOutA: Int, cueInB: Int, beats: Int, style: TransitionStyle? = nil, mashup: Bool? = nil) {
        self.cueOutA = cueOutA
        self.cueInB = cueInB
        self.beats = beats
        self.style = style
        self.mashup = mashup
    }
}

/// Decisões externas que o planner segue no lugar das próprias.
public struct PlanDirectives: Equatable, Sendable {
    public var order: [String]?
    public var choices: [Int: TransitionChoice]
    public var firstCueIn: Int?
    public var origin: String?

    public init(
        order: [String]? = nil,
        choices: [Int: TransitionChoice] = [:],
        firstCueIn: Int? = nil,
        origin: String? = nil
    ) {
        self.order = order
        self.choices = choices
        self.firstCueIn = firstCueIn
        self.origin = origin
    }
}

public enum AutoMixPlanError: Error, LocalizedError, Sendable {
    case emptyTracks
    case invalidDirective(index: Int, message: String)
    case invalidOrder(String)
    case invalidEdit(String)

    public var errorDescription: String? {
        switch self {
        case .emptyTracks:
            return "nenhuma faixa analisada fornecida para planejar o set"
        case let .invalidDirective(idx, msg):
            return "transição #\(idx + 1): \(msg)"
        case let .invalidOrder(msg):
            return msg
        case let .invalidEdit(msg):
            return msg
        }
    }
}

public struct WindowDecision: Equatable, Sendable {
    public let cueOutA: Int
    public let cueInB: Int
    public let beats: Int
    public let archetype: String
    public let vocalOverlap: Double
    public let harmonicClash: Double
    public let tivSimilarity: Double
    public let energyJump: Double
    public let score: Double
    public let swapBeat: Int?
    public let phraseLevel: Int

    public init(
        cueOutA: Int,
        cueInB: Int,
        beats: Int,
        archetype: String,
        vocalOverlap: Double,
        harmonicClash: Double,
        tivSimilarity: Double,
        energyJump: Double,
        score: Double,
        swapBeat: Int? = nil,
        phraseLevel: Int = 1
    ) {
        self.cueOutA = cueOutA
        self.cueInB = cueInB
        self.beats = beats
        self.archetype = archetype
        self.vocalOverlap = vocalOverlap
        self.harmonicClash = harmonicClash
        self.tivSimilarity = tivSimilarity
        self.energyJump = energyJump
        self.score = score
        self.swapBeat = swapBeat
        self.phraseLevel = phraseLevel
    }
}

public struct WindowFacts: Equatable, Sendable {
    public let tempoScale: Double
    public let deliversDropB: Bool
    public let hasLoopOut: Bool
    public let hasLoopIn: Bool
    public let allowedStyles: [TransitionStyle]
}

public struct MashupVerdict: Equatable, Sendable {
    public let ok: Bool
    public let reason: String
    public let measures: [String: Double]

    public init(ok: Bool, reason: String, measures: [String: Double] = [:]) {
        self.ok = ok
        self.reason = reason
        self.measures = measures
    }
}

public struct PlanOutcome: Sendable {
    public let plan: MixPlan
    public let fallbacks: [(index: Int, reason: String)]
    public let aFreeBeats: [Int: Int]

    public init(plan: MixPlan, fallbacks: [(index: Int, reason: String)] = [], aFreeBeats: [Int: Int] = [:]) {
        self.plan = plan
        self.fallbacks = fallbacks
        self.aFreeBeats = aFreeBeats
    }
}

public struct DressRequest: Sendable {
    public var style: TransitionStyle?
    public var beats: Int?
    public var tempoRamp: RampCurve?
    public var useStems: Bool?
    public var stemMode: StemMode?
    public var fxOut: EffectSpec?
    public var fxIn: EffectSpec?
    public var loopA: LoopSpec?
    public var loopB: LoopSpec?
    public var curves: AutomationCurves?
    public var template: String?
    public var clear: Set<String>
    public var optimizeCurves: Bool
    public var ddspSteps: Int?

    public init(
        style: TransitionStyle? = nil,
        beats: Int? = nil,
        tempoRamp: RampCurve? = nil,
        useStems: Bool? = nil,
        stemMode: StemMode? = nil,
        fxOut: EffectSpec? = nil,
        fxIn: EffectSpec? = nil,
        loopA: LoopSpec? = nil,
        loopB: LoopSpec? = nil,
        curves: AutomationCurves? = nil,
        template: String? = nil,
        clear: Set<String> = [],
        optimizeCurves: Bool = false,
        ddspSteps: Int? = nil
    ) {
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
        self.template = template
        self.clear = clear
        self.optimizeCurves = optimizeCurves
        self.ddspSteps = ddspSteps
    }
}
