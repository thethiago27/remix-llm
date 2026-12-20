import Foundation

/// Base de conhecimento DJ/AutoMix em pt-BR (separada de `Recursos/Skills/manifesto.json` para não quebrar testes existentes).
public struct AutoMixSkillDoc: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let tags: [String]
    public let content: String
}

public enum AutoMixSkillRetriever {
    public static let catalog: [AutoMixSkillDoc] = [
        AutoMixSkillDoc(
            id: "automix_transicoes",
            title: "Estilos de Transição DJ (Motor v2)",
            tags: ["transição", "bass_swap", "eq_blend", "filter_sweep", "echo_out", "drop_swap", "stem_vocal_bridge"],
            content: """
            - `bass_swap`: troca de graves em compasso/frase com EQ LR4 (padrão para beatmatch eletrônico).
            - `eq_blend`: blend longo (32+ batidas) quando TIV >= 0.70 e ambas as faixas têm groove estável.
            - `filter_sweep`: varredura DJ Color FX (HPF saindo, LPF entrando) para diferenças moderadas de BPM ou baixa percussão.
            - `echo_out`: saída limpa por delay beat-synced (3/4 ou 1/2 batida) para evitar choque vocal ou grande diferença de BPM.
            - `drop_swap` / `riser_drop_swap`: entrega o drop de B no ponto de troca (`swap_beat`).
            - `vinyl_brake_cut` / `backspin_cut`: apenas como `fx_out` de transição curta; NUNCA usar em zona solo.
            - `stem_vocal_bridge` / `vocal_mashup_a`: mantém a voz de A sobre o instrumental de B quando Demucs/stems estão disponíveis.
            - Evite 3 transições seguidas com o mesmo estilo fora do modo `subtle`.
            """
        ),
        AutoMixSkillDoc(
            id: "automix_harmonia_energia",
            title: "Harmonia Camelot, Tonnetz e Arco de Energia",
            tags: ["camelot", "tom", "energia", "arco", "pitch_shift", "bpm", "sequenciamento"],
            content: """
            - Compatibilidade Camelot: mesmo código (1.0), relativa A↔B (0.94), ±1 passo (0.92), +2 energy boost (0.80).
            - Prefira `pitch_shift_semitones` em {-1, 0, +1}; acima de ±1 pode gerar artefatos audíveis de formantes.
            - Sempre cheque modulação (`key_segments`) antes de concluir que uma transição está em choque harmônico.
            - Arcos de energia: `warmup_peak_cooldown`, `ascending`, `club_peak`, `chill`, `keep_order`.
            - Em BPM muito distantes (>9% stretch cost), reduza duração da transição ou use `echo_out`/`filter_sweep`.
            """
        ),
        AutoMixSkillDoc(
            id: "automix_fx_loops",
            title: "Segurança de FX Solo, Loops e Alinhamento de Compasso",
            tags: ["fx", "loop", "solo", "compasso", "alinhamento", "vinyl_brake", "noise_riser"],
            content: """
            - Todo `cue_in`, `cue_out` e corte interno (`BeatCut`) deve alinhar ao downbeat/compasso (múltiplo de `beats_per_bar + downbeat_phase`).
            - FX e loops solo devem permanecer estritamente dentro de `[cue_in + tr_in .. cue_out - tr_out]`.
            - Proibidos em solo: `vinyl_brake`, `backspin`, `echo_out`, `spiral_echo` (silenciam o sinal seco).
            - Camadas seguras em solo: `noise_riser` e `sub_drop`.
            - Mantenha solo mínimo >= 12 batidas para cada faixa respirar antes da próxima virada.
            """
        ),
    ]

    public static func search(query: String, limit: Int = 3) -> [AutoMixSkillDoc] {
        let q = query.lowercased()
        let tokens = q.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
        guard !tokens.isEmpty else { return Array(catalog.prefix(limit)) }
        let scored = catalog.map { doc -> (AutoMixSkillDoc, Int) in
            let tagsHay = doc.tags.joined(separator: " ").lowercased()
            let bodyHay = (doc.id + " " + doc.title + " " + doc.content).lowercased()
            let score = tokens.reduce(0) { acc, t in
                acc + (tagsHay.contains(t) ? 3 : 0) + (bodyHay.contains(t) ? 1 : 0)
            }
            return (doc, score)
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        return scored.isEmpty ? Array(catalog.prefix(limit)) : Array(scored.prefix(limit).map(\.0))
    }
}

/// Persistência atômica do histórico de revisões (JSON + relatório Markdown).
public final class ReviewStorage: @unchecked Sendable {
    public let directory: URL
    public var historyURL: URL { directory.appendingPathComponent("review_history.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func loadHistory() -> [ReviewHistoryEntry] {
        guard let data = try? Data(contentsOf: historyURL),
              let items = try? JSONDecoder().decode([ReviewHistoryEntry].self, from: data) else {
            return []
        }
        return items
    }

    public func record(review: PendingReview, accepted: Bool, markdown: String) throws -> ReviewHistoryEntry {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let mdName = "review_\(review.id.prefix(8)).md"
        let mdURL = directory.appendingPathComponent(mdName)
        try Data(markdown.utf8).write(to: mdURL, options: .atomic)

        let entry = ReviewHistoryEntry(
            id: review.id, timestamp: review.createdAt, provider: review.provider,
            origin: review.origin, accepted: accepted,
            scoreBefore: review.auditBefore.score, scoreAfter: review.auditAfter.score,
            summary: review.summary, markdownPath: mdURL.path
        )
        var list = loadHistory()
        list.insert(entry, at: 0)
        let data = try JSONEncoder().encode(list)
        try data.write(to: historyURL, options: .atomic)
        return entry
    }
}

/// Serviço unificado do Revisor e Compositor LLM (opera sobre cópia isolada com detecção de conflito).
public final class AutoMixReviewerService: @unchecked Sendable {
    private let client: any AutoMixLLMClient
    private let maxTurns: Int

