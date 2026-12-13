import Foundation

// Feature da Letra (Componente 7, tarefa 8.1, Algoritmo 5): o Resumo da Letra que vai no pedido do planejador v2. Função pura, ≤ 1.500 caracteres,
// cortada numa quebra de linha com marca. Recebe a `analise` além da Letra para listar as "seções sem letra" (a lista completa de seções vem dela).

extension Prompts {
    /// O teto do Resumo da Letra, em caracteres.
    public static let limiteDoResumoDaLetra = 1500
    static let marcaDeCorteDaLetra = "\n… (resumo cortado)"

    public static func resumoDaLetra(_ letra: LetraAlinhada, analise: Analise) -> String {
        var linhas: [String] = []

        var cabecalho = "Letra (origem \(origemLegivel(letra.origem)), idioma \(letra.idioma.isEmpty ? "?" : letra.idioma))"
        if let c = letra.confiancaMedia { cabecalho += ", confiança média \(doisDigitos(c))" }
        if let f = letra.fracaoAncorada { cabecalho += ", fração ancorada \(doisDigitos(f))" }
        linhas.append(cabecalho)
        if letra.origem == .transcrita { linhas.append("A transcrição pode errar palavras.") }
        if letra.alinhamentoFraco { linhas.append("Alinhamento fraco: a letra pode estar deslocada.") }

        if letra.semTempos {
            for linha in letra.linhas { linhas.append("- \(linha.texto)") }
        } else {
            for secao in analise.secoes {
                let daSecao = letra.linhas.filter { $0.secao == secao.id }
                guard let primeira = daSecao.first else { continue }
                linhas.append("\(secao.id) (\(secao.rotulo)): \"\(primeira.texto)\" — \(daSecao.count) \(daSecao.count == 1 ? "linha" : "linhas")")
            }
            let comLetra = Set(letra.linhas.compactMap(\.secao))
            let semLetra = analise.secoes.map(\.id).filter { !comLetra.contains($0) }
            if !semLetra.isEmpty { linhas.append("Sem letra: \(semLetra.joined(separator: ", "))") }
        }

        for g in letra.ganchos.prefix(3) {
            let secoes = g.secoes.isEmpty ? "" : " " + g.secoes.joined(separator: ", ")
            linhas.append("\(g.id) ×\(g.vezes):\(secoes) — \"\(g.texto)\"")
        }

        return cortar(linhas.joined(separator: "\n"))
    }

    private static func origemLegivel(_ origem: OrigemDaLetra) -> String {
        switch origem {
        case .transcrita: "transcrita"
        case .colada: "colada (corrigida)"
        case .coladaSemTempos: "colada (sem tempos)"
        }
    }

    private static func doisDigitos(_ x: Double) -> String { String(format: "%.2f", x) }

    /// Corta em até 1.500 caracteres numa quebra de linha, com a marca de corte. Sem quebra útil, corta no limite menos a marca.
    private static func cortar(_ texto: String) -> String {
        guard texto.count > limiteDoResumoDaLetra else { return texto }
        let alvo = limiteDoResumoDaLetra - marcaDeCorteDaLetra.count
        let prefixo = String(texto.prefix(max(0, alvo)))
        let corte = prefixo.lastIndex(of: "\n").map { String(prefixo[..<$0]) } ?? prefixo
        return corte + marcaDeCorteDaLetra
    }
}
