import Foundation
import Testing
@testable import RemixCore

@Suite("AutoMix Agent (Revisor & Compositor LLM)")
struct AutoMixAgentTests {
    @Test("Revisor executa ferramentas em cópia isolada, melhora nota, detecta conflito de revisão e persiste histórico")
    func reviewerIsolationConflictAndPersistence() async throws {
        let badFX = try EffectSpec(kind: .vinylBrake, atBeat: 20, durationBeats: 2)
        let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 64, pitchShiftSemitones: 2, fx: [badFX])
        let t2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 125, key: "9A", lufs: -12, cueIn: 0, cueOut: 64)
        let tr = try TransitionSpec(
            fromID: "t1", toID: "t2", style: .crossfade, beats: 16, tempoRamp: .constant,
            curves: .equalPower(points: 9)
        )
        let plan = MixPlan(tracks: [t1, t2], transitions: [tr])
        let originalRev = AutoMixPlanRevision.hash(of: plan)

        let transporte = TransporteRoteirizado(turnos: [
            Turnos.chamadas([("audit_mix", [:])], numero: 1),
            Turnos.chamadas([
                ("update_track_cues", ["index": 0, "pitch_shift_semitones": 0]),
                ("update_transition", ["index": 0, "style": "bass_swap", "beats": 16]),
            ], numero: 2),
            Turnos.chamadas([("propose_plan", ["summary": "Corrigido pitch shift e aplicado bass_swap limpo."])], numero: 3),
        ])
        let provedor = try ProvedorDJ.gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "chave-de-teste"))
        let service = AutoMixReviewerService(provedor: provedor)
        let report = try await service.review(plan: plan)
        let pending = report.pendingReview

        // Plano original intacto (cópia isolada)
        #expect(AutoMixPlanRevision.hash(of: plan) == originalRev)
        #expect(pending.baseRevision == originalRev)
        #expect(pending.proposedPlan.tracks[0].pitchShiftSemitones == 0)
        #expect(pending.proposedPlan.transitions[0].style == .bassSwap)
        #expect(pending.toolCalls.count == 4)
        #expect(pending.auditAfter.score >= pending.auditBefore.score)

        // A conversa é a do planejador v2: o histórico inteiro vai em cada requisição (store=false), com o turno do modelo
        // (as chamadas) antes dos resultados, e a chave vem do cofre.
        let requisicoes = transporte.requisicoes
        #expect(requisicoes.count == 3)
        #expect(transporte.chaves.allSatisfy { $0 == "chave-de-teste" })
        #expect(requisicoes.allSatisfy { !$0.guardarNoServidor })
        let tipos = requisicoes[1].entradas.map { $0["type"]?.texto ?? "" }
        let chamada = tipos.firstIndex(of: "function_call")
        let resultado = tipos.firstIndex(of: "function_result")
        #expect(chamada != nil && resultado != nil && chamada! < resultado!)
        #expect(requisicoes[0].instrucaoDeSistema.contains("propose_plan"))

        // Aplicação limpa funciona
        let applied = try AutoMixReviewerService.applyPendingReview(pending, currentPlan: plan)
        #expect(applied.tracks[0].pitchShiftSemitones == 0)

        // Edição concorrente dispara conflito (nunca sobrescreve silenciosamente)
        let concurrentlyEdited = try MixPlanEditor.editTrack(plan, index: 0, gainDB: -1.5)
        #expect(throws: PendingReviewError.self) {
            _ = try AutoMixReviewerService.applyPendingReview(pending, currentPlan: concurrentlyEdited)
        }

        // Persistência JSON + Markdown
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("automix_rev_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let storage = ReviewStorage(directory: dir)
        let entry = try storage.record(review: pending, accepted: true, markdown: report.markdown)
        #expect(entry.accepted == true)
        #expect(storage.loadHistory().count == 1)
        if let mdPath = entry.markdownPath {
            let md = try String(contentsOfFile: mdPath, encoding: .utf8)
            #expect(md.contains("bass_swap"))
        }
    }

    @Test("Sem orçamento de chamadas, o revisor para e devolve a cópia sem enviar mais nada")
    func respeitaOrcamento() async throws {
        let t1 = try TrackEntry(id: "t1", file: "/m/1.wav", bpm: 124, key: "8A", lufs: -12, cueIn: 0, cueOut: 64)
        let t2 = try TrackEntry(id: "t2", file: "/m/2.wav", bpm: 125, key: "9A", lufs: -12, cueIn: 0, cueOut: 64)
        let tr = try TransitionSpec(fromID: "t1", toID: "t2", style: .crossfade, beats: 16, tempoRamp: .constant, curves: .equalPower(points: 9))
        let plan = MixPlan(tracks: [t1, t2], transitions: [tr])
        let transporte = TransporteRoteirizado { _, n in Turnos.chamadas([("audit_mix", [:])], numero: n + 1) }
        var orcamento = OrcamentoV2()
        orcamento.chamadasDeModelo = 2
        let service = AutoMixReviewerService(provedor: try .gemini(transporte: transporte, cofre: CofreDeChavesEmMemoria(chaveInicial: "k")),
                                             orcamento: orcamento)
        let report = try await service.review(plan: plan)
        #expect(transporte.requisicoes.count == 2)
        #expect(report.pendingReview.proposedPlan == plan)
    }

    @Test("O conhecimento de DJ vem da skill do catálogo, vira trechos do RAG local, e a busca acha o trecho certo")
    func conhecimentoDJ() async throws {
        let trechos = ConhecimentoDJ.trechos()
        let ancoras = Set(trechos.map(\.ancora))
        #expect(ancoras.isSuperset(of: ["estilos-de-transicao", "harmonia-e-energia", "zona-solo-efeitos-e-loops"]), "\(ancoras)")
        #expect(trechos.allSatisfy { $0.fonte == "mixagem-de-set-dj" })
        let catalogo = try CatalogoDeSkills.carregarDoBundle()
        #expect(catalogo.skills.contains { $0.id == ConhecimentoDJ.skill })

        let contexto = await ConhecimentoDJ.contexto(para: "camelot pitch_shift energia", limite: 1)
        #expect(contexto.contains("Camelot"))
        let fx = await ConhecimentoDJ.contexto(para: "vinyl_brake solo compasso", limite: 1)
        #expect(fx.contains("zona solo"))
    }
}

