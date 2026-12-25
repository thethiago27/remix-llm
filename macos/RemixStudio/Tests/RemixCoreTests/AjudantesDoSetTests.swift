import Foundation
import Testing
@testable import RemixCore

// Os ajudantes da montagem do set (design de 24/12/2026), offline: um roteiro por papel no lugar do modelo.

private func analises() throws -> [AutoMixTrackAnalysis] {
    try zip(1...5, ["8A", "9A", "10A", "9A", "8A"]).map { i, tom in
        try makeSyntheticAnalysis(file: "/m/t\(i).wav", bpm: 123 + Double(i), key: try MusicalKey.parse(tom), beats: 192, energy: 0.4 + Double(i) / 20)
    }
}

/// Segura as respostas do modelo até o teste liberar.
private actor Portao {
    private var aberto = false
    func abrir() { aberto = true }
    func passar() async throws {
        while !aberto { try await Task.sleep(for: .milliseconds(5)) }
    }
}

private struct TransporteComPortao: TransporteGemini {
    let tipo: TipoDeTransporte = .interactions
    let portao: Portao
    let dentro: TransporteRoteirizado
    func enviar(_ requisicao: RequisicaoAoModelo, chave: String) async throws -> TurnoDoModelo {
        try await portao.passar()
        return try await dentro.enviar(requisicao, chave: chave)
    }
}

private struct Mesa {
    let portao = Portao()
    let transporte: TransporteRoteirizado
    let equipe: EquipeDeAjudantes
    let executor: AutoMixDJToolExecutor
    let base: MixPlan

    init(direcao: String = "", limites: LimitesDosAjudantes = .padrao, _ roteiro: @escaping @Sendable (RequisicaoAoModelo, Int) throws -> TurnoDoModelo) async throws {
        let lista = try analises()
        base = try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan
        transporte = TransporteRoteirizado(roteiro)
        let provedor = try ProvedorDJ.gemini(transporte: TransporteComPortao(portao: portao, dentro: transporte), cofre: CofreDeChavesEmMemoria(chaveInicial: "k"))
        equipe = EquipeDeAjudantes(provedor: provedor, limites: limites, direcao: direcao)
        var recursos = RecursosDoDJ()
        recursos.equipe = equipe
        executor = AutoMixDJToolExecutor(plan: base, analyses: Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) }), opcoes: PlanOptions(),
                                         recursos: recursos)
    }

    func chamar(_ nome: String, _ args: JSONValor = [:]) async -> String {
        await executor.execute(ChamadaDeFuncao(id: UUID().uuidString, nome: nome, argumentos: args))
    }

    func transicoes(_ i: Int...) async -> String {
        await chamar("spawn_helper", ["role": "transitions", "task": "suavize", "transitions": .lista(i.map { .inteiro(Int64($0)) })])
    }
}

/// Muda a duração da transição e propõe.
private func encurtar(_ i: Int, _ batidas: Int) -> @Sendable (RequisicaoAoModelo, Int) throws -> TurnoDoModelo {
    { r, n in
        String(describing: r.entradas).contains("function_result")
            ? Turnos.chamadas([("propose_plan", ["summary": "mais curta"])], numero: n)
            : Turnos.chamadas([("update_transition", ["index": .inteiro(Int64(i)), "beats": .inteiro(Int64(batidas))])], numero: n)
    }
}

private let semAchados: @Sendable (RequisicaoAoModelo, Int) throws -> TurnoDoModelo = { _, n in
    Turnos.chamadas([("report_findings", ["findings": [], "summary": "Segue a Direção."])], numero: n)
}

@Suite("Ajudantes do set")
struct AjudantesDoSetTests {
    @Test("spawn_helper volta antes de o ajudante terminar; o plano só muda com apply_proposal, e uma vez")
    func propostaAplicada() async throws {
        let m = try await Mesa(encurtar(1, 4))
        #expect(await m.transicoes(1).contains(#""helper_id":"h1""#))
        #expect(await m.equipe.rodando == 1)
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("ainda rodando"))
        #expect(await m.chamar("apply_proposal", ["helper_id": "h1"]).contains("error"))
        await m.portao.abrir()
        let r = await m.chamar("wait_helpers", ["mode": "all"])
        #expect(r.contains("mais curta") && r.contains(#""beats":4"#), "\(r)")
        #expect(m.executor.workingPlan == m.base)

