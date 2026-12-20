import CryptoKit
import Foundation

/// Revisão determinística (SHA-256) de um `MixPlan`, usada para impedir sobrescrita silenciosa de edições manuais.
public enum AutoMixPlanRevision {
    public static func hash(of plan: MixPlan) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(plan) else { return "invalid" }
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
    }
}

public struct AutoMixToolCallRecord: Codable, Equatable, Sendable {
    public let name: String
    public let summary: String

    public init(name: String, summary: String) {
        self.name = name
        self.summary = summary
    }
}

/// Proposta pendente produzida pelo Revisor ou Compositor LLM, sempre sobre uma cópia isolada do plano.
public struct PendingReview: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let createdAt: Date
    public let baseRevision: String
    public let proposedPlan: MixPlan
    public let summary: String
    public let auditBefore: MixAudit
    public let auditAfter: MixAudit
    public let toolCalls: [AutoMixToolCallRecord]
    public let provider: String
    public let origin: String

    public var scoreDelta: Double { auditAfter.score - auditBefore.score }

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        baseRevision: String,
        proposedPlan: MixPlan,
        summary: String,
        auditBefore: MixAudit,
        auditAfter: MixAudit,
        toolCalls: [AutoMixToolCallRecord],
        provider: String,
        origin: String = "reviewer"
    ) {
        self.id = id
        self.createdAt = createdAt
        self.baseRevision = baseRevision
        self.proposedPlan = proposedPlan
        self.summary = summary
        self.auditBefore = auditBefore
        self.auditAfter = auditAfter
        self.toolCalls = toolCalls
        self.provider = provider
        self.origin = origin
    }
}

public enum PendingReviewError: Error, LocalizedError, Equatable, Sendable {
    case staleBaseRevision(expected: String, current: String)
    case invalidProposal(String)

    public var errorDescription: String? {
        switch self {
        case let .staleBaseRevision(expected, current):
            return "Conflito: o plano foi editado manualmente após o início da revisão (base \(expected), atual \(current)). Aplique manualmente ou execute nova revisão."
        case let .invalidProposal(msg):
            return "Proposta inválida: \(msg)"
        }
    }
}

public struct ReviewReport: Codable, Equatable, Sendable {
    public let summary: String
    public let pendingReview: PendingReview
    public let markdown: String
}

public struct ReviewHistoryEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let provider: String
    public let origin: String
    public let accepted: Bool
    public let scoreBefore: Double
    public let scoreAfter: Double
    public let summary: String
    public let markdownPath: String?
}