@Suite("Ferramentas DJ atrás do servidor MCP local")
struct FerramentasDJNoMCPTests {
    private func sessao() throws -> (SessaoDJDoClaudeCode, ProcessadorMCP) {
        let t1 = try TrackEntry(id: "a", file: "/m/a.wav", bpm: 120, key: "8A", cueIn: 0, cueOut: 64)
        let t2 = try TrackEntry(id: "b", file: "/m/b.wav", bpm: 122, key: "9A", cueIn: 0, cueOut: 64)
        let tr = try TransitionSpec(fromID: "a", toID: "b", style: .crossfade, beats: 16)
        let executor = AutoMixDJToolExecutor(plan: MixPlan(tracks: [t1, t2], transitions: [tr]))
        let sessao = SessaoDJDoClaudeCode(executor: executor, limites: AutoMixReviewerService.orcamentoPadrao, aoParar: { _ in }, aoAtivar: {},
                                          aoInformar: { _ in })
        return (sessao, ProcessadorMCP(ferramentas: sessao))
    }

    @Test("tools/list expõe exatamente as ferramentas DJ, e tools/call roda uma delas sobre a cópia do plano")
    func listaECall() async throws {
        let (_, mcp) = try sessao()
        let lista = try #require(await mcp.processar(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#).corpo)
        for nome in AutoMixDJToolExecutor.declarations.map(\.nome) { #expect(lista.contains("\"\(nome)\"")) }
        #expect(!lista.contains("registrar_plano"))

        let chamada = try #require(await mcp.processar(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"audit_mix","arguments":{}}}"#).corpo)
        #expect(chamada.contains(#""isError": false"#))
        #expect(chamada.contains("score"))
    }

    @Test("ferramenta de remix é desconhecida no servidor DJ, e propose_plan para a sessão")
    func desconhecidaEPropose() async throws {
        let (sessao, mcp) = try sessao()
        let estranha = try #require(await mcp.processar(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"registrar_plano","arguments":{}}}"#).corpo)
        #expect(estranha.contains("Ferramenta desconhecida"))
        _ = await mcp.processar(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"propose_plan","arguments":{"summary":"ok"}}}"#)
        #expect(await sessao.parada == .verificado)
        let depois = try #require(await mcp.processar(#"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"audit_mix","arguments":{}}}"#).corpo)
        #expect(depois.contains(#""isError": true"#))
    }
}