        #expect(await m.chamar("apply_proposal", ["helper_id": "h1"]).contains(#""ok":true"#))
        #expect(m.executor.workingPlan.transitions[1].beats == 4)
        var resto = m.executor.workingPlan
        resto.transitions[1] = m.base.transitions[1]
        #expect(resto == m.base, "só a passagem da tarefa mudou")
        #expect(await m.chamar("apply_proposal", ["helper_id": "h1"]).contains("já foi aplicada"))
    }

    @Test("a proposta é recusada se a passagem mudou ou as faixas se separaram, e não aplica pela metade")
    func propostaVelha() async throws {
        let m = try await Mesa { r, n in
            String(describing: r.entradas).contains("function_result")
                ? Turnos.chamadas([("propose_plan", ["summary": "ok"])], numero: n)
                : Turnos.chamadas([("update_transition", ["index": 0, "beats": 4]), ("update_transition", ["index": 2, "beats": 4])], numero: n)
        }
        await m.portao.abrir()
        _ = await m.transicoes(0, 2)
        _ = await m.chamar("wait_helpers", ["mode": "all"])
        #expect(await m.chamar("update_transition", ["index": 2, "beats": 6]).contains("ok"))
        let antes = m.executor.workingPlan
        #expect(await m.chamar("apply_proposal", ["helper_id": "h1"]).contains("mudou desde"))
        #expect(m.executor.workingPlan == antes)
        #expect(await m.chamar("reorder_tracks", ["order": [0, 2, 4, 1, 3]]).contains("ok"))
        #expect(await m.chamar("apply_proposal", ["helper_id": "h1"]).contains("vizinhas"))
    }

    @Test("a proposta acha a passagem pelo par de faixas quando o índice muda")
    func indiceNovo() async throws {
        let m = try await Mesa(encurtar(1, 4))
        var depois = m.base
        depois.transitions[1].beats = 4
        let proposta = PropostaDeTransicoes(antes: m.base, depois: depois, transicoes: [1])
        // o set sem a primeira faixa: a passagem 1 vira a 0
        let menor = MixPlan(tracks: Array(m.base.tracks.dropFirst()), transitions: Array(m.base.transitions.dropFirst()), master: m.base.master)
        let r = try proposta.aplicada(em: menor)
        #expect(r.indices == [0] && r.plano.transitions[0].beats == 4 && r.plano.transitions[1] == menor.transitions[1])
    }

    @Test("as vagas, a passagem repetida e o gasto comum são respeitados, e a reserva não usada volta")
    func limites() async throws {
        let m = try await Mesa(limites: LimitesDosAjudantes(simultaneos: 3, chamadas: 37), encurtar(0, 4))
        #expect(await m.transicoes(0).contains("helper_id"))
        #expect(await m.transicoes(0).contains("já está trabalhando"))
        #expect(await m.transicoes(9).contains("fora do set"))
        #expect(await m.transicoes(1).contains("helper_id"))
        #expect(await m.transicoes(2).contains("helper_id"))
        #expect(await m.transicoes(3).contains("o máximo"))
        await m.portao.abrir()
        _ = await m.chamar("wait_helpers", ["mode": "all"])
        // 3 × 12 reservadas não deixariam lugar para mais 12
        #expect(await m.transicoes(3).contains("helper_id"))
        _ = await m.chamar("wait_helpers", ["mode": "all"])
        let e = await m.equipe.estado
        #expect(e.chamadas == m.transporte.requisicoes.count && e.chamadas <= e.limite)

        let curto = try await Mesa(limites: LimitesDosAjudantes(simultaneos: 3, chamadas: 10), encurtar(0, 4))
        #expect(await curto.transicoes(0).contains("restam 10"))
    }

    @Test("cada papel só vê as ferramentas dele, e Transições não edita passagem de fora da tarefa")
    func ferramentas() async throws {
        let m = try await Mesa { r, n in
            if r.ferramentas.contains(where: { $0.nome == "report_findings" }) { return try semAchados(r, n) }
            return String(describing: r.entradas).contains("function_result")
                ? Turnos.chamadas([("propose_plan", ["summary": "nada"])], numero: n)
                : Turnos.chamadas([("update_transition", ["index": 3, "beats": 4]), ("reorder_tracks", ["order": [4, 3, 2, 1, 0]])], numero: n)
        }
        await m.portao.abrir()
        _ = await m.transicoes(0)
        _ = await m.chamar("spawn_helper", ["role": "critic", "task": "confira"])
        let r = await m.chamar("wait_helpers", ["mode": "all"])
        #expect(r.contains("nada a aplicar"), "\(r)")
        let nomes = m.transporte.requisicoes.map { Set($0.ferramentas.map(\.nome)) }
        let critico = try #require(nomes.first { $0.contains("report_findings") })
        let transicoes = try #require(nomes.first { !$0.contains("report_findings") })
        #expect(critico.isDisjoint(with: ["update_transition", "reorder_tracks", "propose_plan", "spawn_helper"]))
        #expect(transicoes.isDisjoint(with: ["update_track_cues", "add_track_fx", "reorder_tracks", "spawn_helper"]))
        #expect(await m.chamar("spawn_helper", ["role": "remixer", "task": "x"]).contains("error"), "sem remixes, o papel não existe")
    }

    @Test("com Direção, o Crítico é cobrado uma vez; depois da crítica o plano passa, e uma nova ordem deixa um aviso")
    func critico() async throws {
        let m = try await Mesa(direcao: "terminar no pico", semAchados)
        await m.portao.abrir()
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("critic"))
        _ = await m.chamar("spawn_helper", ["role": "critic", "task": "confira"])
        while await m.equipe.rodando > 0 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("não leu"))
        #expect(await m.chamar("wait_helpers").contains("findings"))
        #expect(String(describing: m.transporte.requisicoes[0].entradas).contains("terminar no pico"))
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("proposed"))
        #expect(m.executor.avisosDosAjudantes.isEmpty)
        _ = await m.chamar("reorder_tracks", ["order": [4, 3, 2, 1, 0]])
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("proposed"))
        #expect(m.executor.avisosDosAjudantes.count == 1)
    }

    @Test("um Crítico que falha, ou que não cabe no gasto, não trava a montagem")
    func criticoFalho() async throws {
        struct Queda: Error {}
        let m = try await Mesa(direcao: "calmo") { _, _ in throw Queda() }
        await m.portao.abrir()
        _ = await m.chamar("spawn_helper", ["role": "critic", "task": "confira"])
        #expect(await m.chamar("wait_helpers").contains(#""status":"failed""#))
        #expect(await m.equipe.retratos.first?.estado == .falhou)
        #expect(await m.chamar("propose_plan", ["summary": "x"]).contains("proposed"))
        #expect(m.executor.avisosDosAjudantes.count == 1)

        let sem = try await Mesa(direcao: "calmo", limites: LimitesDosAjudantes(simultaneos: 3, chamadas: 0), semAchados)
        #expect(await sem.chamar("propose_plan", ["summary": "x"]).contains("proposed"))
    }

    @Test("encerrar cancela quem roda, espera o fim e registra cada ajudante uma vez; ninguém nasce depois")
    func encerrar() async throws {
        let m = try await Mesa(encurtar(0, 4))
        _ = await m.transicoes(0)
        _ = await m.transicoes(1)
        #expect(await m.chamar("cancel_helper", ["helper_id": "h2"]).contains("cancelled"))
        await m.executor.encerrarTrabalho()
        await m.executor.encerrarTrabalho()
        #expect(await m.equipe.rodando == 0)
        #expect(await m.equipe.retratos.allSatisfy { $0.estado == .cancelado })
        #expect(m.executor.toolCalls.filter { $0.name.hasPrefix("helper:") }.count == 2)
        #expect(await m.transicoes(2).contains("já terminou"))
        #expect(m.transporte.requisicoes.isEmpty)
    }

    @Test("a montagem inteira com ajudantes, e sem eles as ferramentas e a instrução de antes")
    func montagem() async throws {
        let lista = try analises()
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan
        let porArquivo = Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) })
        let doPrincipal = Protegido(0)
        let transporte = TransporteRoteirizado { r, n in
            guard r.ferramentas.contains(where: { $0.nome == "spawn_helper" }) else { return try semAchados(r, n) }
            let passos: [(String, JSONValor)] = [("spawn_helper", ["role": "critic", "task": "confira"]), ("wait_helpers", [:]),
                                                 ("propose_plan", ["summary": "Pronto."])]
            return Turnos.chamadas([passos[doPrincipal.mudar { $0 += 1; return $0 - 1 }]], numero: n)
        }
        let provedor = try ProvedorDJ.gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "k"))
        var recursos = RecursosDoDJ()
        recursos.equipe = EquipeDeAjudantes(provedor: provedor, direcao: "calmo")
        let com = try await AutoMixReviewerService(provedor: provedor).montar(base: base, analyses: porArquivo, opcoes: PlanOptions(), direcao: "calmo", recursos: recursos)
        #expect(com.summary == "Pronto.")
        #expect(com.pendingReview.toolCalls.contains { $0.name == "helper:critic" })
        #expect(transporte.requisicoes[0].instrucaoDeSistema.contains("spawn_helper"))

        let sozinho = TransporteRoteirizado(turnos: [Turnos.chamadas([("propose_plan", ["summary": "Só."])], numero: 1)])
        _ = try await AutoMixReviewerService(provedor: .gemini(transporte: sozinho, cofre: CofreDeChavesEmMemoria(chaveInicial: "k")))
            .montar(base: base, analyses: porArquivo, opcoes: PlanOptions(), direcao: "calmo")
        #expect(sozinho.requisicoes[0].ferramentas.map(\.nome) == AutoMixDJToolExecutor.declarations.map(\.nome))
        #expect(!sozinho.requisicoes[0].instrucaoDeSistema.contains("spawn_helper"))
    }

    @Test("no Claude Code, wait_helpers devolve running antes do limite da chamada")
    func esperaCurta() async throws {
        let m = try await Mesa(encurtar(0, 4))
        m.executor.esperaMaxima = .milliseconds(20)
        _ = await m.transicoes(0)
        #expect(await m.chamar("wait_helpers").contains(#""status":"running""#))
        await m.executor.encerrarTrabalho()
    }

    @Test("um ajudante no Claude Code só enxerga as ferramentas do papel, devolve a proposta e conta as chamadas")
    func peloClaudeCode() async throws {
        let lista = try analises()
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan
        let sim = ClaudeCodeSimulado(passos: [.chamadas([("update_transition", ["index": 1, "beats": 4])]), .chamadas([("propose_plan", ["summary": "Curta."])])])
        let provedor = ProvedorDJ.claudeCode(modelo: .sonnet, executavel: URL(fileURLWithPath: "/opt/claude-simulado/claude"), executor: sim, ambiente: [:])
        var recursos = RecursosDoDJ()
        let equipe = EquipeDeAjudantes(provedor: provedor, direcao: "")
        recursos.equipe = equipe
        let e = AutoMixDJToolExecutor(plan: base, analyses: Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) }), opcoes: PlanOptions(), recursos: recursos)
        func chamar(_ nome: String, _ args: JSONValor) async -> String { await e.execute(ChamadaDeFuncao(id: "x", nome: nome, argumentos: args)) }
        _ = await chamar("spawn_helper", ["role": "transitions", "task": "encurte", "transitions": [1]])
        #expect(await chamar("wait_helpers", ["mode": "all"]).contains("Curta."))
        #expect(await chamar("apply_proposal", ["helper_id": "h1"]).contains("ok"))
        #expect(e.workingPlan.transitions[1].beats == 4)
        #expect(!sim.registro.ferramentas.contains("reorder_tracks") && sim.registro.ferramentas.contains("update_transition"))
        #expect(sim.registro.argv.firstIndex(of: "--max-turns").map { sim.registro.argv[$0 + 1] } == "12")
        #expect(await equipe.estado.chamadas == 2)
    }

    @Test("opções e ajustes gravados antes dos ajudantes abrem com o padrão")
    func arquivosAntigos() throws {
        let opcoes = try JSONDecoder().decode(OpcoesDoSet.self, from: Data("{}".utf8))
        #expect(opcoes.allowHelpers)
        var ajustes = try JSONDecoder().decode(AjustesDaQualidade.self, from: Data("{}".utf8))
        #expect(ajustes.ajudantes == .padrao)
        ajustes.ajudantes.chamadas = 40
        #expect(try JSONDecoder().decode(AjustesDaQualidade.self, from: JSONEncoder().encode(ajustes)).ajudantes.chamadas == 40)
    }
}
