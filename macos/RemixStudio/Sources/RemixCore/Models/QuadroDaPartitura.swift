import Foundation

// Tarefa 46.3 (design de 08/12/2026, seção 5.1, "A tela"): a regra da aba Partitura, no núcleo para ter teste. A aba é só de leitura: o
// conceito e o gancho, uma coluna por seção (nome, compassos, energia, função e fonte), uma linha por naipe com o que toca em cada seção, e os
// riscos com a ferramenta que confere cada um. A situação de cada risco (conferido ou não) vem com o registro da sessão, na 46.6.

public struct QuadroDaPartitura: Sendable, Equatable {
    public struct Coluna: Sendable, Equatable {
        public let nome: String
        public let compassos: Int
        /// De 0 a 1.
        public let energia: Double
        public let funcao: String
        /// "S3", ou "—" sem fonte.
        public let fonte: String
    }

    public struct Linha: Sendable, Equatable {
        public let naipe: String
        /// Uma célula por coluna: os instrumentos separados por vírgula, ou "—" quando o naipe não toca.
        public let celulas: [String]
    }

    public struct Risco: Sendable, Equatable {
        public let texto: String
        public let conferir: String
    }

    public static let vazio = "—"

    /// "Escrita pelo agente" ou "Derivada do plano".
    public let origem: String
    public let conceito: String
    /// Nulo na partitura derivada.
    public let gancho: String?
    public let colunas: [Coluna]
    public let linhas: [Linha]
    public let riscos: [Risco]

    public init(_ partitura: Partitura) {
        origem = partitura.origem == .agente ? "Escrita pelo agente" : "Derivada do plano"
        conceito = partitura.conceito
        gancho = partitura.gancho.isEmpty ? nil : partitura.gancho
        colunas = partitura.secoes.map {
            Coluna(nome: $0.nome, compassos: $0.compassos, energia: $0.energia, funcao: $0.funcao, fonte: $0.fonte.isEmpty ? Self.vazio : $0.fonte)
        }
        linhas = NaipeDaPartitura.allCases.map { naipe in
            Linha(naipe: Self.rotulo(naipe), celulas: partitura.secoes.map { secao in
                let itens = secao.naipes[naipe] ?? []
                return itens.isEmpty ? Self.vazio : itens.map(Self.legivel).joined(separator: ", ")
            })
        }
        riscos = partitura.riscos.map { Risco(texto: $0.risco, conferir: Self.rotulo($0.conferir)) }
    }

    public static func rotulo(_ naipe: NaipeDaPartitura) -> String {
        switch naipe {
        case .bateria: "Bateria"
        case .grave: "Grave"
        case .harmonia: "Harmonia"
        case .melodia: "Melodia"
        case .voz: "Voz"
        case .transicao: "Transição"
        }
    }

    public static func rotulo(_ conferencia: ConferenciaDoRisco) -> String {
        switch conferencia {
        case .secoes: "seções"
        case .frasesVocais: "frases vocais"
        case .harmonia: "harmonia"
        case .confianca: "confiança"
        case .esticamento: "esticamento"
        case .previa: "prévia"
        case .verificacao: "verificação"
        }
    }

    /// Um item do vocabulário para a tela: `filtro_abrindo` vira "filtro abrindo".
    static func legivel(_ item: String) -> String { item.replacingOccurrences(of: "_", with: " ") }
}
