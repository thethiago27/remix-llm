import Foundation

/// Executor de ferramentas DJ sobre uma **cópia isolada** do `MixPlan`. Nunca muta o plano ao vivo.
public final class AutoMixDJToolExecutor: @unchecked Sendable {
    public private(set) var workingPlan: MixPlan
    public let initialPlan: MixPlan
    /// As análises das faixas, com o id e o arquivo de cada faixa do plano de trabalho como chaves a mais (`MixPlan.analisesPorFaixa`).
    public private(set) var analyses: [String: AutoMixTrackAnalysis]
    /// As opções com que o set foi montado: a `reorder_tracks` remonta o set com elas.
    public let opcoes: PlanOptions
    public private(set) var toolCalls: [AutoMixToolCallRecord] = []
    public private(set) var finalSummary: String?
    private let analisesOriginais: [String: AutoMixTrackAnalysis]
    private let planejador = AutoMixPlannerV2()

    /// Sem `opcoes`, as do master do plano (`OpcoesDoSet(master:)`).
    public init(plan: MixPlan, analyses: [String: AutoMixTrackAnalysis] = [:], opcoes: PlanOptions? = nil) {
        self.initialPlan = plan
        self.workingPlan = plan
        self.opcoes = opcoes ?? OpcoesDoSet(master: plan.master).planOptions()
        self.analisesOriginais = analyses
        self.analyses = plan.analisesPorFaixa(analyses, baseDir: self.opcoes.baseDir)
    }

    private func analise(daFaixa indice: Int) -> AutoMixTrackAnalysis? {
        guard workingPlan.tracks.indices.contains(indice) else { return nil }
        return MixPlan.analise(de: workingPlan.tracks[indice], em: analisesOriginais, baseDir: opcoes.baseDir)
    }

    private static func arredondar(_ x: Double, _ casas: Double = 1000) -> Double { (x * casas).rounded() / casas }

