import Foundation

public struct StyleRule: Sendable {
    public let ruleID: String
    public let applies: @Sendable (RuleFacts, PlanOptions) -> Bool
    public let pick: @Sendable (RuleFacts, PlanOptions) -> TransitionStyle
    public let reason: String
}

/// Regras de estilo do motor `v2`, admissibilidade, variedade anti-repetição e programação de solos.
public enum StyleRules {
    public static let stretchFar = stretchCostCut
    public static let stretchWide = stretchCostShort
    public static let drumsMin = 0.25
    public static let liftLU = 3.0

    public static let rules: [StyleRule] = [
        StyleRule(
            ruleID: "tempo_far",
            applies: { f, _ in f.stretchCost > stretchFar },
            pick: { f, o in
                if o.creativity != .subtle && f.loudnessJumpLU >= liftLU { return .backspinCut }
                return f.loudnessJumpLU <= -liftLU ? .vinylBrakeCut : .echoOut
            },
            reason: "andamentos longe demais para misturar: corte curto"
        ),
        StyleRule(
            ruleID: "tempo_wide",
            applies: { f, _ in f.stretchCost > stretchWide },
            pick: { f, _ in f.vocalAExit >= AutoMixWindows.vocalActive ? .echoOut : .filterSweep },
            reason: "andamentos distantes: virada curta, sem blend longo"
        ),
        StyleRule(
            ruleID: "drop_delivery",
            applies: { f, _ in f.deliversDropB },
            pick: { f, o in
                if o.creativity == .festival || (o.creativity == .club && f.loudnessJumpLU >= liftLU) {
                    return .riserDropSwap
                }
                return .dropSwap
            },
            reason: "o drop de B cai no ponto de troca"
        ),
        StyleRule(
            ruleID: "mashup",
            applies: { f, o in f.mashupOK && o.allowMashups && o.creativity != .subtle },
            pick: { _, _ in .stemVocalBridge },
            reason: "a voz de A cabe sobre o instrumental de B"
        ),
        StyleRule(
            ruleID: "vocal_clash",
            applies: { f, _ in f.vocalClashBeats > AutoMixWindows.vocalClashMaxBeats },
            pick: { f, o in
                if f.stemsNeural { return .stemVocalBridge }
                return (f.hasLoopOut && o.allowLoops) ? .loopOutBlend : .echoOut
            },
            reason: "as vozes se cruzariam por mais de 2 compassos"
        ),
        StyleRule(
            ruleID: "no_drums",
            applies: { f, _ in min(f.drumsA, f.drumsB) < drumsMin },
            pick: { _, o in o.creativity == .subtle ? .crossfade : .filterSweep },
            reason: "um dos lados não tem bateria para trocar graves"
        ),
        StyleRule(
            ruleID: "long_blend",
            applies: { f, o in f.beats >= 32 && f.tiv >= 0.70 && o.creativity != .festival },
            pick: { _, _ in .eqBlend },
            reason: "frase longa e harmonia batida a batida compatível"
        ),
        StyleRule(
            ruleID: "default",
            applies: { _, _ in true },
            pick: { _, _ in .bassSwap },
            reason: "troca de graves na frase (padrão em música eletrônica com beatmatch)"
        ),
    ]

    public static let alternatives: [TransitionStyle: [TransitionStyle]] = [
        .bassSwap: [.eqBlend, .filterSweep, .loopOutBlend, .echoOut],
        .eqBlend: [.bassSwap, .filterSweep, .loopOutBlend],
        .filterSweep: [.bassSwap, .echoOut, .eqBlend, .crossfade],
        .echoOut: [.filterSweep, .bassSwap, .vinylBrakeCut],
        .stemVocalBridge: [.loopOutBlend, .echoOut, .filterSweep],
        .dropSwap: [.riserDropSwap, .bassSwap],
        .riserDropSwap: [.dropSwap, .bassSwap],
        .vinylBrakeCut: [.backspinCut, .echoOut],
        .backspinCut: [.vinylBrakeCut, .echoOut],
        .loopOutBlend: [.bassSwap, .eqBlend, .filterSweep],
        .crossfade: [.filterSweep, .eqBlend, .echoOut],
    ]