    public init(client: any AutoMixLLMClient, maxTurns: Int = 8) {
        self.client = client
        self.maxTurns = max(1, maxTurns)
    }

    public func review(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        userPrompt: String = "Revise este set DJ corrigindo os problemas encontrados pelo auditor.",
        origin: String = "reviewer"
    ) async throws -> ReviewReport {
        let baseRev = AutoMixPlanRevision.hash(of: plan)
        let auditBefore = MixAuditor.audit(plan: plan, analyses: analyses)
        let executor = AutoMixDJToolExecutor(plan: plan, analyses: analyses)

        let skillContext = AutoMixSkillRetriever.search(query: userPrompt + " " + auditBefore.issues.map(\.code).joined(separator: " "))
            .map { "## \($0.title)\n\($0.content)" }
            .joined(separator: "\n\n")

        let systemPrompt = """
        Você é um DJ e engenheiro de masterização especialista no motor AutoMix v2.
        Use as ferramentas fornecidas para auditar e melhorar o plano de mixagem.
        Nunca invente valores fora dos limites. Quando terminar, chame `propose_plan` com um resumo curto em pt-BR.

        \(skillContext)
        """

        var messages: [AutoMixLLMMessage] = [
            AutoMixLLMMessage(
                role: .user,
                text: "\(userPrompt)\nNota inicial do auditor: \(String(format: "%.1f", auditBefore.score))/100 (\(auditBefore.issues.count) issues)."
            )
        ]

        var finalText = ""
        for _ in 0..<maxTurns {
            try Task.checkCancellation()
            let turn = try await client.send(systemPrompt: systemPrompt, messages: messages, tools: AutoMixDJToolExecutor.declarations)
            if !turn.texto.isEmpty { finalText = turn.texto }
            if turn.chamadas.isEmpty { break }
            var proposed = false
            for call in turn.chamadas {
                let result = executor.execute(call)
                messages.append(AutoMixLLMMessage(role: .toolResult, text: result, toolCallID: call.id, toolName: call.nome))
                if call.nome == "propose_plan" { proposed = true }
            }
            if proposed { break }
        }

        let auditAfter = MixAuditor.audit(plan: executor.workingPlan, analyses: analyses)
        let summary = executor.finalSummary ?? (finalText.isEmpty ? "Revisão concluída." : finalText)
        let pending = PendingReview(
            baseRevision: baseRev,
            proposedPlan: executor.workingPlan,
            summary: summary,
            auditBefore: auditBefore,
            auditAfter: auditAfter,
            toolCalls: executor.toolCalls,
            provider: client.providerName,
            origin: origin
        )
        let md = Self.renderMarkdown(pending)
        return ReviewReport(summary: summary, pendingReview: pending, markdown: md)
    }

    public func compose(
        plan: MixPlan,
        analyses: [String: AutoMixTrackAnalysis] = [:],
        direction: String
    ) async throws -> ReviewReport {
        try await review(
            plan: plan,
            analyses: analyses,
            userPrompt: "Atue como Compositor DJ e reestruture o set seguindo a direção criativa: \(direction)",
            origin: "composer"
        )
    }

    /// Aplica uma revisão pendente **apenas** se o plano atual ainda corresponder à revisão base (evita sobrescrever edições manuais).
    public static func applyPendingReview(_ pending: PendingReview, currentPlan: MixPlan) throws -> MixPlan {
        let currentRev = AutoMixPlanRevision.hash(of: currentPlan)
        guard currentRev == pending.baseRevision else {
            throw PendingReviewError.staleBaseRevision(expected: pending.baseRevision, current: currentRev)
        }
        try pending.proposedPlan.validate()
        return pending.proposedPlan
    }

    public static func renderMarkdown(_ p: PendingReview) -> String {
        var lines = [
            "# Relatório AutoMix (\(p.origin) · \(p.provider))",
            "",
            "- **Nota antes:** \(String(format: "%.1f", p.auditBefore.score))/100 (\(p.auditBefore.issues.count) issues)",
            "- **Nota depois:** \(String(format: "%.1f", p.auditAfter.score))/100 (\(p.auditAfter.issues.count) issues)",
            "- **Delta:** \(String(format: "%+.1f", p.scoreDelta))",
            "- **Revisão base:** `\(p.baseRevision)`",
            "",
            "## Resumo",
            p.summary,
            "",
            "## Ações executadas",
        ]
        for tc in p.toolCalls { lines.append("- `\(tc.name)`: \(tc.summary)") }
        return lines.joined(separator: "\n") + "\n"
    }
}
