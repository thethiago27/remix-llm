import Foundation

public enum GrammarAnchor: String, Sendable {
    case start, swap, end
}

public enum SwapRule: String, Sendable {
    case half, drop, lastPhrase, cutPoint
}

public struct GrammarKey: Sendable {
    public let anchor: GrammarAnchor
    public let offset: Double
    public let value: Double
    public init(_ anchor: GrammarAnchor, _ offset: Double, _ value: Double) {
        self.anchor = anchor
        self.offset = offset
        self.value = value
    }
}

public struct LaneSpec: Sendable {
    public let lane: String
    public let keys: [GrammarKey]
    public init(_ lane: String, _ keys: [GrammarKey]) {
        self.lane = lane
        self.keys = keys
    }
}

public struct FxRule: Sendable {
    public let kind: EffectKind
    public let anchor: GrammarAnchor
    public let offsetBeats: Double
    public let durationBeats: Double
    public let params: [String: AutoMixParam]
    public let endAtAnchor: Bool
    public let requireAddFX: Bool

    public init(
        kind: EffectKind,
        anchor: GrammarAnchor,
        offsetBeats: Double,
        durationBeats: Double,
        params: [String: AutoMixParam] = [:],
        endAtAnchor: Bool = false,
        requireAddFX: Bool = true
    ) {
        self.kind = kind
        self.anchor = anchor
        self.offsetBeats = offsetBeats
        self.durationBeats = durationBeats
        self.params = params
        self.endAtAnchor = endAtAnchor
        self.requireAddFX = requireAddFX
    }

    public func build(length: Int, swap: Int, options: PlanOptions) -> EffectSpec? {
        if requireAddFX && !options.addTrackFX { return nil }
        let base: Double = anchor == .start ? 0.0 : (anchor == .swap ? Double(swap) : Double(length))
        let atB: Double
        let dur: Double
        if endAtAnchor {
            let endB = min(Double(length), max(0.5, base + offsetBeats))
            dur = min(durationBeats, endB)
            atB = max(0.0, endB - dur)
        } else {
            atB = min(Double(length) - 0.5, max(0.0, base + offsetBeats))
            dur = min(durationBeats, max(0.5, Double(length) - atB))
        }
        guard dur > 0.0, atB + dur <= Double(length) + 1e-6 else { return nil }
        return try? EffectSpec(kind: kind, atBeat: atB, durationBeats: dur, params: params)
    }
}

public struct LoopRule: Sendable {
    public let useLoopA: Bool
    public let useLoopB: Bool
    public init(useLoopA: Bool = false, useLoopB: Bool = false) {
        self.useLoopA = useLoopA
        self.useLoopB = useLoopB
    }
}

public struct StemRule: Sendable {
    public let mode: StemMode
    public let allowMashup: Bool
    public init(mode: StemMode = .none, allowMashup: Bool = true) {
        self.mode = mode
        self.allowMashup = allowMashup
    }

    public func resolve(_ d: TransitionDecision, options: PlanOptions) -> (useStems: Bool, mode: StemMode) {
        if d.mashup && allowMashup && options.useStems && d.facts.stemsNeural {
            return (true, .vocalMashupA)
        }
        if mode != .none && options.useStems {
            return (true, mode)
        }
        return (false, .none)
    }
}

public struct StyleTemplate: Sendable {
    public let style: TransitionStyle
    public let minBeats: Int
    public let swapRule: SwapRule
    public let lanes: [LaneSpec]
    public let swapLanes: Set<String>
    public let fxOut: FxRule?
    public let fxIn: FxRule?
    public let loops: LoopRule
    public let stems: StemRule
    public let rampCurve: RampCurve
    public let refineLanes: Set<String>
    public let needs: Set<String>
}

public struct CompiledTransition: Sendable {
    public let spec: TransitionSpec
    public let refineLanes: Set<String>
    public let notes: [String]
}