    public static func ruleFacts(
        _ fa: TrackFacts,
        _ fb: TrackFacts,
        _ w: WindowDecision,
        options: PlanOptions,
        bpmA: Double? = nil,
        bpmB: Double? = nil,
        pitchA: Int = 0,
        pitchB: Int = 0,
        stemsNeural: Bool = false,
        mashupOK: Bool = false
    ) -> RuleFacts {
        let ba = bpmA ?? fa.analysis.bpm
        let bb = bpmB ?? fb.analysis.bpm
        let scale = tempoScaleFor(bpmA: ba, bpmB: bb)
        let stretch = transitionStretchCost(bpmA: ba, bpmB: bb * scale)
        let a0 = w.cueOutA - w.beats, a1 = w.cueOutA
        let b0 = w.cueInB, b1 = w.cueInB + w.beats
        let swap = (w.swapBeat != nil && w.swapBeat! > 0 && w.swapBeat! < w.beats) ? w.swapBeat! : max(1, w.beats / 2)
        let deliversDrop = fb.drops.contains(w.cueInB + swap)
        let drumsA = meanRange(fa.cumDrums, start: a0, end: a1)
        let drumsB = meanRange(fb.cumDrums, start: b0, end: b1)
        let exitSpan = min(w.beats, max(fa.beatsPerBar, 16))
        let vocalAExit = meanRange(fa.cumVocal, start: a1 - exitSpan, end: a1)

        let idxA = clampedIndices(n: max(1, fa.nBeats), start: a0, length: max(0, w.beats))
        let idxB = clampedIndices(n: max(1, fb.nBeats), start: b0, length: max(0, w.beats))
        var clashBeats = 0
        if fa.nBeats > 0 && fb.nBeats > 0 {
            for j in 0..<min(idxA.count, idxB.count) {
                if fa.vocal[idxA[j]] >= AutoMixWindows.vocalActive && fb.vocal[idxB[j]] >= AutoMixWindows.vocalActive {
                    clashBeats += 1
                }
            }
        }
        let tiv = (fa.nBeats > 0 && fb.nBeats > 0)
            ? fastTIVAndTonnetz(fa, fb, indicesA: idxA, indicesB: idxB, pitchA: pitchA, pitchB: pitchB).tiv
            : w.tivSimilarity
        let luJump = localLURange(fb, start: b0, end: b1) - localLURange(fa, start: a0, end: a1)
        let lpOut = options.allowLoops ? findBestLoopOut(track: fa.analysis, cueOut: w.cueOutA, transitionBeats: w.beats, creativity: options.creativity) : nil
        let lpIn = options.allowLoops ? findBestLoopIn(track: fb.analysis, cueIn: w.cueInB, transitionBeats: w.beats, creativity: options.creativity) : nil

        return RuleFacts(
            beats: w.beats, swapBeat: swap, stretchCost: stretch, tempoScale: scale,
            archetype: w.archetype, deliversDropB: deliversDrop, drumsA: drumsA, drumsB: drumsB,
            vocalAExit: vocalAExit, vocalClashBeats: clashBeats, loudnessJumpLU: luJump,
            tiv: tiv, phraseLevel: w.phraseLevel, hasLoopOut: lpOut != nil, hasLoopIn: lpIn != nil,
            stemsNeural: stemsNeural, mashupOK: mashupOK
        )
    }

    public static func admissible(_ style: TransitionStyle, facts f: RuleFacts, options: PlanOptions) -> Bool {
        guard let tpl = TransitionGrammar.templates[style] else { return false }
        if f.beats < tpl.minBeats { return false }
        for need in tpl.needs {
            if need == "drums_both" && min(f.drumsA, f.drumsB) < drumsMin { return false }
            if need == "loop_out" && !(f.hasLoopOut && options.allowLoops) { return false }
            if need == "stems_neural" && !(f.stemsNeural && options.useStems) { return false }
        }
        return true
    }

    public static func ruleStyle(_ f: RuleFacts, options: PlanOptions) -> StyleDecision {
        let rule = rules.first { $0.applies(f, options) } ?? rules.last!
        let chosen = rule.pick(f, options)
        if !admissible(chosen, facts: f, options: options) {
            let fallback = (alternatives[chosen] ?? []).first { admissible($0, facts: f, options: options) } ?? .crossfade
            return StyleDecision(style: fallback, ruleID: rule.ruleID, reason: rule.reason)
        }
        return StyleDecision(style: chosen, ruleID: rule.ruleID, reason: rule.reason)
    }

    static let historyLength = 8

