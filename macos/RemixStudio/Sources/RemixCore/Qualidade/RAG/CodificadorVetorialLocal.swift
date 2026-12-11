import Accelerate
import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

// Codificador vetorial on-device (128 dimensões, mesma geometria do `retriever.db` do `TutorCore`):
// combina projeção determinística de tokens musicais + bigramas + trigramas de caracteres (100% offline/determinística)
// com reforço semântico opcional via `NaturalLanguage.NLEmbedding` quando o modelo de língua está instalado no macOS.
// Normalização L2 acelerada via `Accelerate/vDSP`.

public protocol CodificadorVetorialRAG: Sendable {
    var dimensao: Int { get }
    var nome: String { get }
    func codificar(_ texto: String) -> [Float]
}

/// Normalizador lexical pt-BR/en adaptado ao vocabulário de produção musical (`808`, `LUFS`, `L-FRASE-8`, `F-MASTER-ESTUDIO`).
public enum NormalizadorDeTextoRAG {
    private static let stopwords: Set<String> = [
        "a", "as", "o", "os", "um", "uma", "uns", "umas", "de", "da", "do", "das", "dos", "em", "na", "no", "nas", "nos",
        "para", "por", "com", "sem", "que", "se", "ou", "e", "ao", "aos", "como", "mais", "menos", "muito", "muita",
        "sobre", "entre", "ate", "quando", "onde", "qual", "quais", "isso", "isto", "esse", "essa", "este", "esta",
        "the", "and", "for", "with", "from", "that", "this", "are", "was", "were", "into", "your", "our",
    ]

    /// Converte texto para ASCII minúsculo sem acentos, preservando letras, dígitos e hífens internos de códigos (`l-frase-8`, `f-master-estudio`).
    public static func normalizar(_ texto: String) -> String {
        texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")).lowercased()
    }

    /// Extrai tokens limpos para hashing vetorial e consultas FTS5.
    public static func tokens(_ texto: String, removerStopwords: Bool = true) -> [String] {
        let norm = normalizar(texto)
        var saida: [String] = []
        var atual = ""
        atual.reserveCapacity(24)

        func fechar() {
            let limpo = atual.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
            atual.removeAll(keepingCapacity: true)
            guard limpo.count >= 2 else { return }
            if removerStopwords && stopwords.contains(limpo) { return }
            saida.append(limpo)
            // Para identificadores compostos (`grave-808-e-kick`, `l-frase-8`), indexa também os sub-tokens úteis
            if limpo.contains("-") || limpo.contains("_") {
                for parte in limpo.split(whereSeparator: { $0 == "-" || $0 == "_" }) {
                    let p = String(parte)
                    if p.count >= 2 && (!removerStopwords || !stopwords.contains(p)) {
                        saida.append(p)
                    }
                }
            }
        }

        for scalar in norm.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "-" || scalar == "_" {
                atual.unicodeScalars.append(scalar)
            } else if !atual.isEmpty {
                fechar()
            }
        }
        if !atual.isEmpty { fechar() }
        return saida
    }

    /// Termos seguros para cláusula `MATCH` do SQLite FTS5 (apenas alfanuméricos, sem duplicatas, até `maxTermos`).
    public static func termosFTS5(_ consulta: String, maxTermos: Int = 12) -> [String] {
        let brutos = tokens(consulta, removerStopwords: true)
        var vistos: Set<String> = []
        var saida: [String] = []
        for token in brutos {
            let puro = token.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            guard puro.count >= 2, !vistos.contains(puro) else { continue }
            vistos.insert(puro)
            saida.append(puro)
            if saida.count >= maxTermos { break }
        }
        return saida
    }
}

/// Codificador vetorial híbrido on-device de 128 dimensões.
public struct CodificadorHibridoLocal: CodificadorVetorialRAG {
    public let dimensao: Int
    public let usarNaturalLanguage: Bool
    public var nome: String {
        // v2: os termos em ordem de primeira aparição (o v1 seguia a ordem do Dictionary, que não se repete); o nome novo faz os
        // índices gravados pelo v1 serem recodificados
        usarNaturalLanguage ? "hibrido-local-v2-nl-\(dimensao)d" : "hibrido-local-v2-hash-\(dimensao)d"
    }

    public init(dimensao: Int = 128, usarNaturalLanguage: Bool = true) {
        self.dimensao = max(32, dimensao)
        self.usarNaturalLanguage = usarNaturalLanguage
    }

