import Foundation

/// Executor de ferramentas DJ sobre uma **cópia isolada** do `MixPlan`. Nunca muta o plano ao vivo.
public final class AutoMixDJToolExecutor: @unchecked Sendable {
    public private(set) var workingPlan: MixPlan
    public let initialPlan: MixPlan
    public let analyses: [String: AutoMixTrackAnalysis]
    public private(set) var toolCalls: [AutoMixToolCallRecord] = []
    public private(set) var finalSummary: String?

    public init(plan: MixPlan, analyses: [String: AutoMixTrackAnalysis] = [:]) {
        self.initialPlan = plan
        self.workingPlan = plan
        self.analyses = analyses
    }

    public static let declarations: [DeclaracaoDeFerramenta] = [
        DeclaracaoDeFerramenta(
            nome: "inspect_plan",
            descricao: "Inspeciona o MixPlan atual (faixas, cues, transições, estilos, BPMs, tons e master).",
            parametros: nil
        ),
        DeclaracaoDeFerramenta(
            nome: "audit_mix",
            descricao: "Executa a auditoria determinística do plano de trabalho e retorna nota (0..100) e issues.",
            parametros: nil
        ),
        DeclaracaoDeFerramenta(
            nome: "list_tracks",
            descricao: "Lista todas as faixas do set com BPM, tom Camelot, LUFS, cues e FX/loops/cortes.",
            parametros: nil
        ),
        DeclaracaoDeFerramenta(
            nome: "update_transition",
            descricao: "Atualiza estilo, duração (beats) ou modo de stems de uma transição.",
            parametros: [
                "type": "object",
                "properties": [
                    "index": ["type": "integer"],
                    "style": ["type": "string", "enum": .textos(TransitionStyle.allCases.map(\.rawValue))],
                    "beats": ["type": "integer"],
                    "tempo_ramp": ["type": "string", "enum": .textos(RampCurve.allCases.map(\.rawValue))],
                    "use_stems": ["type": "boolean"],
                    "stem_mode": ["type": "string", "enum": .textos(StemMode.allCases.map(\.rawValue))],
                ],
                "required": ["index"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "update_track_cues",
            descricao: "Ajusta cue_in, cue_out, pitch_shift_semitones ou gain_db de uma faixa.",
            parametros: [
                "type": "object",
                "properties": [
                    "index": ["type": "integer"],
                    "cue_in": ["type": "integer"],
                    "cue_out": ["type": "integer"],
                    "pitch_shift_semitones": ["type": "integer"],
                    "gain_db": ["type": "number"],
                ],
                "required": ["index"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "add_track_fx",
            descricao: "Adiciona um efeito DJ beat-synced na zona solo de uma faixa.",
            parametros: [
                "type": "object",
                "properties": [
                    "index": ["type": "integer"],
                    "kind": ["type": "string", "enum": .textos(EffectKind.allCases.map(\.rawValue))],
                    "at_beat": ["type": "number"],
                    "duration_beats": ["type": "number"],
                ],
                "required": ["index", "kind", "at_beat", "duration_beats"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "set_loop",
            descricao: "Define ou limpa loop_a/loop_b numa transição.",
            parametros: [
                "type": "object",
                "properties": [
                    "transition_index": ["type": "integer"],
                    "deck": ["type": "string", "enum": ["a", "b"]],
                    "at_beat": ["type": "number"],
                    "length_beats": ["type": "number"],
                    "repeats": ["type": "integer"],
                ],
                "required": ["transition_index", "deck"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "reorder_tracks",
            descricao: "Reordena as faixas do set usando uma permutação completa dos índices 0..N-1.",
            parametros: [
                "type": "object",
                "properties": [
                    "order": ["type": "array", "items": ["type": "integer"]],
                ],
                "required": ["order"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "propose_plan",
            descricao: "Conclui a revisão/composição propondo o MixPlan de trabalho com um resumo objetivo em pt-BR.",
            parametros: [
                "type": "object",
                "properties": [
                    "summary": ["type": "string"],
                ],
                "required": ["summary"],
            ]
        ),
    ]

    public func execute(_ call: ChamadaDeFuncao) -> String {
        let obj: ObjetoJSON?
        if case let .objeto(o) = call.argumentos { obj = o } else { obj = nil }

        func intArg(_ k: String) -> Int? {
            guard let v = obj?[k] else { return nil }
            switch v {
            case let .inteiro(i): return Int(i)
            case let .real(d): return Int(d)
            default: return nil
            }
        }
        func doubleArg(_ k: String) -> Double? {
            guard let v = obj?[k] else { return nil }
            switch v {
            case let .real(d): return d
            case let .inteiro(i): return Double(i)
            default: return nil
            }
        }
        func stringArg(_ k: String) -> String? {
            guard let v = obj?[k], case let .texto(s) = v else { return nil }
            return s
        }
        func boolArg(_ k: String) -> Bool? {
            guard let v = obj?[k], case let .booleano(b) = v else { return nil }
            return b
        }
        func intListArg(_ k: String) -> [Int]? {
            guard let v = obj?[k], case let .lista(items) = v else { return nil }
            return items.compactMap { item in
                switch item {
                case let .inteiro(i): return Int(i)
                case let .real(d): return Int(d)
                default: return nil
                }
            }
        }

        do {
            switch call.nome {
            case "inspect_plan":
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Inspecionou plano (\(workingPlan.tracks.count) faixas)"))
                return try encodeJSON(workingPlan)

            case "audit_mix":
                let audit = MixAuditor.audit(plan: workingPlan, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: String(format: "Auditor: %.1f/100 (%d issues)", audit.score, audit.issues.count)))
                return try encodeJSON(audit)

            case "list_tracks":
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Listou \(workingPlan.tracks.count) faixas"))
                return try encodeJSON(workingPlan.tracks)

            case "update_transition":
                guard let idx = intArg("index") else { return #"{"error":"parâmetro index obrigatório"}"# }
                let style = stringArg("style").flatMap { TransitionStyle(rawValue: $0) }
                let ramp = stringArg("tempo_ramp").flatMap { RampCurve(rawValue: $0) }
                let stemMode = stringArg("stem_mode").flatMap { StemMode(rawValue: $0) }
                let req = DressRequest(
                    style: style, beats: intArg("beats"), tempoRamp: ramp,
                    useStems: boolArg("use_stems"), stemMode: stemMode
                )
                workingPlan = try MixPlanEditor.editTransition(workingPlan, index: idx, request: req, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Transição #\(idx + 1) -> \(style?.rawValue ?? "mantida")"))
                return #"{"ok":true}"#

            case "update_track_cues":
                guard let idx = intArg("index") else { return #"{"error":"parâmetro index obrigatório"}"# }
                workingPlan = try MixPlanEditor.editTrack(
                    workingPlan, index: idx, cueIn: intArg("cue_in"), cueOut: intArg("cue_out"),
                    pitchShiftSemitones: intArg("pitch_shift_semitones"), gainDB: doubleArg("gain_db")
                )
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Cues/pitch da faixa #\(idx + 1) atualizados"))
                return #"{"ok":true}"#

            case "add_track_fx":
                guard let idx = intArg("index"), idx >= 0 && idx < workingPlan.tracks.count,
                      let kindStr = stringArg("kind"), let kind = EffectKind(rawValue: kindStr),
                      let atBeat = doubleArg("at_beat"), let dur = doubleArg("duration_beats") else {
                    return #"{"error":"parâmetros inválidos para add_track_fx"}"#
                }
                let fx = try EffectSpec(kind: kind, atBeat: atBeat, durationBeats: dur)
                let newFX = workingPlan.tracks[idx].fx + [fx]
                workingPlan = try MixPlanEditor.editTrack(workingPlan, index: idx, fx: newFX)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "FX '\(kind.rawValue)' em t\(idx + 1) @ B\(Int(atBeat))"))
                return #"{"ok":true}"#

            case "set_loop":
                guard let tIdx = intArg("transition_index"), let deck = stringArg("deck") else {
                    return #"{"error":"transition_index e deck obrigatórios"}"#
                }
                var req = DressRequest()
                if let atB = doubleArg("at_beat"), let lenB = doubleArg("length_beats") {
                    let lp = try LoopSpec(atBeat: atB, lengthBeats: lenB, repeats: intArg("repeats") ?? 4, mode: .rampHPF, role: deck == "a" ? .loopOut : .loopIn)
                    if deck == "a" { req.loopA = lp } else { req.loopB = lp }
                } else {
                    req.clear.insert(deck == "a" ? "loop_a" : "loop_b")
                }
                workingPlan = try MixPlanEditor.editTransition(workingPlan, index: tIdx, request: req, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Loop \(deck.uppercased()) ajustado na transição #\(tIdx + 1)"))
                return #"{"ok":true}"#

            case "reorder_tracks":
                guard let order = intListArg("order") else { return #"{"error":"order obrigatório"}"# }
                workingPlan = try MixPlanEditor.reorderTracks(workingPlan, newOrder: order)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Faixas reordenadas: \(order)"))
                return #"{"ok":true}"#

            case "propose_plan":
                let summary = stringArg("summary") ?? "Ajustes sugeridos pela IA."
                finalSummary = summary
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Propôs plano: \(summary)"))
                return #"{"ok":true,"proposed":true}"#

            default:
                return #"{"error":"ferramenta desconhecida"}"#
            }
        } catch {
            let escaped = error.localizedDescription.replacingOccurrences(of: "\"", with: "\\\"")
            return "{\"error\":\"\(escaped)\"}"
        }
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(decoding: data, as: UTF8.self)
    }
}
