import Foundation

/// Pilha genérica imutável de desfazer/refazer para planos AutoMix.
public struct UndoStack<Value: Sendable>: Sendable {
    private var past: [Value] = []
    private var future: [Value] = []
    public let maxDepth: Int

    public init(maxDepth: Int = 50) {
        self.maxDepth = max(1, maxDepth)
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }
    public var undoCount: Int { past.count }
    public var redoCount: Int { future.count }

    public mutating func record(previous: Value) {
        past.append(previous)
        if past.count > maxDepth { past.removeFirst() }
        future.removeAll()
    }

    public mutating func undo(current: Value) -> Value? {
        guard let prev = past.popLast() else { return nil }
        future.append(current)
        return prev
    }

    public mutating func redo(current: Value) -> Value? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }

    /// Algum passo, para trás ou para a frente, atende à condição?
    public func contains(where condition: (Value) -> Bool) -> Bool {
        past.contains(where: condition) || future.contains(where: condition)
    }

    public mutating func clear() {
        past.removeAll()
        future.removeAll()
    }
}

/// Serviços puros de edição incremental de faixas, transições e ordem no `MixPlan` (`v2`).
public enum MixPlanEditor {
    public static func inferSwapBeat(curves: AutomationCurves?, beats: Int) -> Int? {
        guard let c = curves, beats >= 2 else { return nil }
        let n = min(c.u.count, c.eqALow.count, c.eqBLow.count)
        guard n >= 2 else { return nil }
        let diff = (0..<n).map { c.eqALow[$0] - c.eqBLow[$0] }
        guard let maxD = diff.max(), let minD = diff.min(), maxD >= 0.25, minD <= -0.25 else { return nil }
        for i in 0..<(n - 1) {
            let d0 = diff[i], d1 = diff[i + 1]
            if d0 > 0.0 && d1 <= 0.0 {
                let frac = d0 / max(1e-9, d0 - d1)
                let uCross = c.u[i] + frac * (c.u[i + 1] - c.u[i])
                let sb = Int((uCross * Double(beats)).rounded())
                if sb > 0 && sb < beats { return sb }
            }
        }
        return nil
    }

    public static func checkNonNegativeSolos(tracks: [TrackEntry], transitions: [TransitionSpec]) throws {
        for (i, tk) in tracks.enumerated() {
            let bIn = i > 0 ? transitions[i - 1].beats : 0
            let bOut = i < tracks.count - 1 ? transitions[i].beats : 0
            if tk.cueIn + bIn > tk.cueOut - bOut {
                let missing = (tk.cueIn + bIn) - (tk.cueOut - bOut)
                throw AutoMixPlanError.invalidEdit("A música \(tk.id) não tem tempo sozinha entre as transições (faltam \(missing) batidas).")
            }
        }
    }

    private static func clampFX(_ fx: EffectSpec?, beats: Int, isIn: Bool) -> EffectSpec? {
        guard let fx else { return nil }
        if fx.atBeat + fx.durationBeats <= Double(beats) + 1e-6 { return fx }
        let dur = min(fx.durationBeats, Double(max(2, beats / 2)))
        let atB = isIn ? 0.0 : max(0.0, Double(beats) - dur)
        return try? EffectSpec(kind: fx.kind, atBeat: atB, durationBeats: dur, params: fx.params)
    }

