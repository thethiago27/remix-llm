import Foundation

/// Executor de ferramentas DJ sobre uma **cópia isolada** do `MixPlan`. Nunca muta o plano ao vivo.
public final class AutoMixDJToolExecutor: @unchecked Sendable {
    public internal(set) var workingPlan: MixPlan
    public let initialPlan: MixPlan
    /// As análises das faixas, com o id e o arquivo de cada faixa do plano de trabalho como chaves a mais (`MixPlan.analisesPorFaixa`).
    public internal(set) var analyses: [String: AutoMixTrackAnalysis]
    /// As opções com que o set foi montado: a `reorder_tracks` remonta o set com elas.
    public let opcoes: PlanOptions
    public internal(set) var toolCalls: [AutoMixToolCallRecord] = []
    public internal(set) var finalSummary: String?
    var analisesOriginais: [String: AutoMixTrackAnalysis]
    private let planejador = AutoMixPlannerV2()
    /// A biblioteca do set (as faixas fora do plano e os remixes) e quem cria remixes; vazios, só as ferramentas de sempre.
    var biblioteca: [AutoMixLibraryItem]
    let remixador: RemixadorDoSet?
    let sons: SonsDoSet?
    let renderizador: RenderizadorDoSet?
    let achadosDoRender: [AuditIssue]
    /// As ferramentas desta sessão: as de sempre e as dos recursos ligados.
    public let declaracoes: [DeclaracaoDeFerramenta]
    /// Quanto uma chamada espera por um trabalho longo antes de devolver "ainda rodando" (o Claude Code corta chamadas longas); `nil` espera o fim.
    var esperaMaxima: Duration?
    let aoInformar: @Sendable (String) -> Void
    /// O remix aberto por `open_remix`.
    var bancada: BancadaDeRemix?
    /// O trabalho longo e a bancada só mudam na fila de chamadas da sessão.
    var trabalho: TrabalhoDoDJ?
    /// O papel, quando quem usa as ferramentas é um ajudante; `nil` no principal.
    let papel: PapelDoAjudante?
    /// As transições que um ajudante de Transições pode editar.
    let transicoesDaTarefa: Set<Int>
    /// Os ajudantes do principal; `nil`, a sessão não os tem.
    let equipe: EquipeDeAjudantes?
    /// Quantas vezes a ordem ou as faixas mudaram: a crítica de um set anterior não vale para o atual.
    private(set) var remontagens = 0
    var remontagemCriticada: Int?
    var cobrouCritico = false
    var avisosDosAjudantes: [String] = []
    var ajudantesNoHistorico = false
    /// O que o Crítico entregou por `report_findings`.
    var achadosDoCritico: [AchadoDoCritico]?
    /// O remix que esta sessão terminou por último.
    var ultimoRemix: RemixDoSet?

    /// Sem `opcoes`, as do master do plano (`OpcoesDoSet(master:)`).
    public init(plan: MixPlan, analyses: [String: AutoMixTrackAnalysis] = [:], opcoes: PlanOptions? = nil, recursos: RecursosDoDJ = RecursosDoDJ(),
                esperaMaxima: Duration? = nil, papel: PapelDoAjudante? = nil, transicoesDaTarefa: Set<Int> = [],
                aoInformar: @escaping @Sendable (String) -> Void = { _ in }) {
        self.biblioteca = recursos.biblioteca
        self.remixador = recursos.remixador
        self.sons = recursos.sons
        self.renderizador = recursos.renderizador
        self.achadosDoRender = recursos.achadosDoRender
        self.esperaMaxima = esperaMaxima
        self.aoInformar = aoInformar
        self.papel = papel
        self.transicoesDaTarefa = transicoesDaTarefa
        self.equipe = recursos.equipe
        // o ajudante nasce antes de se saber quem o roda, então o Remixador sempre tem as ferramentas de espera
        let todas = Self.declarations + Self.declaracoesDosRecursos(recursos, comEspera: esperaMaxima != nil || papel != nil)
        if let papel {
            self.declaracoes = (todas + (papel == .critico ? [Self.declaracaoDosAchados] : [])).filter { papel.permite($0.nome) }
        } else if recursos.equipe != nil {
            // o Remixador faz o papel do create_remix
            let comRemixes = todas.contains { $0.nome == "create_remix" }
            self.declaracoes = todas.filter { $0.nome != "create_remix" } + Self.declaracoesDosAjudantes(comRemixes: comRemixes)
        } else {
            self.declaracoes = todas
        }
        self.initialPlan = plan
        self.workingPlan = plan
        self.opcoes = opcoes ?? OpcoesDoSet(master: plan.master).planOptions()
        self.analisesOriginais = analyses
        self.analyses = plan.analisesPorFaixa(analyses, baseDir: self.opcoes.baseDir)
    }

