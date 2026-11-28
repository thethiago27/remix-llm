import Foundation

/// A seleção não bateu com nenhuma seção. A mensagem é a do Python.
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
