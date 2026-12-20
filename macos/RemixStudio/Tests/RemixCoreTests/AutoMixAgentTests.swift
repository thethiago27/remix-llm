import Foundation
import Testing
@testable import RemixCore

private final class MockAutoMixLLMClient: AutoMixLLMClient, @unchecked Sendable {
    let providerName = "mock-gemini"
    private let lock = NSLock()
    private var step = 0
    private let turns: [TurnoDoModelo]

    init(turns: [TurnoDoModelo]) {
        self.turns = turns
    }

    func send(
        systemPrompt: String,
        messages: [AutoMixLLMMessage],
        tools: [DeclaracaoDeFerramenta]
    ) async throws -> TurnoDoModelo {
        let idx: Int = lock.withLock {
            let cur = min(step, turns.count - 1)
            step += 1
            return cur
        }
        return turns[idx]
    }
}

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

        let mock = MockAutoMixLLMClient(turns: [
            TurnoDoModelo(chamadas: [
                ChamadaDeFuncao(id: "c1", nome: "audit_mix", argumentos: [:]),
            ]),
            TurnoDoModelo(chamadas: [
                ChamadaDeFuncao(id: "c2", nome: "update_track_cues", argumentos: [
                    "index": 0,
                    "pitch_shift_semitones": 0,
                ]),
                ChamadaDeFuncao(id: "c3", nome: "update_transition", argumentos: [
                    "index": 0,
                    "style": "bass_swap",
                    "beats": 16,
                ]),
            ]),
            TurnoDoModelo(chamadas: [
                ChamadaDeFuncao(id: "c4", nome: "propose_plan", argumentos: [
                    "summary": "Corrigido pitch shift e aplicado bass_swap limpo.",
                ]),
            ]),
        ])

        let service = AutoMixReviewerService(client: mock)
        let report = try await service.review(plan: plan)
        let pending = report.pendingReview

        // Plano original intacto (cópia isolada)
        #expect(AutoMixPlanRevision.hash(of: plan) == originalRev)
        #expect(pending.baseRevision == originalRev)
        #expect(pending.proposedPlan.tracks[0].pitchShiftSemitones == 0)
        #expect(pending.proposedPlan.transitions[0].style == .bassSwap)
        #expect(pending.toolCalls.count == 4)
        #expect(pending.auditAfter.score >= pending.auditBefore.score)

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

    @Test("AutoMixSkillRetriever encontra skills DJ relevantes em pt-BR")
    func skillRetrieval() {
        let hits = AutoMixSkillRetriever.search(query: "camelot pitch_shift energia")
        #expect(!hits.isEmpty)
        #expect(hits.first?.id == "automix_harmonia_energia")

        let fxHits = AutoMixSkillRetriever.search(query: "vinyl_brake solo compasso")
        #expect(fxHits.first?.id == "automix_fx_loops")
    }
}