    private func json(_ objeto: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: objeto, options: [.sortedKeys]), as: UTF8.self)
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
            nome: "read_track_analysis",
            descricao: "Lê a análise de uma faixa do set (índice 0..N-1 do plano atual): BPM, tom Camelot, energia média, LUFS, duração, "
                + "seções (início, fim, rótulo, energia, em batidas), drop principal, candidatos de cue de entrada e de saída, loops e se há stems.",
            parametros: [
                "type": "object",
                "properties": ["index": ["type": "integer"]],
                "required": ["index"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "pair_compatibility",
            descricao: "Compara uma faixa (saindo) com as outras (entrando), da melhor para a pior: nota total e as partes (BPM, harmonia com "
                + "a relação Camelot e o pitch shift sugerido, timbre, energia), de 0 a 1. Sem `against`, compara com todas.",
            parametros: [
                "type": "object",
                "properties": [
                    "index": ["type": "integer"],
                    "against": ["type": "array", "items": ["type": "integer"]],
                ],
                "required": ["index"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "reorder_tracks",
            descricao: "Remonta o set numa nova ordem (permutação completa dos índices 0..N-1 do plano atual): o planejador refaz as janelas, "
                + "os cues e as transições para os novos vizinhos e devolve as escolhas que não aceitou. Descarta as edições finas feitas antes "
                + "(cues, FX, loops): reordene primeiro e refine depois. `choices` fixa, por transição da nova ordem (0 = entre a 1ª e a 2ª faixa), "
                + "o cue de saída de A, o cue de entrada de B, as batidas e, opcionalmente, o estilo e o mashup.",
            parametros: [
                "type": "object",
                "properties": [
                    "order": ["type": "array", "items": ["type": "integer"]],
                    "choices": [
                        "type": "array",
                        "items": [
                            "type": "object",
                            "properties": [
                                "transition_index": ["type": "integer"],
                                "cue_out_a": ["type": "integer"],
                                "cue_in_b": ["type": "integer"],
                                "beats": ["type": "integer"],
                                "style": ["type": "string"],
                                "mashup": ["type": "boolean"],
                            ],
                            "required": ["transition_index", "cue_out_a", "cue_in_b", "beats"],
                        ],
                    ],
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

    public func execute(_ call: ChamadaDeFuncao) async -> String {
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
                let n = workingPlan.tracks.count
                guard order.count == n, Set(order) == Set(0..<n) else {
                    return try json(["error": "order precisa ser uma permutação completa dos índices 0..\(n - 1)"])
                }
                let lista = (0..<n).compactMap { analise(daFaixa: $0) }
                guard lista.count == n else { return try json(["error": "há faixas sem análise; o set não pode ser remontado"]) }
                var escolhas: [Int: TransitionChoice] = [:]
                if case let .lista(itens)? = obj?["choices"] {
                    func inteiro(_ v: JSONValor?) -> Int? {
                        switch v {
                        case let .inteiro(i)?: Int(i)
                        case let .real(d)?: Int(d)
                        default: nil
                        }
                    }
                    for item in itens {
                        guard case let .objeto(o) = item, let t = inteiro(o["transition_index"]), let saida = inteiro(o["cue_out_a"]),
                              let entrada = inteiro(o["cue_in_b"]), let batidas = inteiro(o["beats"]) else {
                            return try json(["error": "cada item de choices precisa de transition_index, cue_out_a, cue_in_b e beats"])
                        }
                        let estilo: TransitionStyle? = if case let .texto(nome)? = o["style"] { TransitionStyle(rawValue: nome) } else { nil }
                        let mashup: Bool? = if case let .booleano(b)? = o["mashup"] { b } else { nil }
                        escolhas[t] = TransitionChoice(cueOutA: saida, cueInB: entrada, beats: batidas, style: estilo, mashup: mashup)
                    }
                }
                let ordem = order.map { lista[$0].file }
                let resultado = try await planejador.planSet(analyses: lista, options: opcoes,
                                                             directives: PlanDirectives(order: ordem, choices: escolhas, origin: "dj"), strict: false)
                var novo = resultado.plan
                novo.master = workingPlan.master
                workingPlan = novo
                analyses = novo.analisesPorFaixa(analisesOriginais, baseDir: opcoes.baseDir)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Set remontado na ordem \(order)"))
                return try json([
                    "ok": true,
                    "tracks": novo.tracks.map { URL(fileURLWithPath: $0.file).lastPathComponent },
                    "fallbacks": resultado.fallbacks.map { ["transition_index": $0.index, "reason": $0.reason] },
                ])

            case "read_track_analysis":
                guard let idx = intArg("index"), let a = analise(daFaixa: idx) else {
                    return try json(["error": "index fora do set ou faixa sem análise"])
                }
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Leu a análise da faixa #\(idx + 1)"))
                return try json([
                    "index": idx,
                    "file": URL(fileURLWithPath: a.file).lastPathComponent,
                    "bpm": Self.arredondar(a.grid.bpm, 100),
                    "key": a.key.camelot,
                    "energy": Self.arredondar(a.meanEnergy),
                    "lufs": Self.arredondar(a.lufs, 10),
                    "duration_s": Self.arredondar(a.duration, 10),
                    "beats": a.grid.count,
                    "drop_beat": a.drop.map { $0 as Any } ?? NSNull(),
                    "sections": a.sections.map {
                        ["start_beat": $0.startBeat, "end_beat": $0.endBeat, "label": $0.label.rawValue, "energy": Self.arredondar($0.energy)] as [String: Any]
                    },
                    "cue_in_candidates": Array(a.cueInCandidates.prefix(6)),
                    "cue_out_candidates": Array(a.cueOutCandidates.prefix(6)),
                    "loops": a.loopCandidates.prefix(4).map {
                        ["start_beat": $0.startBeat, "length_beats": $0.lengthBeats, "kind": $0.kind.rawValue, "score": Self.arredondar($0.score)] as [String: Any]
                    },
                    "has_stems": a.hasInstrumentActivity,
                ])

            case "pair_compatibility":
                guard let idx = intArg("index"), let a = analise(daFaixa: idx) else {
                    return try json(["error": "index fora do set ou faixa sem análise"])
                }
                let alvos = (intListArg("against") ?? Array(workingPlan.tracks.indices)).filter { $0 != idx && workingPlan.tracks.indices.contains($0) }
                let notas: [(Int, AutoMixSequencer.PartesDaNota)] = alvos.compactMap { j in
                    analise(daFaixa: j).map { (j, AutoMixSequencer.partesDaNota(a, $0, options: opcoes)) }
                }.sorted { $0.1.total > $1.1.total }
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Comparou a faixa #\(idx + 1) com \(notas.count) faixas"))
                return try json(["from": idx, "candidates": notas.map { j, p in
                    [
                        "index": j, "file": URL(fileURLWithPath: workingPlan.tracks[j].file).lastPathComponent,
                        "total": Self.arredondar(p.total), "bpm": Self.arredondar(p.bpm), "harmony": Self.arredondar(p.harmonia),
                        "relation": p.relacao, "pitch_shift": p.pitchShift, "timbre": Self.arredondar(p.timbre), "energy": Self.arredondar(p.energia),
                    ] as [String: Any]
                }])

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