    public static func editTrack(
        _ plan: MixPlan,
        index: Int,
        cueIn: Int? = nil,
        cueOut: Int? = nil,
        pitchShiftSemitones: Int? = nil,
        gainDB: Double? = nil,
        fx: [EffectSpec]? = nil,
        loops: [LoopSpec]? = nil,
        cuts: [BeatCut]? = nil
    ) throws -> MixPlan {
        guard index >= 0 && index < plan.tracks.count else {
            throw AutoMixPlanError.invalidEdit("índice de faixa inválido: \(index)")
        }
        let old = plan.tracks[index]
        let newCueIn = cueIn ?? old.cueIn
        let newCueOut = cueOut ?? old.cueOut
        guard newCueOut > newCueIn else {
            throw AutoMixPlanError.invalidEdit("cue_out (\(newCueOut)) precisa ser maior que cue_in (\(newCueIn)) em \(old.id)")
        }
        var newTransitions = plan.transitions
        let usable = newCueOut - newCueIn
        for tIdx in [index - 1, index] where tIdx >= 0 && tIdx < newTransitions.count {
            let tr = newTransitions[tIdx]
            if tr.beats > usable {
                let clamped = max(2, usable)
                let sb = (tr.swapBeat != nil && tr.swapBeat! > 0 && tr.swapBeat! < clamped) ? tr.swapBeat : inferSwapBeat(curves: tr.curves, beats: clamped)
                newTransitions[tIdx] = try TransitionSpec(
                    fromID: tr.fromID, toID: tr.toID, style: tr.style, beats: clamped,
                    tempoRamp: tr.tempoRamp, useStems: tr.useStems, stemMode: tr.stemMode,
                    fxOut: clampFX(tr.fxOut, beats: clamped, isIn: false),
                    fxIn: clampFX(tr.fxIn, beats: clamped, isIn: true),
                    loopA: tr.loopA, loopB: tr.loopB, curves: tr.curves, metrics: tr.metrics, swapBeat: sb
                )
            }
        }
        let trInB = index > 0 ? newTransitions[index - 1].beats : 0
        let trOutB = index < plan.tracks.count - 1 ? newTransitions[index].beats : 0
        let soloLo = newCueIn + trInB, soloHi = newCueOut - trOutB
        let newCuts = (cuts ?? old.cuts.filter { $0.startBeat >= soloLo && $0.endBeat <= soloHi }).sorted { $0.startBeat < $1.startBeat }

        let updated = try TrackEntry(
            id: old.id, file: old.file, bpm: old.bpm, key: old.key, lufs: old.lufs,
            cueIn: newCueIn, cueOut: newCueOut, analysis: old.analysis,
            pitchShiftSemitones: pitchShiftSemitones ?? old.pitchShiftSemitones,
            gainDB: gainDB ?? old.gainDB,
            fx: fx ?? old.fx, loops: loops ?? old.loops, cuts: newCuts
        )
        var newTracks = plan.tracks
        newTracks[index] = updated
        let candidate = MixPlan(tracks: newTracks, transitions: newTransitions, master: plan.master, notes: plan.notes, layers: plan.layers).ajustandoCamadas()
        try candidate.validate()
        try checkNonNegativeSolos(tracks: candidate.tracks, transitions: candidate.transitions)
        return candidate
    }

    /// O DJ compara estilos na mesma janela que a edição vai recompilar.
    static func measureTransition(_ ea: TrackEntry, _ eb: TrackEntry, _ fa: TrackFacts, _ fb: TrackFacts,
                                  beats: Int, options: PlanOptions) -> (WindowDecision, RuleFacts) {
        let meas = AutoMixWindows.measureWindow(fa, fb, cueOutA: ea.cueOut, cueInB: eb.cueIn, length: beats, pitchA: ea.pitchShiftSemitones, pitchB: eb.pitchShiftSemitones)
        let drops = fb.drops.map { $0 - eb.cueIn }.filter { $0 >= 4 && $0 <= beats - 4 }
        let swap = drops.first ?? max(1, beats / 2)
        let win = WindowDecision(cueOutA: ea.cueOut, cueInB: eb.cueIn, beats: beats, archetype: meas.archetype, vocalOverlap: meas.vocalOverlap, harmonicClash: meas.harmonicClash, tivSimilarity: meas.tiv, energyJump: meas.energyJump, score: 0, swapBeat: swap)
        let rf = StyleRules.ruleFacts(fa, fb, win, options: options, pitchA: ea.pitchShiftSemitones, pitchB: eb.pitchShiftSemitones, stemsNeural: options.useStems)
        return (win, rf)
    }

