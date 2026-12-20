import Foundation
import Testing
@testable import RemixCore

private func analisesDeTeste() throws -> [AutoMixTrackAnalysis] {
    [
        try makeSyntheticAnalysis(file: "/m/t1.wav", bpm: 124, key: try MusicalKey.parse("8A"), beats: 192, energy: 0.45, dropBeat: 64),
        try makeSyntheticAnalysis(file: "/m/t2.wav", bpm: 125, key: try MusicalKey.parse("9A"), beats: 192, energy: 0.70, dropBeat: 48),
        try makeSyntheticAnalysis(file: "/m/t3.wav", bpm: 126, key: try MusicalKey.parse("10A"), beats: 192, energy: 0.55),
    ]
}

private func porArquivo(_ lista: [AutoMixTrackAnalysis]) -> [String: AutoMixTrackAnalysis] {
    Dictionary(uniqueKeysWithValues: lista.map { ($0.file, $0) })
}

private func objeto(_ texto: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(texto.utf8)) as? [String: Any])
}

@Suite("AutoMix Planejador do Set")
struct AutoMixPlanejadorDoSetTests {
    @Test("O Automático usa o Gemini v2 com chave dele, senão a Meta, nunca o Claude Code, e sem chave fica nas regras")
    func automatico() {
        #expect(PlanejadorDoSet.automatico.resolvido(temChaveGemini: true, temChaveMeta: true) == .geminiV2)
        #expect(PlanejadorDoSet.automatico.resolvido(temChaveGemini: false, temChaveMeta: true) == .meta)
        #expect(PlanejadorDoSet.automatico.resolvido(temChaveGemini: false, temChaveMeta: false) == nil)
        for escolhido in [PlanejadorDoSet.geminiV2, .meta, .claudeCode] {
            #expect(escolhido.resolvido(temChaveGemini: false, temChaveMeta: false) == escolhido)
        }
        #expect(PlanejadorDoSet.allCases.map(\.rawValue) == ["automatico", "gemini-v2", "meta", "claude-code"])
    }

    @Test("A escolha do planejador faz ida e volta no set.json, e um set antigo abre com o Automático e as opções do master")
    func persistencia() throws {
        let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let master = try AutoMixMasterConfig(energyArc: .ascending, mixMode: .quickMix, creativity: .subtle)
        let plano = MixPlan(tracks: [t1], transitions: [], master: master)

        let antigo = AutoMixSetProject(nome: "Antigo", plan: plano)
        let json = String(decoding: try JSONEncoder().encode(antigo), as: UTF8.self)
        #expect(!json.contains("planejador") && !json.contains("opcoesDoPlanejador"))
        let lido = try JSONDecoder().decode(AutoMixSetProject.self, from: Data(json.utf8))
        #expect(lido.planejador == nil)
        #expect(lido.opcoesEfetivas == OpcoesDoSet(energyArc: .ascending, mixMode: .quickMix, creativity: .subtle))

        let opcoes = OpcoesDoSet(energyArc: .chill, useStems: true, allowCuts: false)
        let novo = AutoMixSetProject(nome: "Novo", plan: plano, planejador: .geminiV2, modeloGemini: "gemini-x", nivelGemini: .high,
                                     direcao: "terminar no pico", opcoesDoPlanejador: opcoes)
        let volta = try JSONDecoder().decode(AutoMixSetProject.self, from: JSONEncoder().encode(novo))
        #expect(volta == novo)
        #expect(volta.opcoesEfetivas == opcoes)
        #expect(volta.opcoesEfetivas.planOptions().allowCuts == false)
    }

