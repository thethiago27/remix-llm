import CryptoKit
import Foundation

// Feature da Letra (Modelo 2, tarefa 5.1): a Letra Alinhada que o Alinhador (5.6) monta e que o planejador v2 recebe pelo Resumo e por `ler_letra`.
// Tudo puro e `Equatable` para o determinismo (Property 7) e para o `textoParaHash` que vira o SHA-256 da Versão do Plano.

/// De onde vem a letra: transcrita da voz, colada e alinhada com tempos, ou colada sem Transcrição (sem tempos).
public enum OrigemDaLetra: String, Sendable, Codable, Equatable { case transcrita, colada, coladaSemTempos }

/// Como o idioma foi escolhido (Componente 3).
public enum ComoEscolhido: String, Sendable, Codable, Equatable { case fixado, coladaDominante, trechoDeTeste, unico }

public struct PalavraDaLetra: Sendable, Equatable {
    public let texto: String
    public let inicio: Double?
    public let fim: Double?
    public let incerta: Bool          // transcrita com confiança < 0,5
    public let ancorada: Bool?        // só nas coladas: casou com uma transcrita

    public init(texto: String, inicio: Double? = nil, fim: Double? = nil, incerta: Bool = false, ancorada: Bool? = nil) {
        self.texto = texto
        self.inicio = inicio
        self.fim = fim
        self.incerta = incerta
        self.ancorada = ancorada
    }
}

public struct LinhaDaLetra: Sendable, Equatable, Identifiable {
    public let id: String             // "L1", "L2"...
    public let texto: String
    public let palavras: [PalavraDaLetra]
    public let inicioS: Double?
    public let fimS: Double?
    public let inicioNaGrade: [Double]?   // [compasso, tempo]
    public let fimNaGrade: [Double]?
    public let secao: String?         // id da Seção da Original
    public let anacruse: Bool
    public let terminaDepoisDaSecao: Bool
    public let confianca: Double?     // média (transcrita) ou Fração Ancorada da linha (colada)
    public let gancho: String?        // id do Gancho
    public let origem: OrigemDaLetra

    public init(id: String, texto: String, palavras: [PalavraDaLetra], inicioS: Double? = nil, fimS: Double? = nil,
                inicioNaGrade: [Double]? = nil, fimNaGrade: [Double]? = nil, secao: String? = nil, anacruse: Bool = false,
                terminaDepoisDaSecao: Bool = false, confianca: Double? = nil, gancho: String? = nil, origem: OrigemDaLetra) {
        self.id = id
        self.texto = texto
        self.palavras = palavras
        self.inicioS = inicioS
        self.fimS = fimS
        self.inicioNaGrade = inicioNaGrade
        self.fimNaGrade = fimNaGrade
        self.secao = secao
        self.anacruse = anacruse
        self.terminaDepoisDaSecao = terminaDepoisDaSecao
        self.confianca = confianca
        self.gancho = gancho
        self.origem = origem
    }
}

public struct Gancho: Sendable, Equatable, Identifiable {
    public let id: String             // "R1"...
    public let texto: String          // a primeira linha do grupo
    public let vezes: Int
    public let secoes: [String]
    public let linhas: [String]       // ids das Linhas da Letra

    public init(id: String, texto: String, vezes: Int, secoes: [String], linhas: [String]) {
        self.id = id
        self.texto = texto
        self.vezes = vezes
        self.secoes = secoes
        self.linhas = linhas
    }
}

public struct LetraAlinhada: Sendable, Equatable {
    public let origem: OrigemDaLetra
    public let transcritor: String
    public let idioma: String
    public let comoEscolhido: ComoEscolhido
    public let semTempos: Bool
    public let alinhamentoFraco: Bool
    public let numeroDePalavras: Int
    public let confiancaMedia: Double?    // transcrita
    public let fracaoAncorada: Double?    // colada
    public let linhas: [LinhaDaLetra]
    public let ganchos: [Gancho]

    public init(origem: OrigemDaLetra, transcritor: String, idioma: String, comoEscolhido: ComoEscolhido, semTempos: Bool,
                alinhamentoFraco: Bool, numeroDePalavras: Int, confiancaMedia: Double? = nil, fracaoAncorada: Double? = nil,
                linhas: [LinhaDaLetra], ganchos: [Gancho]) {
        self.origem = origem
        self.transcritor = transcritor
        self.idioma = idioma
        self.comoEscolhido = comoEscolhido
        self.semTempos = semTempos
        self.alinhamentoFraco = alinhamentoFraco
        self.numeroDePalavras = numeroDePalavras
        self.confiancaMedia = confiancaMedia
        self.fracaoAncorada = fracaoAncorada
        self.linhas = linhas
        self.ganchos = ganchos
    }

    /// Concatenação determinística do texto das linhas, na ordem, para o SHA-256 da Versão do Plano (R10.8). Só o texto: tempos e confiança não entram.
    public var textoParaHash: String {
        linhas.map(\.texto).joined(separator: "\n")
    }

    /// O resumo da Letra para a Versão do Plano (Componente 8): identidade e SHA-256 do texto.
    public var resumoParaVersao: ResumoDaLetraNaVersao {
        ResumoDaLetraNaVersao(origem: origem, idioma: idioma, transcritor: transcritor, numeroDePalavras: numeroDePalavras,
                              sha256: SHA256.hash(data: Data(textoParaHash.utf8)).map { String(format: "%02x", $0) }.joined())
    }
}

/// O que a Versão do Plano guarda da Letra que o planejador viu (Componente 8, R10.8): a identidade e o SHA-256 do texto, nunca o texto. `nil` nas
/// versões sem letra — e, por ser opcional, a chave fica ausente do JSON, deixando as versões antigas byte a byte iguais.
public struct ResumoDaLetraNaVersao: Codable, Hashable, Sendable {
    public var origem: OrigemDaLetra
    public var idioma: String
    public var transcritor: String
    public var numeroDePalavras: Int
    public var sha256: String

    public init(origem: OrigemDaLetra, idioma: String, transcritor: String, numeroDePalavras: Int, sha256: String) {
        self.origem = origem
        self.idioma = idioma
        self.transcritor = transcritor
        self.numeroDePalavras = numeroDePalavras
        self.sha256 = sha256
    }

    enum CodingKeys: String, CodingKey {
        case origem
        case idioma
        case transcritor
        case numeroDePalavras = "numero_de_palavras"
        case sha256
    }
}