    public static func editTransition(
        _ plan: MixPlan,
        index: Int,
        request: DressRequest,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        factsCache: FactsCache = FactsCache()
    ) throws -> MixPlan {
        guard index >= 0 && index < plan.transitions.count else {
            throw AutoMixPlanError.invalidEdit("índice de transição inválido: \(index)")
        }
        let old = plan.transitions[index]
        let ea = plan.tracks[index]
        let eb = plan.tracks[index + 1]
        let style = request.style ?? old.style
        let beats = request.beats ?? old.beats
        guard beats >= 2 else { throw AutoMixPlanError.invalidEdit("transição precisa de pelo menos 2 batidas") }
        let styleChanged = request.style != nil && request.style != old.style

        var useStems = request.useStems ?? old.useStems
        var stemMode = request.stemMode ?? old.stemMode
        if let reqMode = request.stemMode, reqMode != .none, request.useStems == nil { useStems = true }
        if !useStems { stemMode = .none }
        // o mashup tem curvas próprias (a base de B inteira desde o começo): com as do estilo, a base entraria muda e só a voz de A tocaria
        let ehMashup = stemMode == .vocalMashupA
        let refeita = styleChanged || ehMashup != (old.useStems && old.stemMode == .vocalMashupA) || (ehMashup && request.stemMode != nil)

        let opts = PlanOptions(
            energyArc: plan.master.energyArc, mixMode: plan.master.mixMode,
            creativity: plan.master.creativity, targetLUFS: plan.master.targetLUFS,
            truePeakDB: plan.master.truePeakDB, sampleRate: plan.master.sampleRate,
            useStems: useStems
        )

        var compiled: TransitionSpec? = nil
        if let aa = analyses[ea.id] ?? analyses[ea.file],
           let ab = analyses[eb.id] ?? analyses[eb.file] {
            let fa = factsCache.get(aa), fb = factsCache.get(ab)
            let (win, rf) = measureTransition(ea, eb, fa, fb, beats: beats, options: opts)
            let ka = (try? MusicalKey.parse(ea.key))?.transposed(by: ea.pitchShiftSemitones)
            let kb = (try? MusicalKey.parse(eb.key))?.transposed(by: eb.pitchShiftSemitones)
            let cam = (ka != nil && kb != nil) ? harmonicCompatibility(ka!, kb!, allowPitchShift: false).score : 1.0
            let dec = TransitionDecision(ids: (ea.id, eb.id), window: win, facts: rf, style: style, rule: StyleRules.ruleStyle(rf, options: opts), origin: .directive, mashup: stemMode == .vocalMashupA, pitchA: ea.pitchShiftSemitones, pitchB: eb.pitchShiftSemitones, camelotScore: cam, loopA: nil, loopB: nil, mashupSwapBeat: nil)
            compiled = TransitionGrammar.compile(dec, options: opts).spec
        }

        let curves: AutomationCurves
        if let explicit = request.curves {
            curves = explicit
        } else if request.template == "equal_power" {
            curves = .equalPower(points: TransitionGrammar.nPoints)
        } else if request.template == "bass_swap" {
            curves = .bassSwapTemplate(points: TransitionGrammar.nPoints)
        } else if ehMashup, refeita {
            curves = .stemMashupTemplate(points: TransitionGrammar.nPoints)
        } else if refeita, let c = compiled?.curves {
            curves = c
        } else if refeita, !styleChanged {
            curves = .equalPower(points: TransitionGrammar.nPoints)
        } else {
            curves = old.curves ?? compiled?.curves ?? .equalPower(points: TransitionGrammar.nPoints)
        }

        let novo = ehMashup ? nil : compiled
        let fxOut = request.clear.contains("fx_out") ? nil : (request.fxOut ?? (refeita ? novo?.fxOut : clampFX(old.fxOut, beats: beats, isIn: false)))
        let fxIn = request.clear.contains("fx_in") ? nil : (request.fxIn ?? (refeita ? novo?.fxIn : clampFX(old.fxIn, beats: beats, isIn: true)))
        let loopA = request.clear.contains("loop_a") ? nil : (request.loopA ?? (refeita ? novo?.loopA : old.loopA))
        let loopB = request.clear.contains("loop_b") ? nil : (request.loopB ?? (refeita ? novo?.loopB : old.loopB))
        let swapBeat = inferSwapBeat(curves: curves, beats: beats) ?? old.swapBeat.flatMap { $0 > 0 && $0 < beats ? $0 : nil }

        let updated = try TransitionSpec(
            fromID: old.fromID, toID: old.toID, style: style, beats: beats,
            tempoRamp: request.tempoRamp ?? (styleChanged ? (compiled?.tempoRamp ?? old.tempoRamp) : old.tempoRamp),
            useStems: useStems, stemMode: stemMode,
            fxOut: fxOut, fxIn: fxIn, loopA: loopA, loopB: loopB,
            curves: curves, metrics: styleChanged ? (compiled?.metrics ?? old.metrics) : old.metrics,
            swapBeat: swapBeat
        )
        var newTransitions = plan.transitions
        newTransitions[index] = updated
        let candidate = MixPlan(tracks: plan.tracks, transitions: newTransitions, master: plan.master, notes: plan.notes, layers: plan.layers).ajustandoCamadas()
        try candidate.validate()
        try checkNonNegativeSolos(tracks: candidate.tracks, transitions: candidate.transitions)
        return candidate
    }

