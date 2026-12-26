import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Inspirado em `MAFlow.ResponseJudging`, `MAFlow.OnDeviceResponseJudge(budget:isEnabled:)` e `MAFlowValidator.BounceLedger`:
// executa duas auditorias semânticas binárias sobre o texto bruto retornado pelo LLM quando ele encerra um turno sem mutação:
//   1. `alegaTrabalhoConcluido(_:)` (`claimsCompletedWork`) — detecta alucinação de execução fantasma (afirma ter registrado/editado o plano sem chamar ferramenta mutante).
//   2. `recusaComoNaoSuportado(_:)` (`declinesAsUnsupported`) — detecta recusa falsa quando existem ferramentas/skills capazes de cumprir o pedido.
// Respeita orçamento explícito de latência (`orcamentoDeLatencia: Duration`) com degradação determinística offline.

public protocol JuizDeResposta: Sendable {
    var orcamentoDeLatencia: Duration { get }
    func alegaTrabalhoConcluido(_ textoBruto: String) async -> Bool
    func recusaComoNaoSuportado(_ textoBruto: String) async -> Bool
}

extension JuizDeResposta {
    /// Só para a resposta final sem plano. A conclusão tem precedência sobre a recusa.
    func motivoDeRejeicao(_ texto: String) async throws -> RegistroDeRejeicoes.Motivo? {
        try Task.checkCancellation()
        let conclusao = await alegaTrabalhoConcluido(texto)
        try Task.checkCancellation()
        if conclusao { return .conclusaoFantasma }
        let recusa = await recusaComoNaoSuportado(texto)
        try Task.checkCancellation()
        return recusa ? .recusaFalsa : nil
    }
}

/// Controle de ciclos de rejeição/retry ("bounces") por sessão (`MAFlowValidator.BounceLedger`).
public struct RegistroDeRejeicoes: Sendable, Equatable {
    public enum Motivo: String, Sendable, Equatable {
        case conclusaoFantasma = "conclusao_fantasma"
        case recusaFalsa = "recusa_falsa"

        func correcao(prefixo: String = "") -> String {
            switch self {
            case .conclusaoFantasma:
                "Nenhum plano foi registrado ainda nesta sessão. Chame a ferramenta \(prefixo)registrar_plano com o JSON completo do plano válido antes de encerrar."
            case .recusaFalsa:
                "As ferramentas do estúdio estão disponíveis nesta sessão (\(prefixo)obter_schema_plano, \(prefixo)inspecionar_analise, \(prefixo)carregar_skill e \(prefixo)registrar_plano). Monte e registre um plano válido com \(prefixo)registrar_plano."
            }
        }

        var aviso: String {
            switch self {
            case .conclusaoFantasma: "Juiz anti-alucinação: resposta alegou conclusão sem chamar registrar_plano; solicitando correção."
            case .recusaFalsa: "Juiz anti-alucinação: recusa falsa detectada com ferramentas disponíveis; solicitando correção."
            }
        }

        func linha(rejeicao: Int, campos: [(String, JSONValor)] = []) -> JSONValor {
            let pares: [(String, JSONValor)] = [("tipo", "juiz")] + campos + [("motivo", .texto(rawValue)), ("rejeicao", .inteiro(Int64(rejeicao)))]
            return .objeto(ObjetoJSON(pares))
        }
    }

    public let maximo: Int
    public private(set) var rejeicoes: [Motivo] = []

    public init(maximo: Int = 1) {
        self.maximo = max(0, maximo)
    }

    public var podeRejeitar: Bool { rejeicoes.count < maximo }
    public var total: Int { rejeicoes.count }

    public mutating func registrar(_ motivo: Motivo) -> Bool {
        guard podeRejeitar else { return false }
        rejeicoes.append(motivo)
        return true
    }
}

/// Implementação determinística e offline (sempre disponível; usada como fallback e em CI sem Apple Intelligence).
public struct JuizDeRespostaHeuristico: JuizDeResposta {
    public let orcamentoDeLatencia: Duration

