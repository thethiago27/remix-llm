import Foundation

public enum AuditSeverity: String, Codable, Hashable, Sendable {
    case info
    case warning
    case critical
}

public struct AuditIssue: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String { "\(code):\(target):\(message.prefix(24))" }
    public let severity: AuditSeverity
    public let target: String
    public let code: String
    public let message: String
    public let suggestion: String
}

public struct TrackAudit: Codable, Equatable, Sendable {
    public let index: Int
    public let id: String
    public let name: String
    public let bpm: Double
    public let key: String
    public let effectiveKey: String
    public let soloBeats: Int
    public let cueInBarAligned: Bool
    public let cueOutBarAligned: Bool
    public let fxInSoloBounds: Bool
}

public struct TransitionAudit: Codable, Equatable, Sendable {
    public let index: Int
    public let fromID: String
    public let toID: String
    public let style: TransitionStyle
    public let beats: Int
    public let camelotScore: Double
    public let bpmCompat: Double
    public let maxBassOverlap: Double
    public let faderBacktrack: Double
    public let score: Double
}

public struct MixAudit: Codable, Equatable, Sendable {
    public let score: Double
    public let tracks: [TrackAudit]
    public let transitions: [TransitionAudit]
    public let issues: [AuditIssue]
    public let styleEntropy: Double

    public var criticalCount: Int { issues.filter { $0.severity == .critical }.count }
    public var warningCount: Int { issues.filter { $0.severity == .warning }.count }
    public var infoCount: Int { issues.filter { $0.severity == .info }.count }
}

/// Auditor determinístico de qualidade de `MixPlan` (equivalente nativo de `reviewer/audit.py`).
public enum MixAuditor {
    public static let soloForbiddenFX: Set<EffectKind> = [.vinylBrake, .backspin, .echoOut, .spiralEcho]
    public static let soloLayerableFX: Set<EffectKind> = [.noiseRiser, .subDrop]

    private static func shannonEntropyNorm(_ labels: [String]) -> Double {
        let n = labels.count
        guard n > 1 else { return 1.0 }
        var counts: [String: Int] = [:]
        for l in labels { counts[l, default: 0] += 1 }
        guard counts.count > 1 else { return 0.0 }
        let h = -counts.values.reduce(0.0) { acc, c in
            let p = Double(c) / Double(n)
            return acc + p * log2(p)
        }
        return min(1.0, max(0.0, h / log2(Double(n))))
    }

    private static func faderBacktrack(_ curves: AutomationCurves) -> Double {
        var bt = 0.0
        if curves.gainA.count > 1 {
            for i in 1..<curves.gainA.count { bt += max(0.0, curves.gainA[i] - curves.gainA[i - 1]) }
        }
        if curves.gainB.count > 1 {
            for i in 1..<curves.gainB.count { bt += max(0.0, curves.gainB[i - 1] - curves.gainB[i]) }
        }
        return bt
    }

    private static func filterBassAttenuation(_ knob: Double) -> Double {
        // Aproximação analítica do HPF (knob > 0) para checar choque de grave
        if knob <= 0.05 { return 1.0 }
        return max(0.05, 1.0 - min(1.0, knob * 1.15))
    }

    private static func countReversals(_ arr: [Double], eps: Double = 0.015) -> Int {
        guard arr.count >= 3 else { return 0 }
        var lastSign = 0
        var rev = 0
        for i in 1..<arr.count {
            let d = arr[i] - arr[i - 1]
            let s = d > eps ? 1 : (d < -eps ? -1 : 0)
            if s == 0 { continue }
            if lastSign != 0 && s != lastSign { rev += 1 }
            lastSign = s
        }
        return rev
    }

