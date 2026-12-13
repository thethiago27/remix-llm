import Foundation

// Catálogo de modelos da Meta Model API (Muse Wonder e Muse Ember) e esforço de raciocínio.
// Referências oficiais:
// - https://dev.meta.ai/docs/models
// - https://dev.meta.ai/docs/muse-wonder
// - https://dev.meta.ai/docs/muse-ember
// - https://dev.meta.ai/docs/reasoning

/// Esforço de raciocínio aceito pelos modelos Muse Wonder e Muse Ember.
/// Nota: `"none"` não é suportado pelos modelos de raciocínio da Meta (retorna HTTP 400).
public enum EsforcoMeta: String, Codable, Sendable, CaseIterable, Hashable {
    case minimal
    case low
    case medium
    case high
    case xhigh
    case max

    /// Interpreta um texto de configuração ou variável de ambiente.
    public static func analisar(_ texto: String?) throws -> EsforcoMeta? {
        let limpo = (texto ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if limpo.isEmpty { return nil }
        guard let esforco = EsforcoMeta(rawValue: limpo) else {
            let opcoes = allCases.map(\.rawValue).joined(separator: ", ")
            throw ErroDeModeloMeta(mensagem: "reasoning.effort '\(limpo)' inválido para Meta; use um de \(opcoes).")
        }
        return esforco
    }
}

public struct ErroDeModeloMeta: Error, Sendable, Equatable, LocalizedError {
    public let mensagem: String

    public init(mensagem: String) {
        self.mensagem = mensagem
    }

    public var errorDescription: String? { mensagem }
}

public struct ModeloMeta: Sendable, Identifiable, Equatable, Hashable {
    public let id: String
    public let nome: String
    public let descricao: String
    /// Esforços aceitos pelo modelo. Lista vazia aceita todos os valores de `EsforcoMeta`.
    public let esforcos: [EsforcoMeta]
    /// Esforço padrão sugerido pelo app quando nenhum esforço explícito é escolhido (nil deixa a API aplicar o padrão do modelo).
    public let esforcoPadrao: EsforcoMeta?

    public init(
        id: String,
        nome: String,
        descricao: String,
        esforcos: [EsforcoMeta] = EsforcoMeta.allCases,
        esforcoPadrao: EsforcoMeta? = .high
    ) {
        self.id = id
        self.nome = nome
        self.descricao = descricao
        self.esforcos = esforcos
        self.esforcoPadrao = esforcoPadrao
    }

    public var esforcosOferecidos: [EsforcoMeta] {
        esforcos.isEmpty ? EsforcoMeta.allCases : esforcos
    }

    public func aceita(_ esforco: EsforcoMeta) -> Bool {
        esforcos.isEmpty || esforcos.contains(esforco)
    }

    public var estaNoCatalogo: Bool {
        CatalogoMeta.buscar(id) != nil
    }
}

public enum CatalogoMeta {
    /// Modelo principal padrão para o planejamento agêntico longo (Muse Wonder).
    public static let idPadraoPrincipal = "muse-wonder-1.0"
    /// Modelo padrão para a revisão pós-verificador (Muse Ember 1.1).
    public static let idPadraoRevisao = "muse-ember-1.1"

    /// Catálogo curado da Meta Model API (somente Muse Wonder e Muse Ember).
    public static let modelos: [ModeloMeta] = [
        ModeloMeta(
            id: "muse-wonder-1.0",
            nome: "Muse Wonder 1.0",
            descricao: "Modelo mais capaz da Meta — planejamento profundo e raciocínio agêntico longo",
            esforcos: EsforcoMeta.allCases,
            esforcoPadrao: .high
        ),
        ModeloMeta(
            id: "muse-ember-1.1",
            nome: "Muse Ember 1.1",
            descricao: "Execução rápida e econômica — ideal para revisão pós-verificador e loops curtos",
            esforcos: EsforcoMeta.allCases,
            esforcoPadrao: .high
        ),
        ModeloMeta(
            id: "muse-ember-1.0",
            nome: "Muse Ember 1.0",
            descricao: "Versão anterior do Muse Ember (tarifa diferenciada acima de 200K tokens)",
            esforcos: EsforcoMeta.allCases,
            esforcoPadrao: .high
        ),
    ]

    public static let ids: [String] = modelos.map(\.id)

    public static let modeloPadraoPrincipal: ModeloMeta = {
        guard let padrao = modelos.first(where: { $0.id == idPadraoPrincipal }) else {
            preconditionFailure("Modelo padrão principal '\(idPadraoPrincipal)' ausente do catálogo Meta.")
        }
        return padrao
    }()

    public static let modeloPadraoRevisao: ModeloMeta = {
        guard let padrao = modelos.first(where: { $0.id == idPadraoRevisao }) else {
            preconditionFailure("Modelo padrão de revisão '\(idPadraoRevisao)' ausente do catálogo Meta.")
        }
        return padrao
    }()

    public static func buscar(_ id: String) -> ModeloMeta? {
        let limpo = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return modelos.first { $0.id == limpo }
    }

    /// Aceita vazio/nulo (`nil`) ou ID começando com `muse-`.
    public static func validarModelo(_ modelo: String?) throws -> String? {
        let limpo = (modelo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if limpo.isEmpty { return nil }
        guard limpo.hasPrefix("muse-") else {
            let opcoes = ids.joined(separator: ", ")
            throw ErroDeModeloMeta(mensagem: "Modelo '\(limpo)' não é Meta Muse. Use um modelo Muse: \(opcoes).")
        }
        return limpo
    }

    /// Resolve o ID pedido para um `ModeloMeta`, usando `padrao` quando vazio/nulo.
    public static func resolver(_ modelo: String?, padrao: ModeloMeta = modeloPadraoPrincipal) throws -> ModeloMeta {
        guard let validado = try validarModelo(modelo) else {
            return padrao
        }
        if let catalogado = buscar(validado) {
            return catalogado
        }
        return ModeloMeta(
            id: validado,
            nome: validado,
            descricao: "Modelo Meta Muse personalizado",
            esforcos: EsforcoMeta.allCases,
            esforcoPadrao: nil
        )
    }

    /// Valida o esforço pedido contra o modelo. `nil` significa deixar a API usar o padrão do modelo (`max` em Wonder/Ember).
    public static func esforcoParaEnviar(solicitado: EsforcoMeta?, para modelo: ModeloMeta) throws -> EsforcoMeta? {
        guard let esforco = solicitado else { return nil }
        guard modelo.aceita(esforco) else {
            let aceitos = modelo.esforcos.map(\.rawValue).joined(separator: ", ")
            throw ErroDeModeloMeta(
                mensagem: "Esforço '\(esforco.rawValue)' não é aceito pelo modelo '\(modelo.id)'; use um de \(aceitos)."
            )
        }
        return esforco
    }
}
