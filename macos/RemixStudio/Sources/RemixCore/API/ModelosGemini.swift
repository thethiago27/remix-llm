import Foundation

// Tarefa 11.2 — Catálogo de modelos Gemini, níveis de raciocínio e transporte (Componente 5, D12, Reqs 26.1–26.5).
// Descrições copiadas de `MODELOS_GEMINI` em `remixer/planejamento/antigravity.py`.
// Níveis segundo a documentação oficial da Gemini API ("Thinking": https://aistudio.google.com/docs/thinking?generate-content=true
// e guia do Gemini 3.7 Flash) registrados no Componente 5 de `design.md`.

public enum TipoDeTransporte: String, Codable, Sendable, CaseIterable, Hashable {
    case interactions
    case generateContent
}

public enum NivelDeRaciocinio: String, Codable, Sendable, CaseIterable, Hashable {
    case minimal
    case low
    case medium
    case high
    case xhigh

    /// Interpreta um texto vindo da CLI ou de configuração (como `thinking_level` em `antigravity.py`).
    public static func analisar(_ texto: String?) throws -> NivelDeRaciocinio? {
        let limpo = (texto ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if limpo.isEmpty { return nil }
        guard let nivel = NivelDeRaciocinio(rawValue: limpo) else {
            let opcoes = allCases.map(\.rawValue).joined(separator: ", ")
            throw ErroDeModeloGemini(mensagem: "thinking_level '\(limpo)' inválido; use um de \(opcoes).")
        }
        return nivel
    }
}

public struct ErroDeModeloGemini: Error, Sendable, Equatable, LocalizedError {
    public let mensagem: String

    public init(mensagem: String) {
        self.mensagem = mensagem
    }

    public var errorDescription: String? { mensagem }
}

public struct ModeloGemini: Sendable, Identifiable, Equatable, Hashable {
    public let id: String
    public let nome: String
    /// Mesmos textos de `MODELOS_GEMINI` do Python.
    public let descricao: String
    /// Níveis aceitos pelo modelo. Lista vazia indica modelo desconhecido (digitado à mão), aceitando todos os níveis.
    public let niveis: [NivelDeRaciocinio]
    public let nivelPadrao: NivelDeRaciocinio?
    public let transporte: TipoDeTransporte

    public init(
        id: String,
        nome: String,
        descricao: String,
        niveis: [NivelDeRaciocinio],
        nivelPadrao: NivelDeRaciocinio?,
        transporte: TipoDeTransporte = .interactions
    ) {
        self.id = id
        self.nome = nome
        self.descricao = descricao
        self.niveis = niveis
        self.nivelPadrao = nivelPadrao
        self.transporte = transporte
    }

    /// Níveis que a interface deve oferecer para este modelo (todos quando `niveis` está vazio).
    public var niveisOferecidos: [NivelDeRaciocinio] {
        niveis.isEmpty ? NivelDeRaciocinio.allCases : niveis
    }

    /// Indica se o modelo aceita o nível informado antes do envio da requisição.
    public func aceita(_ nivel: NivelDeRaciocinio) -> Bool {
        niveis.isEmpty || niveis.contains(nivel)
    }

    /// Resolve "Padrão do modelo" (`nil` → `nivelPadrao` explicitamente) e valida contra `niveis`.
    public func resolverNivel(_ solicitado: NivelDeRaciocinio?) throws -> NivelDeRaciocinio? {
        try CatalogoGemini.nivelParaEnviar(solicitado: solicitado, para: self)
    }

    public var estaNoCatalogo: Bool {
        CatalogoGemini.buscar(id) != nil
    }
}

public enum CatalogoGemini {
    public static let idPadrao = "gemini-4-hydrogen"