    /// Menos recente primeiro. Empates mantêm a ordem musical da tabela de alternativas.
    static func variations(for style: TransitionStyle, facts f: RuleFacts, camelotScore: Double, options: PlanOptions,
                           recent: [TransitionStyle], next: TransitionStyle?, hasLoop: Bool) -> [TransitionStyle] {
        guard f.vocalClashBeats <= AutoMixWindows.vocalClashMaxBeats, style != .stemVocalBridge else { return [] }
        let candidates = (alternatives[style] ?? []).filter { candidate in
            guard admissible(candidate, facts: f, options: options) else { return false }
            let isCut = [TransitionStyle.vinylBrakeCut, .backspinCut, .echoOut].contains(candidate)
            if camelotScore < HarmonicMatch.minimumBlendScore && !isCut { return false }
            if candidate == .loopOutBlend && !hasLoop { return false }
            if !f.deliversDropB && (candidate == .dropSwap || candidate == .riserDropSwap) { return false }
            if f.stretchCost > stretchFar { return isCut }
            if f.stretchCost > stretchWide { return [.filterSweep, .echoOut].contains(candidate) }
            if f.deliversDropB && (style == .dropSwap || style == .riserDropSwap) {
                return candidate == .dropSwap || candidate == .riserDropSwap
            }
            return candidate != .eqBlend || f.tiv >= 0.70
        }
        func rank(_ candidate: TransitionStyle) -> Int {
            if candidate == next { return recent.count }
            return recent.lastIndex(of: candidate) ?? -1
        }
        return candidates.sorted { rank($0) < rank($1) }
    }

    public static func enforceVariety(_ decisions: [TransitionDecision], options: PlanOptions) -> [TransitionDecision] {
        var out = decisions
        if options.creativity == .subtle || out.count < 3 { return out }
        for i in 2..<out.count {
            let d = out[i]
            guard d.origin == .rule, !d.mashup, d.style == out[i - 1].style, d.style == out[i - 2].style else { continue }
            let recent = out[..<i].suffix(historyLength).map(\.style)
            let next = i + 1 < out.count ? out[i + 1].style : nil
            if let alt = variations(for: d.style, facts: d.facts, camelotScore: d.camelotScore, options: options, recent: recent,
                                    next: next, hasLoop: d.loopA != nil).first {
                out[i] = d.replacing(style: alt, origin: .variety)
            }
        }
        return out
    }

    public static func decideStyle(
        ids: (String, String),
        fa: TrackFacts,
        fb: TrackFacts,
        window w: WindowDecision,
        facts: RuleFacts,
        options: PlanOptions,
        choice: TransitionChoice? = nil,
        camelotScore: Double = 1.0,
        pitchA: Int = 0,
        pitchB: Int = 0,
        mashup: Bool = false,
        mashupSwapBeat: Int? = nil,
        loopA: LoopSpec? = nil,
        loopB: LoopSpec? = nil
    ) -> TransitionDecision {
        let rDec = ruleStyle(facts, options: options)
        var chosen = rDec.style
        var origin: StyleOrigin = .rule

        if let cStyle = choice?.style {
            chosen = cStyle
            origin = .directive
        }
        if mashup { chosen = .stemVocalBridge }
        return TransitionDecision(
            ids: ids, window: w, facts: facts, style: chosen, rule: rDec, origin: origin,
            mashup: mashup, pitchA: pitchA, pitchB: pitchB, camelotScore: camelotScore,
            loopA: loopA, loopB: loopB, mashupSwapBeat: mashupSwapBeat
        )
    }

    // MARK: - Programação de solos (cortes internos, FX e loops por seção)

    private static func inCut(_ at: Double, _ end: Double, _ cuts: [BeatCut]) -> Bool {
        cuts.contains { !(end <= Double($0.startBeat) || at >= Double($0.endBeat)) }
    }

    private static func overlapsFX(_ at: Double, _ end: Double, _ fx: [EffectSpec]) -> Bool {
        fx.contains { !(end <= $0.atBeat || at >= $0.atBeat + $0.durationBeats) }
    }

