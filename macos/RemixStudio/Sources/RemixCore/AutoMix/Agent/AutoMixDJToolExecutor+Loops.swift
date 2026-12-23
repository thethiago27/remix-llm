import Foundation

/// As ferramentas dos loops do Catálogo sobre as transições.
extension AutoMixDJToolExecutor {
    static let declaracoesDosLoops: [DeclaracaoDeFerramenta] = {
        let transicao: JSONValor = ["type": "integer", "minimum": 0]
        let papel: JSONValor = ["type": "string", "enum": .textos(PapelDoLoop.allCases.map(\.rawValue))]
        return [
            DeclaracaoDeFerramenta(
                nome: "search_loops",
                descricao: "Busca loops do Catálogo de Sons para pôr por cima de uma transição, já filtrados pelo andamento e ordenados pelo tom das duas "
                    + "faixas. Tags e query só reordenam. Devolve metadados: id, nome, papel, compassos, esticamento, semitons sugeridos e compatibilidade.",
                parametros: [
                    "type": "object",
                    "properties": [
                        "transition_index": transicao, "role": papel,
                        "tags": ["type": "array", "items": ["type": "string"], "description": "Ex.: House, Dark, Shaker."],
                        "query": ["type": "string"], "limit": ["type": "integer", "minimum": 1, "maximum": 12],
                    ],
                    "required": ["transition_index"],
                ]),
            DeclaracaoDeFerramenta(
                nome: "add_loop_layer",
                descricao: "Põe um loop do Catálogo por cima de uma transição, na grade do set e seguindo a rampa de andamento. start_beat conta do começo da "
                    + "janela (negativo começa antes, sobre a faixa que sai); a camada pode passar até \(LoopLayer.margem) batidas de cada lado. Até "
                    + "\(LoopLayer.maximoPorTransicao) por transição.",
                parametros: [
                    "type": "object",
                    "properties": [
                        "transition_index": transicao, "sound_id": ["type": "string"], "role": papel,
                        "start_beat": ["type": "integer", "description": "Múltiplo de 4."],
                        "beats": ["type": "integer", "minimum": 4, "description": "Múltiplo de 4."],
                        "gain_db": ["type": "number", "description": "De -24 a 6; 0 já é um nível de apoio, abaixo das faixas."],
                        "semitones": ["type": "integer", "description": "Sem ele, a transposição sugerida pela busca."],
                        "fade_in_beats": ["type": "integer", "minimum": 0], "fade_out_beats": ["type": "integer", "minimum": 0],
                    ],
                    "required": ["transition_index", "sound_id", "start_beat", "beats"],
                ]),
            DeclaracaoDeFerramenta(nome: "remove_loop_layer", descricao: "Tira a camada `layer_index` (a posição em `layers` do inspect_plan).",
                                   parametros: ["type": "object", "properties": ["layer_index": ["type": "integer", "minimum": 0]], "required": ["layer_index"]]),
        ]
    }()

    func executarDosLoops(_ call: ChamadaDeFuncao, _ obj: ObjetoJSON) async throws -> String? {
        guard let sons else { return nil }
        func texto(_ k: String) -> String? { if case .texto(let t)? = obj[k] { t } else { nil } }
        func anotar(_ resumo: String) { toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: resumo)) }
        let transicao = Self.inteiro(obj["transition_index"]) ?? -1
        let papel = texto("role").flatMap(PapelDoLoop.init(rawValue:))
        switch call.nome {
        case "search_loops":
            guard workingPlan.transitions.indices.contains(transicao) else { return try json(["error": "transition_index fora do set"]) }
            var tags: [String] = []
            if case .lista(let itens)? = obj["tags"] { tags = itens.prefix(8).compactMap { if case .texto(let t) = $0 { String(t.prefix(40)) } else { nil } } }
            let achados = sons.buscar(transicao: transicao, plano: workingPlan, papel: papel, tags: tags, consulta: String((texto("query") ?? "").prefix(120)),
                                      limite: Self.inteiro(obj["limit"]) ?? 5)
            anotar("Buscou loops para a transição #\(transicao + 1) (\(achados.count))")
            return try json(["transition_beats": workingPlan.transitions[transicao].beats, "loops": achados.map { a -> [String: Any] in
                var o: [String: Any] = [
                    "sound_id": a.recurso.id, "name": a.recurso.nome, "role": a.papel.rawValue, "bars": a.recurso.compassos, "semitones": a.semitons,
                    "stretch": [Self.arredondar(a.esticamento.a), Self.arredondar(a.esticamento.b)], "tags": TagsDeSom.doRecurso(a.recurso),
                ]
                if let c = a.compatibilidade { o["harmony"] = ["outgoing": Self.arredondar(c.a), "incoming": Self.arredondar(c.b)] }
                return o
            }])

        case "add_loop_layer":
            guard opcoes.allowLoops else { return try json(["error": "os loops estão desligados neste set"]) }
            guard workingPlan.transitions.indices.contains(transicao) else { return try json(["error": "transition_index fora do set"]) }
            let id = texto("sound_id") ?? ""
            guard let achado = sons.buscar(transicao: transicao, plano: workingPlan, papel: papel, limite: 1, somente: id).first
                    ?? sons.buscar(transicao: transicao, plano: workingPlan, limite: 1, somente: id).first else {
                return try json(["error": "esse som não existe no Catálogo ou não cabe no andamento da transição: use um id de search_loops"])
            }
            let camada = LoopLayer(
                soundID: id, name: achado.recurso.nome, sha256: SonsDoSet.sha256(achado.recurso), transition: transicao,
                startBeat: Self.inteiro(obj["start_beat"]) ?? 0, beats: Self.inteiro(obj["beats"]) ?? 0, role: achado.papel,
                gainDB: obj["gain_db"]?.comoNumero ?? 0, semitones: Self.inteiro(obj["semitones"]) ?? achado.semitons,
                fadeInBeats: Self.inteiro(obj["fade_in_beats"]) ?? 0, fadeOutBeats: Self.inteiro(obj["fade_out_beats"]) ?? 0)
            var candidato = workingPlan
            candidato.layers.append(camada)
            try candidato.validate()
            workingPlan = candidato
            anotar("Pôs o loop \(achado.recurso.nome) na transição #\(transicao + 1)")
            return try json(["ok": true, "layer_index": candidato.layers.count - 1, "semitones": camada.semitones, "role": camada.role.rawValue])

        case "remove_loop_layer":
            guard let i = Self.inteiro(obj["layer_index"]), workingPlan.layers.indices.contains(i) else { return try json(["error": "layer_index fora do plano"]) }
            let camada = workingPlan.layers.remove(at: i)
            anotar("Tirou o loop \(camada.name)")
            return #"{"ok":true}"#

        default:
            return nil
        }
    }
}