    /// Tabela curada do Componente 5 com as descrições de `MODELOS_GEMINI`.
    public static let modelos: [ModeloGemini] = [
        ModeloGemini(
            id: "gemini-4-carbon",
            nome: "Gemini 4 Carbon",
            descricao: "Fronteira — raciocínio máximo para arranjos complexos",
            niveis: [.low, .medium, .high],
            nivelPadrao: .medium,
            transporte: .interactions
        ),
        ModeloGemini(
            id: "gemini-4-neon",
            nome: "Gemini 4 Neon",
            descricao: "Raciocínio analítico profundo para produção",
            niveis: [.low, .medium, .high, .xhigh],
            nivelPadrao: .high,
            transporte: .interactions
        ),
        ModeloGemini(
            id: "gemini-4-hydrogen",
            nome: "Gemini 4 Hydrogen",
            descricao: "Padrão agêntico oficial do Antigravity SDK",
            niveis: [.low, .medium, .high, .xhigh],
            nivelPadrao: .high,
            transporte: .interactions
        ),
        ModeloGemini(
            id: "gemini-4-argon",
            nome: "Gemini 4 Argon",
            descricao: "Rápido e enxuto da família Gemini 4",
            niveis: [.low, .medium, .high],
            nivelPadrao: .medium,
            transporte: .interactions
        ),
        ModeloGemini(
            id: "gemini-3.8-flash",
            nome: "Gemini 3.8 Flash",
            descricao: "Alta velocidade e ótimo custo-benefício",
            niveis: [.low, .medium, .high],
            nivelPadrao: .medium,
            transporte: .interactions
        ),
        // Tarefa 23.4: a tabela da Interactions API consultada em 28/11 não listava este modelo, mas ele respondeu por ela
        // com plano válido em 2026-11-29 (tarefa 23.3, commit 8dc1496, `.kiro/reports/gemini-real-23-3.md`). Fica com
        // `.interactions`; o `TransporteGenerateContent` não foi preciso.
        ModeloGemini(
            id: "gemini-3.7-flash",
            nome: "Gemini 3.7 Flash",
            descricao: "Rápido e equilibrado para iterações ágeis",
            niveis: [.low, .medium, .high],
            nivelPadrao: .medium,
            transporte: .interactions
        ),
        ModeloGemini(
            id: "gemini-3.5-flash-lite",
            nome: "Gemini 3.5 Flash Lite",
            descricao: "Ultraleve e econômico",
            niveis: [.minimal, .low, .medium, .high],
            nivelPadrao: .minimal,
            transporte: .interactions
        ),
    ]

    public static let ids: [String] = modelos.map(\.id)

    public static let modeloPadrao: ModeloGemini = {
        guard let padrao = modelos.first(where: { $0.id == idPadrao }) else {
            preconditionFailure("Modelo padrão '\(idPadrao)' ausente do catálogo Gemini.")
        }
        return padrao
    }()

    public static func buscar(_ id: String) -> ModeloGemini? {
        let limpo = id.trimmingCharacters(in: .whitespacesAndNewlines)
        return modelos.first { $0.id == limpo }
    }

    /// Equivale a `validar_modelo_gemini` do Python: aceita vazio/nulo (`nil`) ou ID começando com `gemini-`.
    public static func validarModelo(_ modelo: String?) throws -> String? {
        let limpo = (modelo ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if limpo.isEmpty { return nil }
        guard limpo.hasPrefix("gemini-") else {
            let opcoes = ids.joined(separator: ", ")
            throw ErroDeModeloGemini(mensagem: "Modelo '\(limpo)' não é Gemini. Use um modelo Gemini moderno: \(opcoes).")
        }
        return limpo
    }

    /// Resolve o ID pedido para um `ModeloGemini`.
    /// - `nil` ou vazio devolve `modeloPadrao` (`gemini-4-hydrogen`).
    /// - ID no catálogo devolve o registro oficial.
    /// - ID fora do catálogo começando com `gemini-` é aceito com todos os níveis e transporte `.interactions`.
    /// - Qualquer outro ID lança `ErroDeModeloGemini` (mensagem igual a `validar_modelo_gemini`).
    public static func resolver(_ modelo: String?) throws -> ModeloGemini {
        guard let validado = try validarModelo(modelo) else {
            return modeloPadrao
        }
        if let catalogado = buscar(validado) {
            return catalogado
        }
        return ModeloGemini(
            id: validado,
            nome: validado,
            descricao: "Modelo Gemini personalizado",
            niveis: NivelDeRaciocinio.allCases,
            nivelPadrao: nil,
            transporte: .interactions
        )
    }

    /// Determina o nível efetivo a enviar para a API e valida contra `modelo.niveis`.
    /// - Quando `solicitado` é `nil` ("Padrão do modelo"), devolve `modelo.nivelPadrao` explicitamente.
    /// - Quando `solicitado` é informado, verifica se pertence a `modelo.niveis` (quando não vazio).
    public static func nivelParaEnviar(solicitado: NivelDeRaciocinio?, para modelo: ModeloGemini) throws -> NivelDeRaciocinio? {
        guard let nivel = solicitado else {
            if let padrao = modelo.nivelPadrao, !modelo.aceita(padrao) {
                let aceitos = modelo.niveis.map(\.rawValue).joined(separator: ", ")
                throw ErroDeModeloGemini(
                    mensagem: "Nível padrão '\(padrao.rawValue)' inválido para '\(modelo.id)'; aceitos: \(aceitos)."
                )
            }
            return modelo.nivelPadrao
        }
        guard modelo.aceita(nivel) else {
            let aceitos = modelo.niveis.map(\.rawValue).joined(separator: ", ")
            throw ErroDeModeloGemini(
                mensagem: "Nível de raciocínio '\(nivel.rawValue)' não é aceito pelo modelo '\(modelo.id)'; use um de \(aceitos)."
            )
        }
        return nivel
    }
}
