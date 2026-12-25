import Foundation

/// As ferramentas com que o principal chama e recolhe os ajudantes, e a entrega do Crítico.
extension AutoMixDJToolExecutor {
    // MARK: Declarações

    static let declaracaoDosAchados = DeclaracaoDeFerramenta(
        nome: "report_findings",
        descricao: "Entrega a crítica e encerra o seu trabalho. Lista vazia quando o set segue a Direção.",
        parametros: [
            "type": "object",
            "properties": [
                "findings": ["type": "array", "items": [
                    "type": "object",
                    "properties": [
                        "target": ["type": "string"], "severity": ["type": "string", "enum": ["alta", "media", "baixa"]],
                        "direction": ["type": "string"], "actual": ["type": "string"], "suggestion": ["type": "string"],
                    ],
                    "required": ["target", "severity", "direction", "actual", "suggestion"],
                ]],
                "summary": ["type": "string"],
            ],
            "required": ["findings", "summary"],
        ])

    static func declaracoesDosAjudantes(comRemixes: Bool) -> [DeclaracaoDeFerramenta] {
        let papeis = PapelDoAjudante.allCases.filter { comRemixes || $0 != .remixador }
        var propriedades: [(String, JSONValor)] = [
            ("role", ["type": "string", "enum": .textos(papeis.map(\.rawValue))]),
            ("task", ["type": "string", "description": "O que ele deve fazer, com o objetivo e o que não pode mudar. Ele só sabe isto, a Direção e o plano atual."]),
            ("transitions", ["type": "array", "items": ["type": "integer", "minimum": 0],
                             "description": "Só em transitions: os índices das passagens que ele pode mudar."]),
        ]
        if comRemixes {
            propriedades += [
                ("library_index", ["type": "integer", "minimum": 0, "description": "Só em remixer: o library_index de list_library."]),
                ("style", ["type": "string", "enum": .textos(PlanejadorPorRegras.estilos), "description": "Só em remixer."]),
                ("bpm", ["type": "number", "description": "Só em remixer: entre 0,8 e 1,25 vez o BPM da faixa; de 0,9 a 1,12 a voz soa melhor."]),
                ("disable_flags", ["type": "array", "items": ["type": "string"], "description": "Só em remixer, opcional: ids de remix_options a desligar."]),
                ("sound_ids", ["type": "array", "items": ["type": "string"], "description": "Só em remixer, opcional: ids de sons do Catálogo."]),
            ]
        }
        let id: JSONValor = ["type": "object", "properties": ["helper_id": ["type": "string"]], "required": ["helper_id"]]
        return [
            DeclaracaoDeFerramenta(
                nome: "spawn_helper",
                descricao: "Cria um ajudante e volta na hora, com o helper_id: continue trabalhando e leia o resultado com wait_helpers. Nada do que ele faz muda "
                    + "o plano sozinho.",
                parametros: ["type": "object", "properties": .objeto(ObjetoJSON(propriedades.map { (chave: $0.0, valor: $0.1) })), "required": ["role", "task"]]),
            DeclaracaoDeFerramenta(nome: "list_helpers", descricao: "O estado de cada ajudante e as chamadas de modelo já gastas por todos.", parametros: nil),
            DeclaracaoDeFerramenta(
                nome: "wait_helpers",
                descricao: "Espera os ajudantes e devolve os resultados ainda não lidos. mode any (o padrão) volta com o primeiro; all espera todos. Se voltar "
                    + "status running, chame de novo.",
                parametros: ["type": "object", "properties": ["mode": ["type": "string", "enum": ["any", "all"]]]]),
            DeclaracaoDeFerramenta(nome: "apply_proposal", descricao: "Aplica no plano a proposta de um ajudante transitions, inteira. É recusada se uma das passagens "
                + "mudou ou deixou de existir.", parametros: id),
            DeclaracaoDeFerramenta(nome: "cancel_helper", descricao: "Cancela um ajudante que está rodando.", parametros: id),
        ]
    }

    // MARK: Limites dos ajudantes

    /// Por que um ajudante de Transições não pode fazer esta edição; `nil` se pode.
    func foraDaTarefa(_ nome: String, _ obj: ObjetoJSON) -> String? {
        guard papel == .transicoes else { return nil }
        let indice: Int?
        switch nome {
        case "update_transition": indice = Self.inteiro(obj["index"])
        case "set_loop", "add_loop_layer": indice = Self.inteiro(obj["transition_index"])
        case "remove_loop_layer":
            indice = Self.inteiro(obj["layer_index"]).flatMap { workingPlan.layers.indices.contains($0) ? workingPlan.layers[$0].transition : nil }
        default: return nil
        }
        guard let indice, !transicoesDaTarefa.contains(indice) else { return nil }
        return "a transição \(indice) não é da sua tarefa; você cuida de \(transicoesDaTarefa.sorted().map(String.init).joined(separator: ", "))"
    }

