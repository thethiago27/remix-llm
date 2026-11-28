import Foundation

/// `Analise.resumo_para_llm`: tudo o que o LLM sabe da música, com a mesma ordem de chaves do Python. O `round(x, 1)` é o do Python
/// (`arredondarPython`). Com `stems == nil` o campo `stems_disponiveis` não aparece.
public func resumoParaLLM(_ analise: Analise, stems: Set<String>?) -> JSONValor {
    func inicio(_ compasso: Int) -> Double { analise.iniciosCompasso.indices.contains(compasso) ? analise.iniciosCompasso[compasso] : 0 }
    let secoes: [JSONValor] = analise.secoes.map { s in
        let ate = s.compassoInicio + min(s.compassos, 8)
        // `notas_baixo[a:b]` do Python: um corte fora da lista fica mais curto, nunca falha
        let faixa = analise.notasBaixo.isEmpty ? [] : Array(analise.notasBaixo[max(0, min(s.compassoInicio, analise.notasBaixo.count))..<max(0, min(ate, analise.notasBaixo.count))])
        let baixo = faixa.map { $0 >= 0 ? Notas.nomes[$0] : "-" }.joined(separator: " ")
        let acordes = analise.acordes.isEmpty ? "" : (s.compassoInicio..<max(s.compassoInicio, ate)).map { analise.nomeDoAcorde($0) }.joined(separator: " ")
        return [
            "id": .texto(s.id), "rotulo": .texto(s.rotulo), "compasso_inicio": .inteiro(Int64(s.compassoInicio)), "compassos": .inteiro(Int64(s.compassos)),
            "inicio_s": .real(arredondarPython(inicio(s.compassoInicio), casas: 1)), "energia": .real(s.energia), "vocal": .real(s.vocal),
            "baixo": .texto(baixo), "acordes": .texto(acordes),
        ]
    }
    var resumo: JSONValor = [
        "bpm": .real(arredondarPython(analise.bpm, casas: 1)), "tom": .texto(analise.tonalidade.nome), "camelot": .texto(analise.tonalidade.camelot),
        "duracao_s": .real(arredondarPython(analise.duracao, casas: 1)), "compassos": .inteiro(Int64(analise.nCompassos)), "secoes": .lista(secoes),
    ]
    if let stems {  // `sorted(stems)`: ordem dos pontos de código
        resumo = resumo.comChave("stems_disponiveis", .textos(stems.sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }))
    }
    return resumo
}
