import Foundation

// Feature da Letra (Componente 5, tarefa 1.2): normalização de texto, tokens, distância de edição e Similaridade de Palavras.
// Tudo puro e determinístico; serve ao alinhamento da Letra Colada (Algoritmo 2) e aos Ganchos (Algoritmo 4).

public enum NormalizacaoDaLetra {
    /// Minúsculas, sem acento (`folding` diacrítico), pontuação virando espaço, um espaço só e sem bordas.
    public static func normalizar(_ texto: String) -> String {
        let semAcento = texto.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        var saida = ""
        saida.reserveCapacity(semAcento.count)
        var espacoPendente = false
        for escalar in semAcento.unicodeScalars {
            if CharacterSet.alphanumerics.contains(escalar) {
                if espacoPendente && !saida.isEmpty { saida.unicodeScalars.append(" ") }
                espacoPendente = false
                saida.unicodeScalars.append(escalar)
            } else {
                espacoPendente = true
            }
        }
        return saida
    }

    /// Os tokens da normalização (palavras separadas por espaço), sem vazios.
    public static func tokens(_ texto: String) -> [String] {
        normalizar(texto).split(separator: " ").map(String.init)
    }

    /// Distância de edição (Levenshtein) entre duas sequências, com custo 1 para inserção, remoção e substituição.
    public static func distanciaDeEdicao<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var anterior = Array(0...b.count)
        var atual = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            atual[0] = i
            for j in 1...b.count {
                let custoSub = a[i - 1] == b[j - 1] ? 0 : 1
                atual[j] = min(anterior[j] + 1, atual[j - 1] + 1, anterior[j - 1] + custoSub)
            }
            swap(&anterior, &atual)
        }
        return anterior[b.count]
    }

    /// Similaridade de Palavras entre duas listas de tokens: `1 − distância / |maior|`. Duas listas vazias são iguais (1,0).
    public static func similaridade(_ a: [String], _ b: [String]) -> Double {
        let maior = max(a.count, b.count)
        guard maior > 0 else { return 1.0 }
        return 1.0 - Double(distanciaDeEdicao(a, b)) / Double(maior)
    }

    /// Similaridade entre dois textos, pelos seus tokens.
    public static func similaridade(_ a: String, _ b: String) -> Double {
        similaridade(tokens(a), tokens(b))
    }

    /// Similaridade de caracteres entre dois tokens já normalizados, para o "quase igual" do alinhamento (Algoritmo 2).
    public static func similaridadeDeCaracteres(_ a: String, _ b: String) -> Double {
        let ca = Array(a), cb = Array(b)
        let maior = max(ca.count, cb.count)
        guard maior > 0 else { return 1.0 }
        return 1.0 - Double(distanciaDeEdicao(ca, cb)) / Double(maior)
    }
}
