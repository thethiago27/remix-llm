import Foundation

// Modelos públicos do motor RAG on-device (`RAGLocal`), inspirado no `TutorCore` (`retriever.db`) e no `MASearchKit`
// (`MASKInMemoryVectorDatabase` + `MASKFusedRankingCalculator` + `MASKFusedBreakdown`).

/// Categoria de documento indexado no banco local.
public enum TipoDeDocumentoRAG: String, Sendable, Codable, Equatable, Hashable, CaseIterable {
    case skill
    case evidencia
    case exemplo
    case limiar
    case flag
}

/// Um trecho (chunk) indexável com citação exata (`skill#ancora`, `limiar:L-...`, etc.).
public struct TrechoRAG: Sendable, Equatable, Identifiable {
    public let id: String
    public let tipo: TipoDeDocumentoRAG
    public let fonte: String
    public let titulo: String
    public let ancora: String
    public let conteudo: String
    public let tags: [String]
    public let sha256: String

    public init(id: String, tipo: TipoDeDocumentoRAG, fonte: String, titulo: String, ancora: String,
                conteudo: String, tags: [String], sha256: String) {
        self.id = id
        self.tipo = tipo
        self.fonte = fonte
        self.titulo = titulo
        self.ancora = ancora
        self.conteudo = conteudo
        self.tags = tags
        self.sha256 = sha256
    }

    /// Citação curta no padrão do lint e da UI (`skill#ancora` ou `id`).
    public var citacao: String {
        ancora.isEmpty ? id : "\(fonte)#\(ancora)"
    }
}

/// Pré-filtro estruturado aplicado antes/durante a busca vetorial e lexical (`MASKInMemoryVectorDatabase.filteredSearch`).
public struct FiltroRAG: Sendable, Equatable {
    public var tipos: Set<TipoDeDocumentoRAG>?
    public var fontes: Set<String>?
    public var tagsObrigatorias: Set<String>?

    public static let nenhum = FiltroRAG()

    public init(tipos: Set<TipoDeDocumentoRAG>? = nil, fontes: Set<String>? = nil, tagsObrigatorias: Set<String>? = nil) {
        self.tipos = tipos
        self.fontes = fontes
        self.tagsObrigatorias = tagsObrigatorias
    }

    public func aceita(_ trecho: TrechoRAG) -> Bool {
        if let tipos, !tipos.contains(trecho.tipo) { return false }
        if let fontes, !fontes.contains(trecho.fonte) { return false }
        if let tagsObrigatorias, !tagsObrigatorias.isEmpty {
            let conjunto = Set(trecho.tags.map { $0.lowercased() })
            for obrigatoria in tagsObrigatorias where !conjunto.contains(obrigatoria.lowercased()) {
                return false
            }
        }
        return true
    }
}

/// Decomposição auditável da pontuação híbrida (`MASKFusedBreakdown`).
public struct DetalheDaPontuacaoRAG: Sendable, Equatable {
    public let cossenoVetorial: Double
    public let bm25Normalizado: Double
    public let bonusDeTags: Double
    public let pontuacaoFinal: Double

    public init(cossenoVetorial: Double, bm25Normalizado: Double, bonusDeTags: Double, pontuacaoFinal: Double) {
        self.cossenoVetorial = cossenoVetorial
        self.bm25Normalizado = bm25Normalizado
        self.bonusDeTags = bonusDeTags
        self.pontuacaoFinal = pontuacaoFinal
    }
}

/// Um resultado retornado pelo `ServicoRAGLocal`.
public struct ResultadoRAG: Sendable, Equatable {
    public let trecho: TrechoRAG
    public let pontuacao: DetalheDaPontuacaoRAG

    public init(trecho: TrechoRAG, pontuacao: DetalheDaPontuacaoRAG) {
        self.trecho = trecho
        self.pontuacao = pontuacao
    }
}

/// Metadados de integridade e estado do índice local (`meta` de `retriever.db`).
public struct EstatisticasRAG: Sendable, Equatable {
    public let versaoSchema: Int
    public let dimensaoVetor: Int
    public let totalTrechos: Int
    public let hashDoCorpus: String
    public let nomeDoCodificador: String
    public let carregadoDoCache: Bool
}

/// Erros do banco vetorial SQLite / RAG on-device.
public enum ErroRAG: Error, Sendable, Equatable, LocalizedError {
    case falhaSQLite(codigo: Int32, operacao: String, mensagem: String)
    case dimensaoIncompativel(esperada: Int, obtida: Int)
    case bancoNaoInicializado

    public var errorDescription: String? {
        switch self {
        case .falhaSQLite(let codigo, let op, let msg):
            "RAG SQLite falhou em \(op) (código \(codigo)): \(msg)"
        case .dimensaoIncompativel(let esp, let obt):
            "Dimensão de vetor incompatível no índice RAG: esperada \(esp), obtida \(obt)."
        case .bancoNaoInicializado:
            "O índice RAG ainda não foi inicializado."
        }
    }
}
