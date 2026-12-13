import Foundation

// Feature da Letra (Modelo 1): a Transcrição da Voz Separada, com uma palavra por item e tempo/confiança por palavra.
// O JSON do cache é o array compacto `[texto, inicio, fim, confianca?]`, lido e escrito pelo LeitorJSON/EscritorJSON do projeto,
// espelhando o par `.json`/`init?(json:)` de `PitchVocalNeural`. As structs também são `Codable` (sintetizado) para quem preferir.

/// Uma palavra transcrita, com o intervalo [inicio, fim] em segundos na original e a confiança 0..1 quando o transcritor a informa.
public struct PalavraTranscrita: Sendable, Equatable, Codable {
    public let texto: String
    public let inicio: Double
    public let fim: Double
    public let confianca: Double?

    public init(texto: String, inicio: Double, fim: Double, confianca: Double? = nil) {
        self.texto = texto
        self.inicio = inicio
        self.fim = fim
        self.confianca = confianca
    }

    /// `[texto, inicio, fim]` ou `[texto, inicio, fim, confianca]` quando há confiança.
    public var json: JSONValor {
        var campos: [JSONValor] = [.texto(texto), .real(inicio), .real(fim)]
        if let confianca { campos.append(.real(confianca)) }
        return .lista(campos)
    }

    /// Lê uma palavra do array compacto; `confianca` ausente vira `nil`. `nil` se o item não tem a forma esperada.
    public init?(json: JSONValor) {
        guard case .lista(let campos) = json, campos.count >= 3,
              case .texto(let texto) = campos[0],
              let inicio = campos[1].comoDoublePython,
              let fim = campos[2].comoDoublePython,
              inicio.isFinite, fim.isFinite
        else { return nil }
        let confianca = campos.count >= 4 ? campos[3].comoDoublePython : nil
        self.init(texto: texto, inicio: inicio, fim: fim, confianca: confianca)
    }
}

/// A Transcrição inteira de uma Voz Separada, por um transcritor e um idioma.
public struct TranscricaoDaVoz: Sendable, Equatable, Codable {
    public let transcritor: String
    public let idioma: String
    public let palavras: [PalavraTranscrita]

    /// A versão do formato do JSON da Transcrição; entra na chave do `CacheDaLetra` e no próprio JSON.
    public static let versaoDoFormato = "letra-v1"

    public init(transcritor: String, idioma: String, palavras: [PalavraTranscrita]) {
        self.transcritor = transcritor
        self.idioma = idioma
        self.palavras = palavras
    }

    public var json: JSONValor {
        .objeto(ObjetoJSON([
            ("versao", .texto(Self.versaoDoFormato)),
            ("transcritor", .texto(transcritor)),
            ("idioma", .texto(idioma)),
            ("palavras", .lista(palavras.map(\.json))),
        ]))
    }

    /// Lê a Transcrição do JSON do cache; `nil` se faltam campos ou alguma palavra é inválida. `versao` é ignorada (a chave de cache já a leva).
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json,
              case .texto(let transcritor)? = o["transcritor"],
              case .texto(let idioma)? = o["idioma"],
              case .lista(let lista)? = o["palavras"]
        else { return nil }
        var palavras: [PalavraTranscrita] = []
        palavras.reserveCapacity(lista.count)
        for item in lista {
            guard let palavra = PalavraTranscrita(json: item) else { return nil }
            palavras.append(palavra)
        }
        self.init(transcritor: transcritor, idioma: idioma, palavras: palavras)
    }
}