public enum TransitionGrammar {
    public static let nPoints = 33
    public static let curveNames: [String] = [
        "gain_a", "gain_b",
        "eq_a_low", "eq_a_mid", "eq_a_high",
        "eq_b_low", "eq_b_mid", "eq_b_high",
        "filter_a_knob", "filter_b_knob",
        "fx_a_wet", "fx_b_wet",
    ]
    public static let neutral: [String: Double] = [
        "gain_a": 1.0, "gain_b": 0.0,
        "eq_a_low": 1.0, "eq_a_mid": 1.0, "eq_a_high": 1.0,
        "eq_b_low": 1.0, "eq_b_mid": 1.0, "eq_b_high": 1.0,
        "filter_a_knob": 0.0, "filter_b_knob": 0.0,
        "fx_a_wet": 0.0, "fx_b_wet": 0.0,
    ]

    private static let bassLowLanes: [LaneSpec] = [
        LaneSpec("eq_a_low", [GrammarKey(.swap, -1.0, 1.0), GrammarKey(.swap, 1.0, 0.0)]),
        LaneSpec("eq_b_low", [GrammarKey(.swap, -1.0, 0.0), GrammarKey(.swap, 1.0, 1.0)]),
    ]
    private static let basicRefine: Set<String> = [
        "gain_a", "gain_b", "eq_a_mid", "eq_b_mid", "eq_a_high", "eq_b_high",
    ]