    @Test("A análise de uma faixa é achada pelo arquivo relativo à pasta do set ou pelo nome, e entra no índice com o id da faixa")
    func analiseDaFaixa() throws {
        let a = try makeSyntheticAnalysis(file: "/sets/abc/audio/x.wav", bpm: 124, key: try MusicalKey.parse("8A"))
        let faixa = try TrackEntry(id: "faixa_1", file: "audio/x.wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let analises = ["id-da-biblioteca": a]
        #expect(MixPlan.analise(de: faixa, em: analises, baseDir: URL(fileURLWithPath: "/sets/abc")) == a)
        #expect(MixPlan.analise(de: faixa, em: analises, baseDir: nil) == a)
        let indice = MixPlan(tracks: [faixa], transitions: []).analisesPorFaixa(analises, baseDir: URL(fileURLWithPath: "/sets/abc"))
        #expect(indice["faixa_1"] == a && indice["audio/x.wav"] == a)
    }

    @Test("reorder_tracks remonta o set pelo planejador (o mesmo set que ele monta nessa ordem) e devolve as escolhas recusadas")
    func reordenarPeloPlanejador() async throws {
        let lista = try analisesDeTeste()
        let planejador = AutoMixPlannerV2()
        let base = try await planejador.planSet(analyses: lista, options: PlanOptions()).plan
        let executor = AutoMixDJToolExecutor(plan: base, analyses: porArquivo(lista), opcoes: PlanOptions())
        let ordem = [2, 1, 0]
        let resposta = try objeto(await executor.execute(ChamadaDeFuncao(id: "r1", nome: "reorder_tracks", argumentos: [
            "order": .lista(ordem.map { .inteiro(Int64($0)) }),
            "choices": [["transition_index": 0, "cue_out_a": 5000, "cue_in_b": 0, "beats": 16]],
        ])))
        #expect(resposta["ok"] as? Bool == true)
        let recusadas = try #require(resposta["fallbacks"] as? [[String: Any]])
        #expect(recusadas.first?["transition_index"] as? Int == 0)

        let arquivos = ordem.map { base.tracks[$0].file }
        #expect(executor.workingPlan.tracks.map(\.file) == arquivos)
        let esperado = try await planejador.planSet(analyses: lista, options: PlanOptions(), directives: PlanDirectives(order: arquivos), strict: false).plan
        #expect(executor.workingPlan.transitions == esperado.transitions)
        for (i, tr) in executor.workingPlan.transitions.enumerated() {
            #expect(tr.fromID == executor.workingPlan.tracks[i].id && tr.toID == executor.workingPlan.tracks[i + 1].id)
        }

        let invalida = try objeto(await executor.execute(ChamadaDeFuncao(id: "r2", nome: "reorder_tracks", argumentos: ["order": [0, 0, 1]])))
        #expect(invalida["error"] != nil)
    }

    @Test("read_track_analysis lê a análise da faixa e pair_compatibility ordena os vizinhos do melhor para o pior")
    func leituraECompatibilidade() async throws {
        let lista = try analisesDeTeste()
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan
        let executor = AutoMixDJToolExecutor(plan: base, analyses: porArquivo(lista), opcoes: PlanOptions())

        let analise = try objeto(await executor.execute(ChamadaDeFuncao(id: "a", nome: "read_track_analysis", argumentos: ["index": 0])))
        let primeira = try #require(lista.first { $0.file == base.tracks[0].file })
        #expect(analise["key"] as? String == primeira.key.camelot)
        #expect(analise["beats"] as? Int == primeira.grid.count)
        #expect((analise["sections"] as? [Any])?.count == primeira.sections.count)
        #expect(analise["cue_in_candidates"] != nil && analise["has_stems"] != nil)

        let pares = try objeto(await executor.execute(ChamadaDeFuncao(id: "p", nome: "pair_compatibility", argumentos: ["index": 0])))
        let candidatos = try #require(pares["candidates"] as? [[String: Any]])
        #expect(candidatos.count == 2)
        #expect(!candidatos.contains { $0["index"] as? Int == 0 })
        let totais = candidatos.compactMap { $0["total"] as? Double }
        #expect(totais == totais.sorted(by: >) && totais.allSatisfy { (0...1).contains($0) })

        let fora = try objeto(await executor.execute(ChamadaDeFuncao(id: "x", nome: "read_track_analysis", argumentos: ["index": 9])))
        #expect(fora["error"] != nil)
    }

    @Test("A montagem pelo modelo parte do set das regras, segue a Direção e devolve o set refeito")
    func montagemPeloModelo() async throws {
        let lista = try analisesDeTeste()
        let base = try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan
        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("read_track_analysis", ["index": 0]), ("pair_compatibility", ["index": 0])], numero: 1),
            Turnos.chamadas([("reorder_tracks", ["order": [2, 1, 0]])], numero: 2),
            Turnos.chamadas([("propose_plan", ["summary": "Invertido para terminar calmo."])], numero: 3),
        ])
        let service = AutoMixReviewerService(provedor: try .gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "k")))
        let informado = Protegido<[String]>([])
        let report = try await service.montar(base: base, analyses: porArquivo(lista), opcoes: PlanOptions(), direcao: "terminar calmo") { info in
            informado.mudar { $0.append(info) }
        }
        #expect(report.pendingReview.origin == "planejador")
        #expect(report.pendingReview.proposedPlan.tracks.map(\.file) == [2, 1, 0].map { base.tracks[$0].file })
        #expect(report.summary == "Invertido para terminar calmo.")
        try report.pendingReview.proposedPlan.validate()

        let primeira = try #require(transporte.requisicoes.first)
        #expect(primeira.instrucaoDeSistema.contains("reorder_tracks") && primeira.instrucaoDeSistema.contains("set base"))
        #expect(String(describing: primeira.entradas).contains("Direção: terminar calmo"))
        #expect(primeira.ferramentas.contains { $0.nome == "read_track_analysis" } && primeira.ferramentas.contains { $0.nome == "pair_compatibility" })
        #expect(informado.mudar { $0 }.contains("reorder_tracks"))
    }
}

@Suite("AutoMix Planejador do Set no Claude Code")
struct AutoMixPlanejadorDoSetClaudeCodeTests {
    private let executavel = URL(fileURLWithPath: "/opt/claude-simulado/claude")

