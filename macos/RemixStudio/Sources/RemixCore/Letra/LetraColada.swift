import Foundation

// Feature da Letra (Componente 4, tarefa 4.1): lê o texto colado pelo usuário em linhas, descartando marcação de seção e marcas de repetição.
// Função pura: guarda a grafia original de cada linha para exibir e os tokens normalizados para o alinhamento (Algoritmo 2).

public struct LinhaColada: Sendable, Equatable {
    public let texto: String        // grafia original (para exibir)
    public let palavras: [String]   // tokens normalizados, na ordem

    public init(texto: String, palavras: [String]) {
        self.texto = texto
        self.palavras = palavras
    }
}

public enum LetraColada {
    public static func ler(_ texto: String) -> [LinhaColada] {
        var linhas: [LinhaColada] = []
        for bruta in texto.split(whereSeparator: \.isNewline) {
            let aparada = bruta.trimmingCharacters(in: .whitespaces)
            guard !aparada.isEmpty else { continue }
            if ehMarcacaoDeSecao(aparada) || ehMarcaDeRepeticao(aparada) { continue }
            linhas.append(LinhaColada(texto: aparada, palavras: NormalizacaoDaLetra.tokens(aparada)))
        }
        return linhas
    }

    /// Só marcação de seção entre colchetes, ex.: `[Refrão]`, `[Verso 1]`.
    private static func ehMarcacaoDeSecao(_ linha: String) -> Bool {
        linha.hasPrefix("[") && linha.hasSuffix("]")
    }

    /// Só marca de repetição: `x2`, `2x`, `(x2)`, `(2x)`, `bis`, com parênteses e espaços tolerados, sem distinguir maiúsculas.
    private static func ehMarcaDeRepeticao(_ linha: String) -> Bool {
        var t = linha.lowercased()
        if t.hasPrefix("(") && t.hasSuffix(")") { t = String(t.dropFirst().dropLast()) }
        let compacto = t.replacingOccurrences(of: " ", with: "")
        if compacto == "bis" { return true }
        if compacto.hasPrefix("x"), compacto.count > 1, compacto.dropFirst().allSatisfy(\.isNumber) { return true }
        if compacto.hasSuffix("x"), compacto.count > 1, compacto.dropLast().allSatisfy(\.isNumber) { return true }
        return false
    }
}