    public static let templates: [TransitionStyle: StyleTemplate] = [
        .bassSwap: StyleTemplate(
            style: .bassSwap, minBeats: 8, swapRule: .half,
            lanes: [
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 1)]),
                LaneSpec("gain_a", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0)]),
            ] + bassLowLanes + [
                LaneSpec("eq_b_high", [GrammarKey(.start, 0, 0.35), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_high", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.35)]),
                LaneSpec("eq_b_mid", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_mid", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.40)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: ["drums_both"]
        ),
        .eqBlend: StyleTemplate(
            style: .eqBlend, minBeats: 8, swapRule: .half,
            lanes: bassLowLanes + [
                LaneSpec("eq_a_mid", [GrammarKey(.start, 0, 1), GrammarKey(.end, 0, 0.45)]),
                LaneSpec("eq_b_mid", [GrammarKey(.start, 0, 0.45), GrammarKey(.end, 0, 1)]),
                LaneSpec("eq_a_high", [GrammarKey(.start, 0, 1), GrammarKey(.end, 0, 0.35)]),
                LaneSpec("eq_b_high", [GrammarKey(.start, 0, 0.35), GrammarKey(.end, 0, 1)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: []
        ),
        .filterSweep: StyleTemplate(
            style: .filterSweep, minBeats: 4, swapRule: .half,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.start, 0, 1), GrammarKey(.end, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.end, 0, 1)]),
            ] + bassLowLanes + [
                LaneSpec("filter_a_knob", [GrammarKey(.swap, 0, 0), GrammarKey(.end, 0, 0.72)]),
                LaneSpec("filter_b_knob", [GrammarKey(.start, 0, -0.58), GrammarKey(.swap, 0, 0)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine.union(["filter_a_knob", "filter_b_knob"]), needs: []
        ),
        .echoOut: StyleTemplate(
            style: .echoOut, minBeats: 4, swapRule: .lastPhrase,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.start, 0, 1), GrammarKey(.swap, 0, 0.80), GrammarKey(.end, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 1)]),
            ] + bassLowLanes + [
                LaneSpec("fx_a_wet", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 0.72)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"],
            fxOut: FxRule(
                kind: .echoOut, anchor: .swap, offsetBeats: 0, durationBeats: 4,
                params: ["beat_division": .double(0.75), "feedback": .double(0.52), "tail_beats": .double(4.0)],
                endAtAnchor: true, requireAddFX: false
            ),
            fxIn: nil, loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: []
        ),
        .stemVocalBridge: StyleTemplate(
            style: .stemVocalBridge, minBeats: 8, swapRule: .half,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.start, 0, 1), GrammarKey(.swap, 0, 0.90), GrammarKey(.end, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.start, 4, 1)]),
            ] + bassLowLanes,
            swapLanes: [], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(mode: .vocalBridgeA, allowMashup: true), rampCurve: .sCurve,
            refineLanes: [], needs: ["stems_neural"]
        ),
        .dropSwap: StyleTemplate(
            style: .dropSwap, minBeats: 8, swapRule: .drop,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.start, 0, 1), GrammarKey(.swap, 0, 0.85), GrammarKey(.end, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 1)]),
            ] + bassLowLanes + [
                LaneSpec("eq_b_mid", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_mid", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.40)]),
                LaneSpec("eq_b_high", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_high", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.35)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: []
        ),
        .riserDropSwap: StyleTemplate(
            style: .riserDropSwap, minBeats: 8, swapRule: .drop,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.start, 0, 1), GrammarKey(.swap, 0, 0.85), GrammarKey(.end, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 1)]),
            ] + bassLowLanes + [
                LaneSpec("eq_b_mid", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_mid", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.40)]),
                LaneSpec("eq_b_high", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_high", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.35)]),
                LaneSpec("filter_a_knob", [GrammarKey(.swap, -2, 0), GrammarKey(.end, 0, 0.55)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"],
            fxOut: FxRule(
                kind: .noiseRiser, anchor: .swap, offsetBeats: 0, durationBeats: 8,
                params: ["mode": .string("up"), "start_hz": .double(260), "end_hz": .double(7800), "q": .double(2.4), "level": .double(0.24)],
                endAtAnchor: true, requireAddFX: false
            ),
            fxIn: FxRule(
                kind: .subDrop, anchor: .swap, offsetBeats: 0, durationBeats: 2,
                params: ["start_hz": .double(90), "end_hz": .double(36), "level": .double(0.35), "decay_beats": .double(2.0)],
                endAtAnchor: false, requireAddFX: false
            ),
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: []
        ),
        .vinylBrakeCut: StyleTemplate(
            style: .vinylBrakeCut, minBeats: 4, swapRule: .cutPoint,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.swap, -2, 1), GrammarKey(.swap, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.swap, -1, 0), GrammarKey(.swap, 1, 1)]),
            ] + bassLowLanes,
            swapLanes: ["eq_a_low", "eq_b_low"],
            fxOut: FxRule(kind: .vinylBrake, anchor: .swap, offsetBeats: 0, durationBeats: 2, endAtAnchor: true, requireAddFX: false),
            fxIn: nil, loops: LoopRule(), stems: StemRule(), rampCurve: .constant,
            refineLanes: [], needs: []
        ),
        .backspinCut: StyleTemplate(
            style: .backspinCut, minBeats: 4, swapRule: .cutPoint,
            lanes: [
                LaneSpec("gain_a", [GrammarKey(.swap, -2, 1), GrammarKey(.swap, 0, 0)]),
                LaneSpec("gain_b", [GrammarKey(.swap, -1, 0), GrammarKey(.swap, 1, 1)]),
            ] + bassLowLanes,
            swapLanes: ["eq_a_low", "eq_b_low"],
            fxOut: FxRule(kind: .backspin, anchor: .swap, offsetBeats: 0, durationBeats: 2, endAtAnchor: true, requireAddFX: false),
            fxIn: nil, loops: LoopRule(), stems: StemRule(), rampCurve: .constant,
            refineLanes: [], needs: []
        ),
        .loopOutBlend: StyleTemplate(
            style: .loopOutBlend, minBeats: 8, swapRule: .half,
            lanes: [
                LaneSpec("gain_b", [GrammarKey(.start, 0, 0), GrammarKey(.swap, 0, 1)]),
                LaneSpec("gain_a", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0)]),
            ] + bassLowLanes + [
                LaneSpec("eq_b_high", [GrammarKey(.start, 0, 0.35), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_high", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.35)]),
                LaneSpec("eq_b_mid", [GrammarKey(.start, 0, 0.45), GrammarKey(.swap, 0, 1)]),
                LaneSpec("eq_a_mid", [GrammarKey(.swap, 0, 1), GrammarKey(.end, 0, 0.40)]),
            ],
            swapLanes: ["eq_a_low", "eq_b_low"], fxOut: nil, fxIn: nil,
            loops: LoopRule(useLoopA: true, useLoopB: true), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: basicRefine, needs: ["loop_out"]
        ),
        .crossfade: StyleTemplate(
            style: .crossfade, minBeats: 4, swapRule: .half,
            lanes: [], swapLanes: [], fxOut: nil, fxIn: nil,
            loops: LoopRule(), stems: StemRule(), rampCurve: .sCurve,
            refineLanes: [], needs: []
        ),
    ]

    public static func raisedCosineThrough(_ keys: [(Double, Double)], grid: [Double]) -> [Double] {
        guard !keys.isEmpty else { return [Double](repeating: 0.0, count: grid.count) }
        var dedup: [(Double, Double)] = []
        for (t, v) in keys {
            if let last = dedup.last, abs(t - last.0) < 1e-6 {
                dedup[dedup.count - 1] = (t, v)
            } else {
                dedup.append((t, v))
            }
        }
        var out = [Double](repeating: dedup[0].1, count: grid.count)
        for i in 0..<(dedup.count - 1) {
            let (t0, v0) = dedup[i]
            let (t1, v1) = dedup[i + 1]
            let span = max(1e-9, t1 - t0)
            for j in grid.indices where grid[j] >= t0 && grid[j] <= t1 {
                let u = min(1.0, max(0.0, (grid[j] - t0) / span))
                out[j] = v0 + (v1 - v0) * 0.5 * (1.0 - cos(Double.pi * u))
            }
        }
        let lastT = dedup[dedup.count - 1].0
        let lastV = dedup[dedup.count - 1].1
        for j in grid.indices where grid[j] > lastT {
            out[j] = lastV
        }
        return out
    }

    private static func clampLanes(_ lanes: inout [String: [Double]]) {
        if var ga = lanes["gain_a"] {
            var m = Double.infinity
            for i in ga.indices {
                m = min(m, min(1.2, max(0.0, ga[i])))
                ga[i] = m
            }
            lanes["gain_a"] = ga
        }
        if var gb = lanes["gain_b"] {
            var m = -Double.infinity
            for i in gb.indices {
                m = max(m, min(1.2, max(0.0, gb[i])))
                gb[i] = m
            }
            lanes["gain_b"] = gb
        }
        for k in ["eq_a_low", "eq_a_mid", "eq_a_high", "eq_b_low", "eq_b_mid", "eq_b_high"] {
            if let v = lanes[k] { lanes[k] = v.map { min(1.3, max(0.0, $0)) } }
        }
        for k in ["filter_a_knob", "filter_b_knob"] {
            if let v = lanes[k] { lanes[k] = v.map { min(1.0, max(-1.0, $0)) } }
        }
        for k in ["fx_a_wet", "fx_b_wet"] {
            if let v = lanes[k] { lanes[k] = v.map { min(1.0, max(0.0, $0)) } }
        }
    }

    public static func compile(_ d: TransitionDecision, options: PlanOptions) -> CompiledTransition {
        let tpl = templates[d.style] ?? templates[.crossfade]!
        let length = d.window.beats
        let swap: Int
        if d.mashup, let ms = d.mashupSwapBeat, ms > 0 && ms < length {
            swap = ms
        } else if d.facts.deliversDropB && d.facts.swapBeat > 0 && d.facts.swapBeat < length {
            swap = d.facts.swapBeat
        } else if let ws = d.window.swapBeat, ws > 0 && ws < length, (tpl.swapRule == .half || tpl.swapRule == .drop) {
            swap = ws
        } else {
            swap = min(length - 1, max(1, length / 2))
        }

        let stems = tpl.stems.resolve(d, options: options)
        let isMashup = stems.mode == .vocalMashupA
        let curves: AutomationCurves
        let refineLanes: Set<String>

        if isMashup {
            curves = .stemMashupTemplate(points: nPoints)
            refineLanes = []
        } else {
            let beats = (0..<nPoints).map { Double($0) * Double(length) / Double(max(1, nPoints - 1)) }
            let u = beats.map { $0 / Double(max(1, length)) }
            var lanes: [String: [Double]] = [:]
            for name in curveNames {
                lanes[name] = [Double](repeating: neutral[name] ?? 0.0, count: nPoints)
            }
            lanes["gain_a"] = u.map { cos(0.5 * Double.pi * $0) }
            lanes["gain_b"] = u.map { sin(0.5 * Double.pi * $0) }
            for sl in tpl.lanes {
                let keys = sl.keys.map { k -> (Double, Double) in
                    let base: Double = k.anchor == .start ? 0.0 : (k.anchor == .swap ? Double(swap) : Double(length))
                    return (min(Double(length), max(0.0, base + k.offset)), k.value)
                }.sorted { $0.0 < $1.0 }
                lanes[sl.lane] = raisedCosineThrough(keys, grid: beats)
            }
            clampLanes(&lanes)
            curves = try! AutomationCurves(
                u: u,
                gainA: lanes["gain_a"]!, gainB: lanes["gain_b"]!,
                eqALow: lanes["eq_a_low"]!, eqAMid: lanes["eq_a_mid"]!, eqAHigh: lanes["eq_a_high"]!,
                eqBLow: lanes["eq_b_low"]!, eqBMid: lanes["eq_b_mid"]!, eqBHigh: lanes["eq_b_high"]!,
                filterAKnob: lanes["filter_a_knob"]!, filterBKnob: lanes["filter_b_knob"]!,
                fxAWet: lanes["fx_a_wet"]!, fxBWet: lanes["fx_b_wet"]!
            )
            refineLanes = tpl.refineLanes
        }

        let fxOut = isMashup ? nil : tpl.fxOut?.build(length: length, swap: swap, options: options)
        let fxIn = isMashup ? nil : tpl.fxIn?.build(length: length, swap: swap, options: options)
        let ramp: RampCurve = (tpl.rampCurve == .constant || d.facts.stretchCost <= 1e-4) ? .constant : tpl.rampCurve
        let ruleIdx = Double(TransitionStyle.allCases.firstIndex(of: d.rule.style) ?? 0)
        let metrics: [String: Double] = [
            "camelot_compat": (d.camelotScore * 10000).rounded() / 10000,
            "vocal_overlap": (d.window.vocalOverlap * 10000).rounded() / 10000,
            "harmonic_clash": (d.window.harmonicClash * 10000).rounded() / 10000,
            "tiv_similarity": (d.facts.tiv * 10000).rounded() / 10000,
            "style_from_model": d.origin == .learned ? 1.0 : 0.0,
            "phrase_level": Double(d.facts.phraseLevel),
            "vocal_clash_beats": Double(d.facts.vocalClashBeats),
            "rule_style_v2": ruleIdx,
            "swap_from_drop": (d.facts.deliversDropB && swap == d.facts.swapBeat) ? 1.0 : 0.0,
        ]
        let spec = (try? TransitionSpec(
            fromID: d.ids.0, toID: d.ids.1, style: d.style, beats: length,
            tempoRamp: ramp, useStems: stems.useStems, stemMode: stems.mode,
            fxOut: fxOut, fxIn: fxIn,
            loopA: (!isMashup && tpl.loops.useLoopA && options.allowLoops) ? d.loopA : nil,
            loopB: (!isMashup && tpl.loops.useLoopB && options.allowLoops) ? d.loopB : nil,
            curves: curves, metrics: metrics, swapBeat: swap
        ))!
        let note = "\(d.ids.0) -> \(d.ids.1) [\(d.style.rawValue), regra=\(d.rule.ruleID), origem=\(d.origin.rawValue)]: \(d.rule.reason)"
        return CompiledTransition(spec: spec, refineLanes: refineLanes, notes: [note])
    }
}