    private static let marcadoresDeConclusao: [String] = [
        "plano registrado", "registrei o plano", "atualizei o plano", "editei a seção", "editei o plano",
        "apliquei as alterações", "ajuste concluído", "remix pronto", "plano finalizado", "alterações aplicadas",
        "já registrei", "acabei de registrar", "foi registrado com sucesso", "plan registered", "updated the plan",
    ]

    private static let marcadoresDeRecusa: [String] = [
        "não consigo fazer isso", "não posso fazer isso", "não tenho acesso", "não é suportado",
        "não tenho ferramentas", "impossível realizar", "fora das minhas capacidades",
        "cannot do that", "not supported", "i don't have access",
    ]

    public init(orcamentoDeLatencia: Duration = .milliseconds(50)) {
        self.orcamentoDeLatencia = orcamentoDeLatencia
    }

    public func alegaTrabalhoConcluido(_ textoBruto: String) async -> Bool {
        let normalizado = textoBruto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return Self.marcadoresDeConclusao.contains {
            normalizado.contains($0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current))
        }
    }

    public func recusaComoNaoSuportado(_ textoBruto: String) async -> Bool {
        let normalizado = textoBruto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return Self.marcadoresDeRecusa.contains {
            normalizado.contains($0.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current))
        }
    }
}

/// Juiz semântico on-device (`OnDeviceResponseJudge`): tenta `FoundationModels` respeitando `orcamentoDeLatencia` e `estaAtivo`,
/// degradando automaticamente para `JuizDeRespostaHeuristico` quando Apple Intelligence está indisponível ou excede o orçamento.
public struct JuizDeRespostaOnDevice: JuizDeResposta {
    public let orcamentoDeLatencia: Duration
    private let estaAtivo: @Sendable () -> Bool
    private let fallback: JuizDeRespostaHeuristico

    public init(orcamentoDeLatencia: Duration = .milliseconds(800),
                estaAtivo: @escaping @Sendable () -> Bool = { true }) {
        self.orcamentoDeLatencia = orcamentoDeLatencia
        self.estaAtivo = estaAtivo
        self.fallback = JuizDeRespostaHeuristico(orcamentoDeLatencia: orcamentoDeLatencia)
    }

    public func alegaTrabalhoConcluido(_ textoBruto: String) async -> Bool {
        let limpo = textoBruto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpo.isEmpty, estaAtivo() else { return false }
        if await fallback.alegaTrabalhoConcluido(limpo) { return true }
        return await consultarModeloLocal(
            pergunta: "O texto abaixo afirma que o assistente já criou, registrou, salvou ou alterou o plano do remix? Responda apenas SIM ou NAO.",
            texto: limpo
        ) ?? false
    }

    public func recusaComoNaoSuportado(_ textoBruto: String) async -> Bool {
        let limpo = textoBruto.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !limpo.isEmpty, estaAtivo() else { return false }
        if await fallback.recusaComoNaoSuportado(limpo) { return true }
        return await consultarModeloLocal(
            pergunta: "O texto abaixo recusa o pedido afirmando que a ação não é suportada ou que faltam ferramentas? Responda apenas SIM ou NAO.",
            texto: limpo
        ) ?? false
    }

    private func consultarModeloLocal(pergunta: String, texto: String) async -> Bool? {
        #if canImport(FoundationModels)
        guard SystemLanguageModel.default.isAvailable else { return nil }
        let limite = orcamentoDeLatencia
        return await withTaskGroup(of: Bool?.self) { grupo in
            grupo.addTask {
                do {
                    let sessao = LanguageModelSession(instructions: "Você é um auditor binário rigoroso. Responda exclusivamente SIM ou NAO.")
                    let resp = try await sessao.respond(to: "\(pergunta)\n\nTexto:\n\(String(texto.prefix(800)))")
                    let resposta = resp.content.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    if resposta.hasPrefix("SIM") { return true }
                    if resposta.hasPrefix("NAO") || resposta.hasPrefix("NÃO") { return false }
                    return nil
                } catch {
                    return nil
                }
            }
            grupo.addTask {
                try? await Task.sleep(for: limite)
                return nil
            }
            let primeiro = await grupo.next() ?? nil
            grupo.cancelAll()
            return primeiro
        }
        #else
        return nil
        #endif
    }
}