    /// Por que o principal ainda não pode propor o plano. O Crítico é cobrado uma vez por sessão, e só com uma Direção para conferir.
    func pendenciaDosAjudantes() async -> String? {
        guard let equipe else { return nil }
        let rodando = await equipe.rodando
        if rodando > 0 { return "\(rodando) ajudante(s) ainda rodando: use wait_helpers ou cancel_helper antes de propor o plano" }
        if await equipe.temResultadoNovo { return "há resultados de ajudantes que você não leu: chame wait_helpers antes de propor o plano" }
        guard !equipe.direcao.isEmpty, remontagemCriticada != remontagens else { return nil }
        if !cobrouCritico {
            cobrouCritico = true
            if await equipe.semSaldo(.critico) == nil {
                return "o Crítico ainda não conferiu esta ordem contra a Direção: crie um ajudante critic, leia os achados e proponha de novo"
            }
        }
        avisosDosAjudantes.append("O Crítico não conferiu a versão final deste set.")
        return nil
    }

    /// Cancela os ajudantes no fim da sessão e guarda no histórico o que cada um fez.
    func encerrarAjudantes() async {
        guard let equipe else { return }
        let fora = await equipe.encerrar()
        guard !ajudantesNoHistorico else { return }
        ajudantesNoHistorico = true
        if !fora.isEmpty { avisosDosAjudantes.append("Propostas de ajudantes não aplicadas: \(fora.map(\.tarefa).joined(separator: "; ")).") }
        for r in await equipe.retratos {
            let motivo = r.etapa.isEmpty ? "" : " (\(r.etapa))"
            toolCalls.append(AutoMixToolCallRecord(name: "helper:\(r.papel.rawValue)",
                                                   summary: "\(r.papel.rotulo), \(r.tarefa): \(r.estado.rawValue)\(motivo), \(r.chamadas) chamadas"))
        }
    }

    // MARK: Execução