    private static func selectCuts(_ facts: TrackFacts, soloStart: Int, soloEnd: Int, mixMode: MixMode) -> [BeatCut] {
        if mixMode == .full || soloEnd - soloStart < 64 { return [] }
        let targetSolo = mixMode == .festival ? 64 : (mixMode == .quickMix ? 96 : 160)
        if soloEnd - soloStart <= targetSolo + 32 { return [] }
        let a = facts.analysis
        let bpb = facts.beatsPerBar
        var cuts: [BeatCut] = []
        for sec in a.sections where (sec.label == .verse || sec.label == .breakdown) && sec.beats >= 32 {
            let s0 = a.grid.snapToBar(Double(max(soloStart + 16, sec.startBeat + 16)), direction: .ceil)
            let s1 = a.grid.snapToBar(Double(min(soloEnd - 16, sec.endBeat - 8)), direction: .floor)
            if s1 - s0 < 16 || (s1 - s0) % bpb != 0 { continue }
            if facts.drops.contains(where: { $0 >= s0 - 8 && $0 <= s1 + 8 }) { continue }
            if let last = cuts.last, s0 < last.endBeat + 16 { continue }
            if let cut = try? BeatCut(startBeat: s0, endBeat: s1, reason: "pular trecho repetitivo") {
                cuts.append(cut)
                let skipped = cuts.reduce(0) { $0 + $1.skippedBeats }
                if (soloEnd - soloStart) - skipped <= targetSolo { break }
            }
        }
        return cuts
    }