    public static func audit(plan: MixPlan, analyses: [String: AutoMixTrackAnalysis] = [:]) -> MixAudit {
        var issues: [AuditIssue] = []
        var trackAudits: [TrackAudit] = []
        var transitionAudits: [TransitionAudit] = []
        let nTracks = plan.tracks.count
        func nome(_ entry: TrackEntry) -> String { URL(fileURLWithPath: entry.file).deletingPathExtension().lastPathComponent }
        func bpm(_ x: Double) -> String { String(format: "%.1f", x) }
        // um aviso só para o set: refazer a análise é trabalho do usuário, não do modelo, e não desconta da nota
        let antigas = plan.tracks.filter { (analyses[$0.id] ?? analyses[$0.file]).map { $0.gridVersion != AutoMixTrackAnalysis.currentGridVersion } ?? false }
        if !antigas.isEmpty {
            issues.append(AuditIssue(severity: .info, target: "set", code: "ANALYSIS_OUTDATED",
                message: "\(antigas.count) de \(nTracks) faixas têm uma análise antiga, com a grade de batidas sem conferência contra o áudio.",
                suggestion: "Use Analisar na biblioteca do set e monte o set de novo."))
        }

        // 1. Auditoria por faixa
        for (idx, entry) in plan.tracks.enumerated() {
            let ana = analyses[entry.id] ?? analyses[entry.file]
            let trIn = idx > 0 ? plan.transitions[idx - 1].beats : 0
            let trOut = idx < nTracks - 1 ? plan.transitions[idx].beats : 0
            let soloStart = entry.cueIn + trIn
            let soloEnd = entry.cueOut - trOut
            let skipped = entry.cuts.reduce(0) { $0 + $1.skippedBeats }
            let loopExtra = entry.loops.reduce(0.0) { $0 + $1.extraBeats }
            let soloBeats = max(0, Int((Double(soloEnd - soloStart - skipped) + loopExtra).rounded()))
            let bpb = ana?.grid.beatsPerBar ?? 4
            let phase = ana?.grid.downbeatPhase ?? 0
            let totalBeats = ana?.grid.count ?? max(entry.cueOut + 4, 32)
            let cueInAligned = ((entry.cueIn - phase) % bpb + bpb) % bpb == 0
            let cueOutAligned = (((entry.cueOut - phase) % bpb + bpb) % bpb == 0) || (ana != nil && entry.cueOut >= totalBeats - 2)

            if !cueInAligned && idx > 0 {
                issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "CUE_IN_NOT_BAR_ALIGNED",
                    message: "cue_in=\(entry.cueIn) em \(entry.id) não está alinhado ao tempo 1 do compasso.",
                    suggestion: "Alinhe cue_in ao downbeat mais próximo (múltiplo de \(bpb) + \(phase))."))
            }
            if !cueOutAligned && idx < nTracks - 1 {
                issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "CUE_OUT_NOT_BAR_ALIGNED",
                    message: "cue_out=\(entry.cueOut) em \(entry.id) não está alinhado ao compasso.",
                    suggestion: "Alinhe cue_out ao fim de compasso mais próximo."))
            }
            if soloBeats < 12 && totalBeats >= 36 {
                issues.append(AuditIssue(severity: soloBeats >= 4 ? .warning : .critical, target: "track:\(entry.id)", code: "SOLO_TOO_SHORT",
                    message: "Faixa \(entry.id) tem apenas \(soloBeats) batidas de trecho solo.",
                    suggestion: "Amplie o intervalo útil (cue_in/cue_out) ou encurte transições adjacentes."))
            }
            if abs(entry.pitchShiftSemitones) > 1 {
                issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "PITCH_SHIFT_EXCESSIVE",
                    message: "Pitch-shift de \(entry.pitchShiftSemitones) semitons em \(entry.id) pode causar artefatos.",
                    suggestion: "Mantenha pitch_shift_semitones em -1, 0 ou +1."))
            }

            if let ana, ana.gridDisagreesWithAudio {
                issues.append(AuditIssue(severity: .critical, target: "track:\(entry.id)", code: "GRID_UNRELIABLE",
                    message: "A grade de \(nome(entry)) está a \(bpm(ana.bpm)) BPM, mas o áudio mede \(bpm(ana.gridCheck?.measuredBPM ?? 0)): as batidas não caem na música.",
                    suggestion: "Analise a faixa de novo. Até lá, deixe-a fora do set."))
            } else if let ana, !GradeNeural.andamentosConcordam(entry.bpm, ana.bpm) {
                issues.append(AuditIssue(severity: .critical, target: "track:\(entry.id)", code: "PLAN_GRID_CHANGED",
                    message: "O plano conta as batidas de \(nome(entry)) a \(bpm(entry.bpm)) BPM, e a análise atual está a \(bpm(ana.bpm)).",
                    suggestion: "Monte o set de novo: os cues desta faixa apontam para outros pontos da música."))
            }

            var fxOK = true
            let resolucoes = ana.map { a in Set(a.sections.map(\.startBeat) + [a.drop, soloEnd].compactMap { $0 }) } ?? []
            for (fxI, fx) in entry.fx.enumerated() {
                if ana != nil, RegrasDeSom.criaTensao(fx), let perto = resolucoes.min(by: { abs(Double($0) - fx.atBeat - fx.durationBeats) < abs(Double($1) - fx.atBeat - fx.durationBeats) }),
                   abs(Double(perto) - fx.atBeat - fx.durationBeats) > 1 {
                    issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "FX_NOT_RESOLVED",
                        message: "'\(fx.kind.rawValue)' em \(nome(entry)) acaba na batida \(Int((fx.atBeat + fx.durationBeats).rounded())), no meio de um trecho; a virada mais próxima é a \(perto).",
                        suggestion: "Faça o efeito acabar num drop ou começo de seção (at_beat + duration_beats = \(perto)), ou tire-o."))
                }
                let fxEnd = fx.atBeat + fx.durationBeats
                if fx.atBeat < Double(soloStart) - 0.5 || fxEnd > Double(soloEnd) + 0.5 {
                    fxOK = false
                    issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "FX_OUT_OF_BOUNDS",
                        message: "FX solo '\(fx.kind.rawValue)' em \(entry.id) invade zona de transição.",
                        suggestion: "Reposicione o FX solo dentro de [\(soloStart)..\(soloEnd)]."))
                }
                if soloForbiddenFX.contains(fx.kind) {
                    issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "SOLO_STOP_FX",
                        message: "FX solo '\(fx.kind.rawValue)' em \(entry.id) silencia o sinal seco no meio da faixa.",
                        suggestion: "Substitua por 'filter_sweep', 'noise_riser', 'reverb_wash' ou 'phaser'."))
                }
                for prev in entry.fx.prefix(fxI) {
                    let prevEnd = prev.atBeat + prev.durationBeats
                    let overlaps = !(fx.atBeat >= prevEnd - 0.05 || fxEnd <= prev.atBeat + 0.05)
                    if overlaps && !soloLayerableFX.contains(fx.kind) && !soloLayerableFX.contains(prev.kind) {
                        issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "SOLO_FX_OVERLAP",
                            message: "FX solo '\(prev.kind.rawValue)' e '\(fx.kind.rawValue)' colidem em \(entry.id).",
                            suggestion: "Separe os efeitos em compassos distintos."))
                        break
                    }
                }
            }
            for lp in entry.loops {
                let lpEnd = lp.atBeat + lp.lengthBeats
                if lp.atBeat < Double(soloStart) - 0.5 || lpEnd > Double(soloEnd) + 0.5 {
                    fxOK = false
                    issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "LOOP_OUT_OF_BOUNDS",
                        message: "Loop solo em \(entry.id) invade zona de transição.",
                        suggestion: "Mova o loop para dentro da zona solo [\(soloStart)..\(soloEnd)]."))
                }
            }
            for c in entry.cuts where (((c.startBeat - phase) % bpb + bpb) % bpb != 0 || ((c.endBeat - phase) % bpb + bpb) % bpb != 0) {
                issues.append(AuditIssue(severity: .warning, target: "track:\(entry.id)", code: "CUT_NOT_BAR_ALIGNED",
                    message: "Corte interno [\(c.startBeat)..\(c.endBeat)] em \(entry.id) não está alinhado ao compasso.",
                    suggestion: "Alinhe start_beat e end_beat a múltiplos de \(bpb) + \(phase)."))
            }

            let effKey = ((try? MusicalKey.parse(entry.key))?.transposed(by: entry.pitchShiftSemitones).camelot) ?? entry.key
            trackAudits.append(TrackAudit(
                index: idx, id: entry.id, name: URL(fileURLWithPath: entry.file).deletingPathExtension().lastPathComponent,
                bpm: entry.bpm, key: entry.key, effectiveKey: effKey,
                soloBeats: soloBeats, cueInBarAligned: cueInAligned, cueOutBarAligned: cueOutAligned, fxInSoloBounds: fxOK
            ))
        }

        // 2. Auditoria por transição
        for (idx, tr) in plan.transitions.enumerated() {
            let ea = plan.tracks[idx]
            let eb = plan.tracks[idx + 1]
            let anaA = analyses[ea.id] ?? analyses[ea.file]
            let anaB = analyses[eb.id] ?? analyses[eb.file]

            let ka = (anaA?.key ?? (try? MusicalKey.parse(ea.key)))?.transposed(by: ea.pitchShiftSemitones)
            let kb = (anaB?.key ?? (try? MusicalKey.parse(eb.key)))?.transposed(by: eb.pitchShiftSemitones)
            let cam = (ka != nil && kb != nil) ? harmonicCompatibility(ka!, kb!, allowPitchShift: false).score : 0.8
            let bpmC = bpmCompatibility(bpmA: ea.bpm, bpmB: eb.bpm)
            let curves = tr.curves ?? .equalPower(points: 33)

            var maxBassOv = 0.0
            if !(tr.useStems && tr.stemMode == .vocalMashupA) {
                let n = min(curves.gainA.count, curves.gainB.count, curves.eqALow.count, curves.eqBLow.count)
                for i in 0..<n {
                    let fa = i < curves.filterAKnob.count ? filterBassAttenuation(curves.filterAKnob[i]) : 1.0
                    let fb = i < curves.filterBKnob.count ? filterBassAttenuation(curves.filterBKnob[i]) : 1.0
                    let bass = (curves.gainA[i] * curves.eqALow[i] * fa) * (curves.gainB[i] * curves.eqBLow[i] * fb)
                    if bass > maxBassOv { maxBassOv = bass }
                }
            }
            let bt = faderBacktrack(curves)
            let rev = countReversals(curves.gainA) + countReversals(curves.gainB) + countReversals(curves.filterAKnob) + countReversals(curves.filterBKnob)

            var trScore = 100.0
            if cam < HarmonicMatch.minimumBlendScore {
                issues.append(AuditIssue(severity: .warning, target: "transition:\(idx)", code: "HARMONIC_CLASH",
                    message: "Transição #\(idx + 1) (\(ea.id)→\(eb.id)): compatibilidade Camelot baixa (\(String(format: "%.2f", cam))).",
                    suggestion: "Use corte curto ('echo_out', 'vinyl_brake_cut') ou ajuste pitch_shift ±1."))
                trScore -= 18.0
            }
            if bpmC < 0.55 {
                issues.append(AuditIssue(severity: .warning, target: "transition:\(idx)", code: "BPM_GAP_LARGE",
                    message: "Transição #\(idx + 1): diferença de BPM alta (\(String(format: "%.1f→%.1f", ea.bpm, eb.bpm))).",
                    suggestion: "Reduza a duração da transição ou use 'echo_out'/'backspin_cut'."))
                trScore -= 15.0
            }
            if maxBassOv > 0.52 {
                issues.append(AuditIssue(severity: .warning, target: "transition:\(idx)", code: "BASS_CLASH",
                    message: "Transição #\(idx + 1): simultaneidade de grave elevada (\(String(format: "%.2f", maxBassOv))).",
                    suggestion: "Troque o grave mais cedo/limpo ('bass_swap') ou atenue eq_a_low/eq_b_low."))
                trScore -= 16.0
            }
            if bt > 0.08 {
                issues.append(AuditIssue(severity: .warning, target: "transition:\(idx)", code: "FADER_BACKTRACK",
                    message: "Transição #\(idx + 1): faders não monotônicos (backtrack=\(String(format: "%.2f", bt))).",
                    suggestion: "Suavize gain_a (decrescente) e gain_b (crescente)."))
                trScore -= 8.0
            }
            if rev > 6 {
                issues.append(AuditIssue(severity: .info, target: "transition:\(idx)", code: "CURVE_JITTER",
                    message: "Transição #\(idx + 1): curvas com \(rev) inversões de direção.",
                    suggestion: "Suavize as curvas de automação da transição."))
                trScore -= 5.0
            }

            func avisar(_ severity: AuditSeverity, _ code: String, _ message: String, _ suggestion: String, _ desconto: Double) {
                issues.append(AuditIssue(severity: severity, target: "transition:\(idx)", code: code, message: "Transição #\(idx + 1): \(message)", suggestion: suggestion))
                trScore -= desconto
            }
            let (esticamento, degrau) = RegrasDeSom.esticamento(bpmA: ea.bpm, bpmB: eb.bpm, rampa: tr.tempoRamp)
            if esticamento > RegrasDeSom.esticamentoMaximo {
                avisar(.warning, "DECK_STRETCH_EXCESSIVE", "um dos decks toca \(Int((esticamento * 100).rounded()))% fora do andamento dele (\(bpm(ea.bpm)) → \(bpm(eb.bpm)) BPM).",
                       "Ponha uma faixa de andamento intermediário entre as duas, ou confira o BPM delas.", 15)
            }
            if degrau > RegrasDeSom.degrauMaximo {
                avisar(.warning, "TEMPO_JUMP", String(format: "com a rampa constante, \(nome(eb)) salta %.1f%% de andamento no fim da janela.", degrau * 100),
                       "Use tempo_ramp=s_curve.", 10)
            }
            if tr.useStems, tr.stemMode == .vocalMashupA, let g = tr.curves?.gainB, (g.first ?? 1) < 0.5 {
                avisar(.critical, "MASHUP_WITHOUT_BASE", "o mashup está com as curvas de outro estilo; a base de \(nome(eb)) entra muda e só a voz de \(nome(ea)) toca no começo.",
                       "Chame update_transition com stem_mode=vocal_mashup_a para refazer as curvas.", 20)
            }
            if let lp = tr.loopA, let aa = anaA {
                let queda = RegrasDeSom.quedaDoLoop(inicio: Int(lp.atBeat.rounded()), batidas: max(1, Int(lp.lengthBeats.rounded())), cueOut: ea.cueOut, janela: tr.beats, perfil: aa.profile)
                if queda > RegrasDeSom.quedaMaximaDoLoopDB {
                    avisar(.warning, "LOOP_WEAK", String(format: "o loop de saída (batida %.0f) toca %.1f dB abaixo do trecho que substitui.", lp.atBeat, queda),
                           "Escolha um loop perto da saída com a mesma força (loops de read_track_analysis), ou limpe o loop.", 12)
                }
                if lp.atBeat < Double(ea.cueOut - tr.beats - RegrasDeSom.alcanceDoLoop) {
                    avisar(.warning, "LOOP_FAR", String(format: "o loop de saída vem da batida %.0f, longe da janela, que começa na %d.", lp.atBeat, ea.cueOut - tr.beats),
                           "at_beat é a batida absoluta da faixa: use um valor perto de \(ea.cueOut - tr.beats).", 8)
                }
            }
            if let aa = anaA, let ab = anaB {
                // no mashup, A é só a voz: quem segura o volume é a base de B
                let mashup = tr.useStems && tr.stemMode == .vocalMashupA
                let queda = RegrasDeSom.quedaDaJanela(aa, cueOut: ea.cueOut, loopA: tr.loopA, ab, cueIn: eb.cueIn, batidas: tr.beats,
                                                      ganhos: (mashup ? [0] : curves.gainA, curves.gainB))
                if queda > RegrasDeSom.quedaMaximaDaJanelaDB {
                    avisar(.warning, "WINDOW_LEVEL_DIP", String(format: "um compasso inteiro da passagem fica uns %.0f dB abaixo das duas faixas em volta.", queda),
                           "Mude o cue de saída ou o de entrada: as duas faixas estão fracas, ou com o fader baixo, ao mesmo tempo.", 12)
                }
            }
            let semStems = tr.useStems ? [(ea, anaA), (eb, anaB)].filter { $0.1?.hasInstrumentActivity == false }.map { nome($0.0) } : []
            if !semStems.isEmpty {
                avisar(.warning, "STEMS_MISSING", "ela pede stems, mas \(semStems.joined(separator: " e ")) foi analisada sem eles; o render tocaria a mixagem inteira.",
                       "Ligue Separar stems na análise e analise de novo, ou use stem_mode=none com um estilo sem stems.", 10)
            }

            if let aa = anaA, let ab = anaB {
                let pa = aa.profile.sliceBeats(ea.cueOut - tr.beats, ea.cueOut)
                let pb = ab.profile.sliceBeats(eb.cueIn, eb.cueIn + tr.beats)
                let m = min(pa.count, pb.count)
                if m > 0 {
                    var clashes = 0
                    for i in 0..<m where pa.vocalActivity[i] >= 0.35 && pb.vocalActivity[i] >= 0.35 { clashes += 1 }
                    if clashes > 8 && !(tr.useStems && semStems.isEmpty && (tr.stemMode == .vocalBridgeA || tr.stemMode == .vocalMashupA || tr.stemMode == .vocalDuckA)) {
                        issues.append(AuditIssue(severity: .warning, target: "transition:\(idx)", code: "VOCAL_CLASH",
                            message: "Transição #\(idx + 1): vocais ativos simultâneos por \(clashes) batidas.",
                            suggestion: "Use 'stem_vocal_bridge', 'echo_out' ou desloque a janela."))
                        trScore -= 12.0
                    }
                }
            }

            // Loops do Catálogo por cima da passagem
            let camadas = plan.layers.filter { $0.transition == idx }
            if camadas.count > 2 {
                avisar(.warning, "LOOP_LAYERS_EXCESSIVE", "\(camadas.count) camadas de loop.", "Fique com uma ou duas camadas, de papéis diferentes.", 6)
            }
            if camadas.contains(where: { $0.role == .baixo || $0.role == .bateria }) {
                avisar(.warning, "LOOP_LAYER_BASS", "um loop de baixo ou de bateria soma grave ao das faixas.",
                      "Prefira percussão ou textura, ou deixe a camada só onde os dois graves estão cortados.", 6)
            }
            if camadas.contains(where: { $0.role.ehTonal }) && cam < 0.6 {
                avisar(.warning, "LOOP_LAYER_HARMONIC_CLASH", "um loop com altura sobre duas faixas de tons distantes.",
                      "Troque por um loop de percussão, ou limite a camada ao lado de uma das faixas.", 6)
            }

            transitionAudits.append(TransitionAudit(
                index: idx, fromID: ea.id, toID: eb.id, style: tr.style, beats: tr.beats,
                camelotScore: cam, bpmCompat: bpmC, maxBassOverlap: maxBassOv,
                faderBacktrack: bt, score: max(0.0, min(100.0, trScore))
            ))
        }

        // 3. Variedade de estilos
        let styleNames = plan.transitions.map { $0.style.rawValue }
        let entropy = shannonEntropyNorm(styleNames)
        if plan.transitions.count >= 3 {
            for i in 2..<styleNames.count where styleNames[i] == styleNames[i - 1] && styleNames[i] == styleNames[i - 2] {
                issues.append(AuditIssue(severity: .info, target: "transition:\(i)", code: "STYLE_REPETITION",
                    message: "Três transições seguidas com o mesmo estilo '\(styleNames[i])'.",
                    suggestion: "Varie com 'eq_blend', 'filter_sweep' ou 'loop_out_blend'."))
            }
        }

        let baseScore = transitionAudits.isEmpty ? 100.0 : transitionAudits.reduce(0.0) { $0 + $1.score } / Double(transitionAudits.count)
        let penalty = Double(issues.filter { $0.severity == .critical }.count) * 15.0
            + Double(issues.filter { $0.severity == .warning && $0.target.hasPrefix("track:") }.count) * 4.0
        let finalScore = max(0.0, min(100.0, baseScore - penalty))
        return MixAudit(score: finalScore, tracks: trackAudits, transitions: transitionAudits, issues: issues, styleEntropy: entropy)
    }
}