    func executarDosAjudantes(_ call: ChamadaDeFuncao, _ obj: ObjetoJSON) async throws -> String? {
        func texto(_ k: String) -> String { if case .texto(let t)? = obj[k] { t } else { "" } }
        if call.nome == "report_findings" { return try receberAchados(obj, resumo: texto("summary")) }
        guard let equipe else { return nil }
        func anotar(_ resumo: String) { toolCalls.append(AutoMixToolCallRecord(name: call.nome, summary: resumo)) }

        switch call.nome {
        case "spawn_helper":
            guard let papel = PapelDoAjudante(rawValue: texto("role")) else { return try json(["error": "role inválido"]) }
            let id: String
            switch papel {
            case .remixador: id = try await criarRemixador(equipe, obj, tarefa: texto("task"))
            case .transicoes: id = try await criarTransicoes(equipe, obj, tarefa: texto("task"))
            case .critico: id = try await criarCritico(equipe, tarefa: texto("task"))
            }
            anotar("Chamou o ajudante \(papel.rotulo) (\(id))")
            return try json(["ok": true, "helper_id": id])

        case "list_helpers":
            let e = await equipe.estado
            return try json(["helpers": e.ajudantes.map(Self.retrato), "model_calls": e.chamadas, "model_calls_limit": e.limite])

        case "wait_helpers":
            if await equipe.vazia { return try json(["error": "não há ajudantes: crie um com spawn_helper"]) }
            let todos = texto("mode") == "all"
            let limite = esperaMaxima.map { ContinuousClock.now + $0 }
            while !Task.isCancelled {
                let rodando = await equipe.rodando
                if rodando == 0 { break }
                if !todos, await equipe.temResultadoNovo { break }
                if let limite, ContinuousClock.now >= limite {
                    return try json(["status": "running", "running": rodando, "next": "chame wait_helpers"])
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            try Task.checkCancellation()
            let entregas = await equipe.recolher()
            let resultados = try entregas.map(entregar)
            return try json(["results": resultados, "running": await equipe.rodando])

        case "apply_proposal":
            let id = texto("helper_id")
            let r = try await equipe.proposta(id).aplicada(em: workingPlan)
            workingPlan = r.plano
            await equipe.marcarAplicada(id)
            anotar("Aplicou a proposta de \(id) (\(r.indices.map { "#\($0 + 1)" }.joined(separator: ", ")))")
            return try json(["ok": true, "transitions": r.indices])

        case "cancel_helper":
            let id = texto("helper_id")
            guard await equipe.cancelar(id) else { return try json(["error": "\(id) não está rodando"]) }
            anotar("Cancelou o ajudante \(id)")
            return #"{"ok":true,"cancelled":true}"#

        default:
            return nil
        }
    }

    private static func retrato(_ r: RetratoDoAjudante) -> [String: Any] {
        ["helper_id": r.id, "role": r.papel.rawValue, "task": r.tarefa, "status": r.estado.rawValue, "step": r.etapa, "model_calls": r.chamadas]
    }

    /// O resultado de um ajudante para o principal. Um remix entra na biblioteca desta sessão aqui, na fila de chamadas dela.
    private func entregar(_ e: EquipeDeAjudantes.Entrega) throws -> [String: Any] {
        var o: [String: Any] = ["helper_id": e.retrato.id, "role": e.retrato.papel.rawValue, "status": e.retrato.estado.rawValue]
        switch e.resultado {
        case .remix(let remix, let motivo):
            o["remix"] = try JSONSerialization.jsonObject(with: Data(try guardar(remix, ferramenta: "spawn_helper", motivo: motivo).utf8))
        case .proposta(let p, let resumo):
            o["summary"] = resumo
            o["changes"] = p.passagens.map { p -> [String: Any] in
                ["from": URL(fileURLWithPath: p.par.saindo).lastPathComponent, "to": URL(fileURLWithPath: p.par.entrando).lastPathComponent,
                 "style": p.depois.style.rawValue, "beats": p.depois.beats, "previous_style": p.antes.transicao.style.rawValue,
                 "previous_beats": p.antes.transicao.beats, "loop_layers": p.camadas.map(\.name)]
            }
            o["next"] = p.passagens.isEmpty ? "nada a aplicar" : "apply_proposal aplica as mudanças"
        case .critica(let achados, let resumo, let remontagem):
            remontagemCriticada = remontagem
            o["summary"] = resumo
            o["findings"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(achados))
            if achados.contains(where: { $0.severity == "alta" }) { o["next"] = "corrija ou explique no resumo cada achado alta" }
        case .falha(let motivo):
            o["error"] = motivo
            if e.retrato.papel == .critico { cobrouCritico = true }
        case .cancelado:
            if e.retrato.papel == .critico { cobrouCritico = true }
        }
        return o
    }

    private func receberAchados(_ obj: ObjetoJSON, resumo: String) throws -> String {
        guard papel == .critico, case .lista(let itens)? = obj["findings"] else { return try json(["error": "findings obrigatório"]) }
        let dados = Data(EscritorJSON.escrever(.lista(itens), indentacao: nil).utf8)
        achadosDoCritico = try JSONDecoder().decode([AchadoDoCritico].self, from: dados)
        finalSummary = resumo
        return #"{"ok":true}"#
    }

    // MARK: Os papéis

    private func pedido(_ tarefa: String, direcao: String) -> String {
        let sim = { (b: Bool) in b ? "sim" : "não" }
        return """
        Tarefa: \(tarefa)
        Direção do usuário: \(direcao.isEmpty ? "nenhuma" : direcao)
        Opções do set: arco \(opcoes.energyArc.rawValue), modo \(opcoes.mixMode.rawValue), criatividade \(opcoes.creativity.rawValue), \
        stems \(sim(opcoes.useStems)), loops \(sim(opcoes.allowLoops)), cortes \(sim(opcoes.allowCuts)), mashups \(sim(opcoes.allowMashups)).
        """
    }

    private func nomes(_ i: Int) -> String {
        let nome = { (k: Int) in (URL(fileURLWithPath: self.workingPlan.tracks[k].file).lastPathComponent as NSString).deletingPathExtension }
        return "\(nome(i)) → \(nome(i + 1))"
    }

    private func criarTransicoes(_ equipe: EquipeDeAjudantes, _ obj: ObjetoJSON, tarefa: String) async throws -> String {
        guard case .lista(let itens)? = obj["transitions"], !itens.isEmpty else { throw AutoMixDomainError.invalidValue("transitions é obrigatório neste papel") }
        let indices = Set(itens.compactMap(Self.inteiro)).sorted()
        guard indices.allSatisfy(workingPlan.transitions.indices.contains) else { throw AutoMixDomainError.invalidValue("transitions tem um índice fora do set") }
        let (plano, analises, opcoes) = (workingPlan, analisesOriginais, self.opcoes)
        let recursos = RecursosDoDJ(sons: sons, renderizador: renderizador, achadosDoRender: achadosDoRender)
        let passagens = indices.map { "\($0): \(nomes($0))" }.joined(separator: "\n")
        let texto = pedido(tarefa, direcao: equipe.direcao) + "\nSuas passagens (índice: faixas):\n" + passagens
        return try await equipe.criar(.transicoes, tarefa: indices.map(nomes).joined(separator: ", "),
                                      pares: Set(indices.map { ParDeFaixas(plano, $0) })) { c in
            let executor = AutoMixDJToolExecutor(plan: plano, analyses: analises, opcoes: opcoes, recursos: recursos, papel: .transicoes,
                                                 transicoesDaTarefa: Set(indices), aoInformar: c.aoInformar)
            let r = try await c.rodar(executor, .transicoes, pedido: texto, recursos: recursos)
            return .proposta(PropostaDeTransicoes(antes: plano, depois: executor.workingPlan, transicoes: indices), resumo: r.summary)
        }
    }

    private func criarCritico(_ equipe: EquipeDeAjudantes, tarefa: String) async throws -> String {
        let (plano, analises, opcoes, remontagem) = (workingPlan, analisesOriginais, self.opcoes, remontagens)
        let recursos = RecursosDoDJ(renderizador: renderizador, achadosDoRender: achadosDoRender)
        let remixes = biblioteca.filter { $0.remixOf != nil }.map { "- \($0.filename): \($0.remixBrief ?? "sem pedido")" }
        let texto = pedido(tarefa, direcao: equipe.direcao) + (remixes.isEmpty ? "" : "\nRemixes na biblioteca:\n" + remixes.joined(separator: "\n"))
        return try await equipe.criar(.critico, tarefa: "o set contra a Direção") { c in
            let executor = AutoMixDJToolExecutor(plan: plano, analyses: analises, opcoes: opcoes, recursos: recursos, papel: .critico, aoInformar: c.aoInformar)
            let r = try await c.rodar(executor, .critico, pedido: texto, recursos: recursos)
            guard let achados = executor.achadosDoCritico else { throw AutoMixDomainError.invalidValue("o Crítico terminou sem entregar os achados") }
            return .critica(achados, resumo: r.summary, remontagem: remontagem)
        }
    }

    private func criarRemixador(_ equipe: EquipeDeAjudantes, _ obj: ObjetoJSON, tarefa: String) async throws -> String {
        guard let remixador else { throw AutoMixDomainError.invalidValue("os remixes estão desligados neste set") }
        let (faixa, pedidoDoRemix) = (try itemDaBiblioteca(obj), try pedidoDeRemix(obj, brief: tarefa))
        let (plano, analises, opcoes, itens) = (workingPlan, analisesOriginais, self.opcoes, biblioteca)
        let texto = pedido(tarefa, direcao: equipe.direcao)
        let alvo = "\(faixa.filename), \(pedidoDoRemix.estilo) \(String(format: "%g", pedidoDoRemix.bpm))"
        return try await equipe.criar(.remixador, tarefa: alvo) { c in
            let bancada = try await remixador.abrir(faixa, pedidoDoRemix, aoInformar: c.aoInformar)
            do {
                try Task.checkCancellation()
                let executor = AutoMixDJToolExecutor(plan: plano, analyses: analises, opcoes: opcoes,
                                                     recursos: RecursosDoDJ(biblioteca: itens, remixador: remixador), papel: .remixador, aoInformar: c.aoInformar)
                executor.bancada = bancada
                let r = try await c.rodar(executor, .remixador, pedido: texto + "\n\n" + bancada.instrucoes(orcamento: c.orcamento), recursos: RecursosDoDJ())
                if let remix = executor.ultimoRemix { return .remix(remix, motivo: tarefa) }
                // parou sem finish_remix: o melhor plano registrado ainda vale
                guard await bancada.melhorPlano() != nil else {
                    throw AutoMixDomainError.invalidValue("o Remixador terminou sem um plano válido. \(r.summary)")
                }
                return .remix(try await remixador.terminar(bancada, aoInformar: c.aoInformar), motivo: tarefa)
            } catch {
                await remixador.descartar(bancada)
                throw error
            }
        }
    }
}

private extension EquipeDeAjudantes.Contato {
    /// Uma sessão do provedor com o executor e o papel do ajudante.
    func rodar(_ executor: AutoMixDJToolExecutor, _ papel: PapelDoAjudante, pedido: String, recursos: RecursosDoDJ) async throws -> ReviewReport {
        try await provedor.executar(SessaoDJ(plano: executor.workingPlan, analises: executor.analisesOriginais, modo: .ajudante(papel, pedido: pedido),
                                             opcoes: executor.opcoes, orcamento: orcamento, recursos: recursos, executorPronto: executor,
                                             aoChamarModelo: aoChamarModelo, aoInformar: aoInformar))
    }
}