    public func codificar(_ texto: String) -> [Float] {
        var vetor = [Float](repeating: 0, count: dimensao)
        let toks = NormalizadorDeTextoRAG.tokens(texto, removerStopwords: true)
        guard !toks.isEmpty else { return vetor }

        // 1. Contagem de termos com ponderação sublinear TF (1 + ln(tf)) + feature hashing assinado (FNV-1a 64-bit).
        // Os termos vão na ordem da primeira aparição, nunca na do Dictionary: essa muda entre processos (semente de hash aleatória) e
        // até entre dicionários do mesmo processo, e com ela a ordem das somas em float e os 32 termos do reforço semântico. O mesmo
        // texto tem de dar os mesmos bits sempre: o índice gravado num processo é consultado em outro.
        var contagem: [String: Int] = [:]
        contagem.reserveCapacity(toks.count)
        var termosEmOrdem: [String] = []
        for t in toks {
            if contagem[t] == nil { termosEmOrdem.append(t) }
            contagem[t, default: 0] += 1
        }

        for termo in termosEmOrdem {
            let freq = contagem[termo, default: 1]
            let peso = Float(1.0 + log(Double(freq)))
            acumularHash("w:\(termo)", peso: peso * 1.4, em: &vetor)

            // Trigramas de caracteres para robustez morfológica e pequenas variações ortográficas
            if termo.count >= 4 {
                let chars = Array(termo)
                for i in 0...(chars.count - 3) {
                    let tri = String(chars[i..<(i + 3)])
                    acumularHash("c:\(tri)", peso: peso * 0.35, em: &vetor)
                }
            }
        }

        // 2. Bigramas de palavras adjacentes (captura frases compostas como "dono do grave", "tempo 1", "true peak").
        if toks.count >= 2 {
            for i in 0..<(toks.count - 1) {
                acumularHash("b:\(toks[i])_\(toks[i + 1])", peso: 0.9, em: &vetor)
            }
        }

        // 3. Reforço semântico opcional via `NaturalLanguage.NLEmbedding` (projeção aleatória ortogonal fixa para `dimensao`).
        #if canImport(NaturalLanguage)
        if usarNaturalLanguage, let sem = vetorSemanticoNL(tokens: termosEmOrdem) {
            let escala: Float = 0.65
            for i in 0..<dimensao {
                vetor[i] += escala * sem[i]
            }
        }
        #endif

        normalizarL2(&vetor)
        return vetor
    }

    private func acumularHash(_ chave: String, peso: Float, em vetor: inout [Float]) {
        let h1 = Self.fnv1a64(chave)
        let h2 = Self.fnv1a64("#" + chave)
        let idx1 = Int(h1 % UInt64(dimensao))
        let sinal1: Float = (h1 & 0x8000_0000_0000_0000) == 0 ? 1.0 : -1.0
        vetor[idx1] += sinal1 * peso

        // Segunda projeção ortogonal para reduzir colisões em 128d
        let idx2 = Int(h2 % UInt64(dimensao))
        let sinal2: Float = (h2 & 0x8000_0000_0000_0000) == 0 ? 1.0 : -1.0
        vetor[idx2] += sinal2 * (peso * 0.5)
    }

    #if canImport(NaturalLanguage)
    private func vetorSemanticoNL(tokens: [String]) -> [Float]? {
        guard let emb = NLEmbedding.wordEmbedding(for: .portuguese) ?? NLEmbedding.wordEmbedding(for: .english) else {
            return nil
        }
        var projetado = [Float](repeating: 0, count: dimensao)
        var encontrados = 0
        for token in tokens.prefix(32) {  // os 32 primeiros termos distintos do documento
            guard let vec = emb.vector(for: token), !vec.isEmpty else { continue }
            encontrados += 1
            // Projeção determinística de dimensão original (tipicamente 300d/512d) para `dimensao` (128d)
            for (j, valor) in vec.enumerated() {
                let h = Self.fnv1a64("proj_\(j)")
                let dst = Int(h % UInt64(dimensao))
                let sinal: Float = (h & 1) == 0 ? 1.0 : -1.0
                projetado[dst] += sinal * Float(valor)
            }
        }
        guard encontrados > 0 else { return nil }
        normalizarL2(&projetado)
        return projetado
    }
    #endif

    private func normalizarL2(_ vetor: inout [Float]) {
        var somaQuadrados: Float = 0
        vDSP_svesq(vetor, 1, &somaQuadrados, vDSP_Length(vetor.count))
        let norma = sqrt(somaQuadrados)
        guard norma > 1e-8 else { return }
        var escala = 1.0 / norma
        vDSP_vsmul(vetor, 1, &escala, &vetor, 1, vDSP_Length(vetor.count))
    }

    private static func fnv1a64(_ texto: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in texto.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return hash
    }
}