    public static func programSolos(
        tracks: [TrackFacts],
        decisions: [TransitionDecision],
        cues: [(Int, Int)],
        options: PlanOptions
    ) -> [SoloProgram] {
        var programs: [SoloProgram] = []
        var prevKind: EffectKind? = nil
        for idx in tracks.indices {
            let facts = tracks[idx]
            let (cueIn, cueOut) = cues[idx]
            let trIn = idx > 0 ? decisions[idx - 1].window.beats : 0
            let trOut = idx < decisions.count ? decisions[idx].window.beats : 0
            let soloStart = cueIn + trIn
            let soloEnd = cueOut - trOut
            if soloEnd - soloStart < 16 || facts.nBeats == 0 {
                programs.append(SoloProgram())
                prevKind = nil
                continue
            }
            let cuts = options.allowCuts ? selectCuts(facts, soloStart: soloStart, soloEnd: soloEnd, mixMode: options.mixMode) : []
            var fxList: [EffectSpec] = []
            let bpbDaFaixa = max(1, facts.beatsPerBar)
            if options.addTrackFX {
                let soloDrops = facts.drops.filter { $0 >= soloStart + 4 && $0 <= soloEnd - 4 && !inCut(Double($0), Double($0 + 2), cuts) }
                // a subida da música só ganha um efeito se ela resolve num drop: o efeito acaba no drop, não onde a subida foi detectada
                let resolucoes = RegrasDeSom.resolucoes(facts).filter { $0 >= soloStart + 4 && $0 <= soloEnd - 4 }
                let subida = facts.analysis.risers.lazy.compactMap { riser -> (Int, Int)? in
                    guard riser.count >= 2, riser[0] >= soloStart + 4, !inCut(Double(riser[0]), Double(riser[1]), cuts),
                          let fim = RegrasDeSom.resolucao(perto: riser[1], em: resolucoes, compasso: bpbDaFaixa), fim > riser[0] else { return nil }
                    return (riser[0], fim)
                }.first
                if let (r0, r1) = subida {
                    let dur = max(2, min(4, r1 - r0))
                    let startB = max(soloStart + 2, r1 - dur)
                    let voc = meanRange(facts.cumVocal, start: startB, end: r1)
                    let drums = meanRange(facts.cumDrums, start: startB, end: r1)
                    let hi = min(facts.nBeats, r1)
                    let percSlice = hi > startB ? Array(facts.analysis.profile.percussiveRatio[startB..<hi]) : []
                    let perc = percSlice.isEmpty ? 0.0 : Double(percSlice.reduce(0, +)) / Double(percSlice.count)
                    let stutterSafe = voc < 0.38 && drums >= 0.25
                    var cands: [EffectKind] = []
                    if options.creativity == .subtle {
                        cands = [.filterSweep]
                    } else {
                        if stutterSafe && perc >= 0.36 { cands.append(contentsOf: [.beatRepeat, .slipRoll]) }
                        cands.append(contentsOf: [.noiseRiser, .filterSweep])
                    }
                    let kind = cands.first { $0 != prevKind } ?? cands[0]
                    let spec: EffectSpec?
                    switch kind {
                    case .beatRepeat:
                        spec = try? EffectSpec(kind: .beatRepeat, atBeat: Double(startB), durationBeats: Double(dur), params: ["divisions": .array([.double(0.5), .double(0.25), .double(0.125)]), "hpf_start_hz": .double(160), "hpf_end_hz": .double(2400)])
                    case .slipRoll:
                        spec = try? EffectSpec(kind: .slipRoll, atBeat: Double(startB), durationBeats: Double(dur), params: ["loop_beats": .double(0.5), "hpf_start_hz": .double(140), "hpf_end_hz": .double(2000)])
                    case .noiseRiser:
                        let rd = Double(min(8, max(4, r1 - soloStart - 2)))
                        spec = try? EffectSpec(kind: .noiseRiser, atBeat: Double(max(soloStart + 2, r1 - Int(rd))), durationBeats: rd, params: ["mode": .string("up"), "start_hz": .double(260), "end_hz": .double(7800), "q": .double(2.4), "level": .double(0.24)])
                    default:
                        spec = try? EffectSpec(kind: .filterSweep, atBeat: Double(startB), durationBeats: Double(dur), params: ["mode": .string("hp"), "start_hz": .double(65), "end_hz": .double(2100), "q": .double(1.45)])
                    }
                    if let spec { fxList.append(spec) }
                    if options.creativity != .subtle, let nearDrop = soloDrops.min(by: { abs($0 - r1) < abs($1 - r1) }), abs(nearDrop - r1) <= 4 {
                        let bassAfter = facts.analysis.instrumentMean("bass", from: nearDrop, to: nearDrop + 4)
                        if bassAfter == nil || bassAfter! >= 0.22 {
                            if let sd = try? EffectSpec(kind: .subDrop, atBeat: Double(nearDrop), durationBeats: 2.0, params: ["start_hz": .double(90), "end_hz": .double(36), "level": .double(0.32), "decay_beats": .double(2.0)]) {
                                fxList.append(sd)
                            }
                        }
                    }
                }
                if options.creativity != .subtle {
                    for sec in facts.analysis.sections where sec.label == .breakdown && sec.beats >= 8 {
                        let b0 = max(soloStart + 4, sec.startBeat)
                        let b1 = min(soloEnd - 4, sec.endBeat)
                        if b1 - b0 < 8 || inCut(Double(b0), Double(b0 + 8), cuts) || overlapsFX(Double(b0), Double(b0 + 8), fxList) { continue }
                        let vocBD = meanRange(facts.cumVocal, start: b0, end: b0 + 8)
                        let cands: [EffectKind] = (options.creativity == .festival && vocBD < 0.42) ? [.transGate, .phaser] : [.phaser, .flanger]
                        let kind = cands.first { $0 != prevKind } ?? cands[0]
                        let params: [String: AutoMixParam]
                        switch kind {
                        case .transGate:
                            params = ["subdivision": .double(0.25), "duty": .double(0.45), "depth": .double(0.72), "pattern": .array([1, 0, 1, 1, 0, 1, 0, 1].map { .int($0) })]
                        case .flanger:
                            params = ["period_beats": .double(8.0), "depth": .double(0.55), "feedback": .double(0.35), "mix": .double(0.42)]
                        default:
                            params = ["period_beats": .double(8.0), "feedback": .double(0.42), "mix": .double(0.48)]
                        }
                        if let spec = try? EffectSpec(kind: kind, atBeat: Double(b0), durationBeats: 8.0, params: params) {
                            fxList.append(spec)
                            break
                        }
                    }
                }
            }
            var loops: [LoopSpec] = []
            if options.allowLoops && options.creativity != .subtle && soloEnd - soloStart >= 32 {
                for lc in facts.analysis.loopCandidates where lc.kind == .vocalHook && (lc.lengthBeats == 4 || lc.lengthBeats == 8) {
                    if lc.startBeat < soloStart + 4 || lc.startBeat + lc.lengthBeats > soloEnd - 8 { continue }
                    if inCut(Double(lc.startBeat), Double(lc.startBeat + lc.lengthBeats), cuts) { continue }
                    if let lp = try? LoopSpec(atBeat: Double(lc.startBeat), lengthBeats: Double(lc.lengthBeats), repeats: 2, mode: .repeat, role: .soloHook) {
                        loops.append(lp)
                        break
                    }
                }
            }
            prevKind = fxList.first?.kind
            programs.append(SoloProgram(cuts: cuts, fx: fxList, loops: loops))
        }
        return programs
    }
}