    private func base() async throws -> ([AutoMixTrackAnalysis], MixPlan) {
        let lista = try analisesDeTeste()
        return (lista, try await AutoMixPlannerV2().planSet(analyses: lista, options: PlanOptions()).plan)
    }

    @Test("O Claude Code monta o set pelas ferramentas de DJ do servidor MCP local, na assinatura e sem as variáveis de chave")
    func montaPeloClaudeCode() async throws {
        let (lista, plano) = try await base()
        let sim = ClaudeCodeSimulado(passos: [
            .chamadas([("read_track_analysis", ["index": 0]), ("reorder_tracks", ["order": [2, 1, 0]])]),
            .chamadas([("propose_plan", ["summary": "Invertido pelo Claude."])]),
        ])
        let provedor = ProvedorDJ.claudeCode(modelo: .sonnet, executavel: executavel, executor: sim,
                                             ambiente: ["PATH": "/usr/bin", "ANTHROPIC_API_KEY": "sk-nao-pode-ir"])
        #expect(provedor.nome == "claude-code" && provedor.rotulo == "claude sonnet")
        let report = try await AutoMixReviewerService(provedor: provedor)
            .montar(base: plano, analyses: porArquivo(lista), opcoes: PlanOptions(), direcao: "terminar calmo")

        #expect(report.pendingReview.origin == "planejador" && report.pendingReview.provider == "claude-code")
        #expect(report.pendingReview.proposedPlan.tracks.map(\.file) == [2, 1, 0].map { plano.tracks[$0].file })
        // o propose_plan fecha a sessão: o processo é encerrado antes de anotar a resposta, e o resumo dele prova que rodou
        #expect(report.summary == "Invertido pelo Claude.")
        #expect(sim.registro.chamadas.map(\.nome) == ["read_track_analysis", "reorder_tracks"])
        #expect(Set(sim.registro.ferramentas) == Set(AutoMixDJToolExecutor.declarations.map(\.nome)))
        #expect(sim.registro.entrada.contains("Direção: terminar calmo"))
        #expect(sim.registro.sistema.contains("set base") && sim.registro.sistema.contains(SessaoDoClaudeCode.prefixo + "propose_plan"))
        #expect(sim.registro.ambiente["ANTHROPIC_API_KEY"] == nil)
        #expect(sim.registro.argv.contains("--max-turns"))
    }

    @Test("Fora da assinatura ou com ferramentas de fora do app, a sessão do set falha e não devolve set")
    func garantiasDeIsolamento() async throws {
        let (lista, plano) = try await base()
        for sim in [ClaudeCodeSimulado(passos: [.chamadas([("reorder_tracks", ["order": [2, 1, 0]])])], origemDaChave: "ANTHROPIC_API_KEY"),
                    ClaudeCodeSimulado(passos: [.chamadas([("reorder_tracks", ["order": [2, 1, 0]])])], ferramentasExtras: ["Bash"])] {
            let service = AutoMixReviewerService(provedor: .claudeCode(executavel: executavel, executor: sim, ambiente: [:]))
            await #expect(throws: ErroDoClaudeCode.self) {
                _ = try await service.montar(base: plano, analyses: porArquivo(lista), opcoes: PlanOptions(), direcao: "")
            }
            #expect(!sim.registro.chamadas.contains { $0.nome == "reorder_tracks" && !$0.resposta.contains("encerrada") && !$0.resposta.contains("parou") })
        }
    }

    @Test("O teto de chamadas de modelo vira o --max-turns e encerra o set com o que já foi feito; o login é conferido antes")
    func orcamentoELogin() async throws {
        let (lista, plano) = try await base()
        var orcamento = OrcamentoV2()
        orcamento.chamadasDeModelo = 1
        let sim = ClaudeCodeSimulado(passos: [.chamadas([("reorder_tracks", ["order": [2, 1, 0]])]), .chamadas([("propose_plan", ["summary": "x"])])])
        let report = try await AutoMixReviewerService(provedor: .claudeCode(executavel: executavel, executor: sim, ambiente: [:]), orcamento: orcamento)
            .montar(base: plano, analyses: porArquivo(lista), opcoes: PlanOptions(), direcao: "")
        let argv = sim.registro.argv
        #expect(argv.firstIndex(of: "--max-turns").map { argv[$0 + 1] } == "1")
        #expect(!sim.registro.chamadas.contains { $0.nome == "propose_plan" })
        #expect(report.pendingReview.proposedPlan.tracks.map(\.file) == [2, 1, 0].map { plano.tracks[$0].file })

        struct SemLogin: Error {}
        let semLogin = ClaudeCodeSimulado(passos: [.texto("nada")])
        let service = AutoMixReviewerService(provedor: .claudeCode(executavel: executavel, executor: semLogin, ambiente: [:],
                                                                   conferirAntes: { throw SemLogin() }))
        await #expect(throws: SemLogin.self) {
            _ = try await service.montar(base: plano, analyses: porArquivo(lista), opcoes: PlanOptions(), direcao: "")
        }
        #expect(semLogin.registro.sessoes == 0)
    }
}