    public static func reorderTracks(_ plan: MixPlan, newOrder: [Int]) throws -> MixPlan {
        let n = plan.tracks.count
        guard newOrder.count == n && Set(newOrder) == Set(0..<n) else {
            throw AutoMixPlanError.invalidOrder("nova ordem deve conter todos os índices 0..<\(n) sem repetição")
        }
        var newTracks = newOrder.map { plan.tracks[$0] }
        var newTransitions: [TransitionSpec] = []
        for i in 0..<max(0, n - 1) {
            let a = newTracks[i], b = newTracks[i + 1]
            if let existing = plan.transitions.first(where: { $0.fromID == a.id && $0.toID == b.id }) {
                newTransitions.append(existing)
            } else {
                let beats = min(16, max(4, min(a.cueOut - a.cueIn, b.cueOut - b.cueIn) / 2))
                newTransitions.append(try TransitionSpec(
                    fromID: a.id, toID: b.id, style: .bassSwap, beats: beats,
                    tempoRamp: .sCurve, curves: .bassSwapTemplate(points: TransitionGrammar.nPoints),
                    swapBeat: max(1, beats / 2)
                ))
            }
        }
        for i in 0..<n {
            let tk = newTracks[i]
            let bIn = i > 0 ? newTransitions[i - 1].beats : 0
            let bOut = i < n - 1 ? newTransitions[i].beats : 0
            let kept = tk.cuts.filter { $0.startBeat >= tk.cueIn + bIn && $0.endBeat <= tk.cueOut - bOut }
            if kept != tk.cuts {
                newTracks[i] = try TrackEntry(
                    id: tk.id, file: tk.file, bpm: tk.bpm, key: tk.key, lufs: tk.lufs,
                    cueIn: tk.cueIn, cueOut: tk.cueOut, analysis: tk.analysis,
                    pitchShiftSemitones: tk.pitchShiftSemitones, gainDB: tk.gainDB,
                    fx: tk.fx, loops: tk.loops, cuts: kept
                )
            }
        }
        let candidate = MixPlan(tracks: newTracks, transitions: newTransitions, master: plan.master, notes: plan.notes,
                                layers: layers(of: plan, following: newTransitions)).ajustandoCamadas()
        try candidate.validate()
        return candidate
    }

    /// A camada segue o par de faixas dela; se o par se desfez, sai.
    private static func layers(of plan: MixPlan, following newTransitions: [TransitionSpec]) -> [LoopLayer] {
        plan.layers.compactMap { l in
            guard plan.transitions.indices.contains(l.transition) else { return nil }
            let par = plan.transitions[l.transition]
            guard let i = newTransitions.firstIndex(where: { $0.fromID == par.fromID && $0.toID == par.toID }) else { return nil }
            var nova = l
            nova.transition = i
            return nova
        }
    }

    /// Tira faixas do plano sem remontar o resto: cues, efeitos e transições das que ficam não mudam. Cada par novo de vizinhas ganha uma
    /// transição com a menor das duas durações que ele substitui (os solos nunca encolhem), no estilo que as regras escolhem quando há a análise
    /// das duas e em bass swap sem ela. `nil` se não sobra nenhuma faixa.
    public static func removeTracks(_ plan: MixPlan, at indices: Set<Int>, analyses: [String: AutoMixTrackAnalysis] = [:]) throws -> MixPlan? {
        guard indices.allSatisfy(plan.tracks.indices.contains) else {
            throw AutoMixPlanError.invalidEdit("índice de faixa inválido: \(indices.sorted())")
        }
        let kept = plan.tracks.indices.filter { !indices.contains($0) }
        guard !kept.isEmpty else { return nil }
        var newTransitions: [TransitionSpec] = []
        var joined: [Int] = []
        for (a, b) in zip(kept, kept.dropFirst()) {
            if b == a + 1 {
                newTransitions.append(plan.transitions[a])
            } else {
                joined.append(newTransitions.count)
                let beats = min(plan.transitions[a].beats, plan.transitions[b - 1].beats)
                newTransitions.append(try TransitionSpec(
                    fromID: plan.tracks[a].id, toID: plan.tracks[b].id, style: .bassSwap, beats: beats,
                    tempoRamp: .sCurve, curves: .bassSwapTemplate(points: TransitionGrammar.nPoints),
                    swapBeat: max(1, beats / 2)
                ))
            }
        }
        var candidate = MixPlan(tracks: kept.map { plan.tracks[$0] }, transitions: newTransitions, master: plan.master, notes: plan.notes,
                                layers: layers(of: plan, following: newTransitions)).ajustandoCamadas()
        try candidate.validate()

        let facts = FactsCache()
        let options = PlanOptions(
            energyArc: plan.master.energyArc, mixMode: plan.master.mixMode,
            creativity: plan.master.creativity, targetLUFS: plan.master.targetLUFS,
            truePeakDB: plan.master.truePeakDB, sampleRate: plan.master.sampleRate,
            useStems: false
        )
        for i in joined {
            let a = candidate.tracks[i], b = candidate.tracks[i + 1]
            guard let aa = analyses[a.id] ?? analyses[a.file], let ab = analyses[b.id] ?? analyses[b.file] else { continue }
            let (_, rf) = measureTransition(a, b, facts.get(aa), facts.get(ab), beats: candidate.transitions[i].beats, options: options)
            let style = StyleRules.ruleStyle(rf, options: options).style
            // se o estilo das regras não couber na janela, fica o bass swap
            if let dressed = try? editTransition(candidate, index: i, request: DressRequest(style: style), analyses: analyses, factsCache: facts) {
                candidate = dressed
            }
        }
        return candidate
    }
}