    func analise(daFaixa indice: Int) -> AutoMixTrackAnalysis? {
        guard workingPlan.tracks.indices.contains(indice) else { return nil }
        return MixPlan.analise(de: workingPlan.tracks[indice], em: analisesOriginais, baseDir: opcoes.baseDir)
    }

    static func arredondar(_ x: Double, _ casas: Double = 1000) -> Double { (x * casas).rounded() / casas }

    func json(_ objeto: Any) throws -> String {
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
            descricao: "Executa a auditoria determinística do plano de trabalho e retorna nota (0..100) e issues. Com um render do plano original já "
                + "medido, last_render_issues traz o que o áudio dele mostrou.",
            parametros: nil
        ),
        DeclaracaoDeFerramenta(
            nome: "list_tracks",
            descricao: "Lista todas as faixas do set com BPM, tom Camelot, LUFS, cues e FX/loops/cortes.",
            parametros: nil
        ),
        DeclaracaoDeFerramenta(
            nome: "suggest_transitions",
            descricao: "Compara estilos para a transição index sem alterar cues, duração ou plano. Retorna opções com argumentos de update_transition e auditoria técnica.",
            parametros: [
                "type": "object",
                "properties": ["index": ["type": "integer"]],
                "required": ["index"],
            ]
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
                    "pitch_shift_semitones": ["type": "integer", "minimum": -2, "maximum": 2],
                    "gain_db": ["type": "number"],
                ],
                "required": ["index"],
            ]
        ),
        DeclaracaoDeFerramenta(
            nome: "add_track_fx",
            descricao: "Adiciona um efeito DJ beat-synced na zona solo de uma faixa. at_beat é a batida da música (a mesma de cue_in e das seções de "
                + "read_track_analysis), não a do set. Um efeito de tensão (filter_sweep, beat_repeat…) precisa acabar no início de um drop.",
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
            descricao: "Define o loop com at_beat e length_beats juntos. at_beat é a batida da música do deck, não a da janela: no deck a, use um trecho logo "
                + "antes da saída (cue_out - beats), tão forte quanto ele. Para limpar, envie apenas transition_index e deck.",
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
            descricao: "Lê a análise de uma faixa do set (índice 0..N-1 do plano atual): BPM, se a grade confere com o áudio (grid_reliable), tom Camelot, energia média, LUFS, duração, "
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
                                "style": ["type": "string", "enum": .textos(TransitionStyle.allCases.map(\.rawValue))],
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

    // Os índices e as batidas chegam ao motor como int32_t. Aceita 2.0, nunca trunca 2.5.
    static func inteiro(_ valor: JSONValor?) -> Int? {
        switch valor {
        case .inteiro(let i): Int32(exactly: i).map { Int($0) }
        case .real(let d): Int32(exactly: d).map { Int($0) }
        default: nil
        }
    }

    /// Confere o subconjunto de JSON Schema usado nas declarações DJ antes de aplicar qualquer edição.
    private static func validar(_ valor: JSONValor, esquema: JSONValor, campo: String) throws {
        switch esquema.campo("type") {
        case "object":
            guard case .objeto(let objeto) = valor, case .objeto(let propriedades) = esquema.campo("properties") else { break }
            if case .lista(let obrigatorios) = esquema.campo("required") {
                for case .texto(let chave) in obrigatorios where objeto[chave] == nil {
                    throw AutoMixDomainError.invalidValue("Falta \(campo).\(chave)")
                }
            }
            for (chave, item) in objeto.pares {
                guard let formato = propriedades[chave] else {
                    throw AutoMixDomainError.invalidValue("Campo desconhecido em \(campo): \(chave)")
                }
                try validar(item, esquema: formato, campo: "\(campo).\(chave)")
            }
            return
        case "array":
            guard case .lista(let itens) = valor, let formato = esquema.campo("items") else { break }
            for (i, item) in itens.enumerated() {
                try validar(item, esquema: formato, campo: "\(campo)[\(i)]")
            }
            return
        case "integer":
            guard let numero = inteiro(valor) else { break }
            if let minimo = inteiro(esquema.campo("minimum")), numero < minimo { break }
            if let maximo = inteiro(esquema.campo("maximum")), numero > maximo { break }
            return
        case "number":
            if let numero = valor.comoNumero, numero.isFinite, abs(numero) <= Double(Int32.max) { return }
        case "boolean":
            if case .booleano = valor { return }
        case "string":
            guard case .texto(let texto) = valor, !texto.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            if case .lista(let opcoes) = esquema.campo("enum"), !opcoes.contains(valor) { break }
            return
        default: break
        }
        throw AutoMixDomainError.invalidValue("Valor inválido para \(campo)")
    }

    public func execute(_ call: ChamadaDeFuncao) async -> String {
        guard let declaracao = declaracoes.first(where: { $0.nome == call.nome }) else {
            return #"{"error":"ferramenta desconhecida"}"#
        }
        let obj: ObjetoJSON
        switch call.argumentos {
        case .objeto(let o): obj = o
        case .nulo: obj = ObjetoJSON()
        default: return #"{"error":"os argumentos devem ser um objeto JSON"}"#
        }
        func intArg(_ k: String) -> Int? { Self.inteiro(obj[k]) }
        func doubleArg(_ k: String) -> Double? { obj[k]?.comoNumero }
        func stringArg(_ k: String) -> String? {
            guard let v = obj[k], case let .texto(s) = v else { return nil }
            return s
        }
        func boolArg(_ k: String) -> Bool? {
            guard let v = obj[k], case let .booleano(b) = v else { return nil }
            return b
        }
        func intListArg(_ k: String) -> [Int]? {
            guard let v = obj[k], case let .lista(items) = v else { return nil }
            let indices = items.compactMap(Self.inteiro)
            return indices.count == items.count ? indices : nil
        }

        do {
            // as ferramentas do planejador de remix conferem os próprios argumentos, contra a música aberta
            if call.nome.hasPrefix(BancadaDeRemix.prefixo), call.nome != "remix_options" {
                return try await executarDosRecursos(call, obj)
            }
            if let esquema = declaracao.parametros {
                try Self.validar(.objeto(obj), esquema: esquema, campo: call.nome)
            } else if obj.count > 0 {
                return #"{"error":"esta ferramenta não recebe argumentos"}"#
            }
            if let recusa = foraDaTarefa(call.nome, obj) { return try json(["error": recusa]) }
            switch call.nome {
            case "inspect_plan":
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Inspecionou plano (\(workingPlan.tracks.count) faixas)"))
                return try encodeJSON(workingPlan)

            case "audit_mix":
                let audit = MixAuditor.audit(plan: workingPlan, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: String(format: "Auditor: %.1f/100 (%d issues)", audit.score, audit.issues.count)))
                guard !achadosDoRender.isEmpty else { return try encodeJSON(audit) }
                var resposta = try JSONSerialization.jsonObject(with: JSONEncoder().encode(audit)) as? [String: Any] ?? [:]
                resposta["last_render_issues"] = try Self.objetos(achadosDoRender)
                return try json(resposta)

            case "check_render":
                guard let renderizador, let idx = intArg("index"), workingPlan.transitions.indices.contains(idx) else {
                    return try json(["error": "index fora do set"])
                }
                aoInformar("Renderizando e medindo a transição #\(idx + 1)")
                let resultado = try await renderizador.conferir(transicao: idx, de: workingPlan, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Mediu a transição #\(idx + 1) (\(resultado.achados.count) achados)"))
                return try json(["index": idx, "issues": Self.objetos(resultado.achados), "warnings": resultado.avisos])

            case "list_tracks":
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Listou \(workingPlan.tracks.count) faixas"))
                return try encodeJSON(workingPlan.tracks)

            case "suggest_transitions":
                guard let idx = intArg("index"), workingPlan.transitions.indices.contains(idx),
                      let a = analise(daFaixa: idx), let b = analise(daFaixa: idx + 1) else {
                    return try json(["error": "index fora do set ou transição sem as duas análises"])
                }
                let resposta = try sugerirTransicoes(idx, a, b)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Comparou estilos para a transição #\(idx + 1)"))
                return resposta

            case "update_transition":
                guard let idx = intArg("index") else { return #"{"error":"parâmetro index obrigatório"}"# }
                if let beats = intArg("beats"), workingPlan.transitions.indices.contains(idx) {
                    let a = workingPlan.tracks[idx], b = workingPlan.tracks[idx + 1]
                    guard beats <= min(a.cueOut - a.cueIn, b.cueOut - b.cueIn) else {
                        return #"{"error":"beats excede a duração útil de uma das faixas"}"#
                    }
                }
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
                if let entrada = intArg("cue_in"), entrada < 0 { return #"{"error":"cue_in negativo"}"# }
                if let saida = intArg("cue_out"), let a = analise(daFaixa: idx), saida > a.grid.count {
                    return #"{"error":"cue_out excede a grade da faixa"}"#
                }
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
                let faixa = workingPlan.tracks[idx]
                guard atBeat >= Double(faixa.cueIn), atBeat + dur <= Double(faixa.cueOut) else {
                    return #"{"error":"efeito fora dos cues da faixa"}"#
                }
                let fx = try EffectSpec(kind: kind, atBeat: atBeat, durationBeats: dur)
                let newFX = workingPlan.tracks[idx].fx + [fx]
                workingPlan = try MixPlanEditor.editTrack(workingPlan, index: idx, fx: newFX)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "FX '\(kind.rawValue)' em t\(idx + 1) @ B\(atBeat)"))
                return try confirmacao(alvo: "track:\(faixa.id)", codigos: ["FX_NOT_RESOLVED", "SOLO_STOP_FX", "SOLO_FX_OVERLAP", "FX_OUT_OF_BOUNDS"])

            case "set_loop":
                guard let tIdx = intArg("transition_index"), let deck = stringArg("deck") else {
                    return #"{"error":"transition_index e deck obrigatórios"}"#
                }
                var req = DressRequest()
                if let atB = doubleArg("at_beat"), let lenB = doubleArg("length_beats") {
                    let lp = try LoopSpec(atBeat: atB, lengthBeats: lenB, repeats: intArg("repeats") ?? 4, mode: .rampHPF, role: deck == "a" ? .loopOut : .loopIn)
                    if deck == "a" { req.loopA = lp } else { req.loopB = lp }
                } else if obj["at_beat"] != nil || obj["length_beats"] != nil || obj["repeats"] != nil {
                    return #"{"error":"informe at_beat e length_beats juntos ou omita todos os parâmetros do loop"}"#
                } else {
                    req.clear.insert(deck == "a" ? "loop_a" : "loop_b")
                }
                workingPlan = try MixPlanEditor.editTransition(workingPlan, index: tIdx, request: req, analyses: analyses)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Loop \(deck.uppercased()) ajustado na transição #\(tIdx + 1)"))
                return try confirmacao(alvo: "transition:\(tIdx)", codigos: ["LOOP_WEAK", "LOOP_FAR"])

            case "reorder_tracks":
                guard let order = intListArg("order") else { return #"{"error":"order obrigatório"}"# }
                let n = workingPlan.tracks.count
                guard order.count == n, Set(order) == Set(0..<n) else {
                    return try json(["error": "order precisa ser uma permutação completa dos índices 0..\(n - 1)"])
                }
                let lista = (0..<n).compactMap { analise(daFaixa: $0) }
                guard lista.count == n else { return try json(["error": "há faixas sem análise; o set não pode ser remontado"]) }
                var escolhas: [Int: TransitionChoice] = [:]
                if case let .lista(itens)? = obj["choices"] {
                    for item in itens {
                        guard case let .objeto(o) = item, let t = Self.inteiro(o["transition_index"]), let saida = Self.inteiro(o["cue_out_a"]),
                              let entrada = Self.inteiro(o["cue_in_b"]), let batidas = Self.inteiro(o["beats"]) else {
                            return try json(["error": "cada item de choices precisa de transition_index, cue_out_a, cue_in_b e beats"])
                        }
                        guard workingPlan.transitions.indices.contains(t), escolhas[t] == nil else {
                            return #"{"error":"transition_index inexistente ou repetido em choices"}"#
                        }
                        let estilo: TransitionStyle? = if case let .texto(nome)? = o["style"] { TransitionStyle(rawValue: nome) } else { nil }
                        let mashup: Bool? = if case let .booleano(b)? = o["mashup"] { b } else { nil }
                        escolhas[t] = TransitionChoice(cueOutA: saida, cueInB: entrada, beats: batidas, style: estilo, mashup: mashup)
                    }
                }
                let resultado = try await remontar(order.map { lista[$0] }, escolhas: escolhas)
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Set remontado na ordem \(order)"))
                return try json(respostaDaRemontagem(resultado))

            case "read_track_analysis":
                guard let idx = intArg("index"), let a = analise(daFaixa: idx) else {
                    return try json(["error": "index fora do set ou faixa sem análise"])
                }
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Leu a análise da faixa #\(idx + 1)"))
                return try json([
                    "index": idx,
                    "file": URL(fileURLWithPath: a.file).lastPathComponent,
                    "bpm": Self.arredondar(a.grid.bpm, 100),
                    "grid_reliable": !a.gridDisagreesWithAudio,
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
                if let pendencia = pendenciaDoRemix { return try json(["error": pendencia]) }
                if let pendencia = await pendenciaDosAjudantes() { return try json(["error": pendencia]) }
                let summary = stringArg("summary") ?? "Ajustes sugeridos pela IA."
                finalSummary = summary
                toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: "Propôs plano: \(summary)"))
                return #"{"ok":true,"proposed":true}"#

            default:
                return try await executarDosRecursos(call, obj)
            }
        } catch {
            return (try? json(["error": error.localizedDescription])) ?? #"{"error":"falha ao executar ferramenta"}"#
        }
    }

    /// Remonta o set com estas faixas, nesta ordem, mantendo o master. As edições finas se perdem.
    func remontar(_ faixas: [AutoMixTrackAnalysis], escolhas: [Int: TransitionChoice] = [:]) async throws -> (plan: MixPlan, fallbacks: [(Int, String)]) {
        let r = try await planejador.planSet(analyses: faixas, options: opcoes,
                                             directives: PlanDirectives(order: faixas.map(\.file), choices: escolhas, origin: "dj"), strict: false)
        var novo = r.plan
        novo.master = workingPlan.master
        workingPlan = novo
        remontagens += 1
        analyses = novo.analisesPorFaixa(analisesOriginais, baseDir: opcoes.baseDir)
        return (novo, r.fallbacks.map { ($0.index, $0.reason) })
    }

    func respostaDaRemontagem(_ r: (plan: MixPlan, fallbacks: [(Int, String)])) -> [String: Any] {
        [
            "ok": true,
            "tracks": r.plan.tracks.map { URL(fileURLWithPath: $0.file).lastPathComponent },
            "fallbacks": r.fallbacks.map { ["transition_index": $0.0, "reason": $0.1] as [String: Any] },
        ]
    }

    private func sugerirTransicoes(_ i: Int, _ a: AutoMixTrackAnalysis, _ b: AutoMixTrackAnalysis) throws -> String {
        let plano = workingPlan
        let atual = plano.transitions[i]
        let cache = FactsCache()
        let (_, fatos) = MixPlanEditor.measureTransition(plano.tracks[i], plano.tracks[i + 1], cache.get(a), cache.get(b),
                                                        beats: atual.beats, options: opcoes)
        let recentes = plano.transitions[..<i].suffix(StyleRules.historyLength).map(\.style)
        let proximo = plano.transitions.dropFirst(i + 1).first?.style
        let auditoria = MixAuditor.audit(plan: plano, analyses: analyses).transitions[i]
        var opcoesDJ = [[String: Any]]()
        // A troca de estilo recompila as curvas e apaga loops manuais. Preserve as passagens especiais.
        if !atual.useStems && atual.loopA == nil && atual.loopB == nil {
            let estilos = StyleRules.variations(for: atual.style, facts: fatos, camelotScore: auditoria.camelotScore,
                                               options: opcoes, recent: recentes, next: proximo, hasLoop: false)
            for estilo in estilos {
                guard let candidato = try? MixPlanEditor.editTransition(plano, index: i, request: DressRequest(style: estilo),
                                                                        analyses: analyses, factsCache: cache) else { continue }
                let tr = candidato.transitions[i]
                guard tr.curves != atual.curves || tr.fxOut != atual.fxOut || tr.fxIn != atual.fxIn else { continue }
                let audit = MixAuditor.audit(plan: candidato, analyses: analyses).transitions[i]
                guard audit.score >= auditoria.score else { continue }
                opcoesDJ.append([
                    "update_transition": ["index": i, "style": estilo.rawValue] as [String: Any],
                    "audit_score": audit.score, "bass_overlap": Self.arredondar(audit.maxBassOverlap),
                    "recent_uses": recentes.filter { $0 == estilo }.count, "same_as_next": proximo == estilo,
                    "fx": [tr.fxOut, tr.fxIn].compactMap { $0?.kind.rawValue },
                ])
            }
        }
        return try json([
            "style": atual.style.rawValue, "beats": atual.beats, "audit_score": auditoria.score,
            "vocal_clash_beats": fatos.vocalClashBeats, "drop_at_swap": fatos.deliversDropB,
            "alternatives": opcoesDJ,
        ])
    }

    static func objetos(_ achados: [AuditIssue]) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(achados))
    }

    /// O `ok` de uma edição, com o que o auditor diz dela na hora, para o modelo corrigir sem esperar o `audit_mix`.
    private func confirmacao(alvo: String, codigos: Set<String>) throws -> String {
        let avisos = MixAuditor.audit(plan: workingPlan, analyses: analyses).issues.filter { $0.target == alvo && codigos.contains($0.code) }
        guard !avisos.isEmpty else { return #"{"ok":true}"# }
        return try json(["ok": true, "issues": Self.objetos(avisos)])
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let data = try JSONEncoder().encode(value)
        return String(decoding: data, as: UTF8.self)
    }
}
