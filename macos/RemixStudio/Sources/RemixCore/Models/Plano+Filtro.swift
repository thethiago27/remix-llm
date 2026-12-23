import Foundation

/// A seleção não bateu com nenhuma seção.
public struct ErroDeSelecao: Error, Equatable, Sendable, LocalizedError {
    public let mensagem: String
    public var errorDescription: String? { mensagem }
}

extension Plano {
    /// Seleciona um subconjunto das seções por nome (`"build,drop"`) ou por índice a partir de 1 (`"2,3"`), na ordem original. Sem tokens devolve o
    /// próprio plano; os campos globais (bpm, kit, tom, swing, transposição e justificativa) são preservados.
    public func filtrarSecoes(_ selecao: String) throws -> Plano {
        let tokens = selecao.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        if tokens.isEmpty { return self }
        let escolhidas = secoes.enumerated().filter { indice, secao in
            tokens.contains(String(indice + 1)) || tokens.contains(secao.nome.lowercased())
        }.map(\.element)
        if escolhidas.isEmpty {
            let disponiveis = secoes.enumerated().map { "\($0 + 1):\($1.nome)" }.joined(separator: ", ")
            throw ErroDeSelecao(mensagem: "Nenhuma seção corresponde a '\(selecao)'. Disponíveis: \(disponiveis).")
        }
        var filtrado = self
        filtrado.secoes = escolhidas
        return filtrado
    }
}

/// O preview parcial escolhido por clique nas seções do plano (item 4.2 do mapeamento de 22/12), no mesmo texto que `filtrarSecoes` lê:
/// números de seção a partir de 1, separados por vírgula. Um texto antigo com nomes ("build,drop") marca todas as seções com aquele nome.
public enum SelecaoDePreview {
    /// As seções (índices a partir de 0) que o texto escolhe entre `nomes`.
    public static func indices(de texto: String, nomes: [String]) -> Set<Int> {
        let tokens = Set(texto.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { !$0.isEmpty })
        return Set(nomes.indices.filter { tokens.contains(String($0 + 1)) || tokens.contains(nomes[$0].lowercased()) })
    }

    /// O texto do filtro para as seções escolhidas; vazio é a música inteira.
    public static func texto(de indices: Set<Int>) -> String {
        indices.sorted().map { String($0 + 1) }.joined(separator: ",")
    }

    /// Liga ou desliga uma seção na escolha do texto.
    public static func alternar(_ indice: Int, em texto: String, nomes: [String]) -> String {
        var escolhidas = indices(de: texto, nomes: nomes)
        if escolhidas.contains(indice) { escolhidas.remove(indice) } else { escolhidas.insert(indice) }
        return self.texto(de: escolhidas)
    }
}
