import Foundation

/// Os padrões de uma camada como um grafo: cada vértice é um padrão num ponto (complexidade, intensidade), e cada aresta diz quanto é natural ir de
/// um para o outro, pela semelhança do ritmo. A caminhada escolhe compasso a compasso e é determinística para o mesmo sorteio.
struct GrafoDePadroes<Padrao: PadraoDoGrafo>: Sendable {
    /// Como a camada se relaciona com o ritmo seguido.
    enum RelacaoComAClave: Sendable { case acompanha, responde }

    struct Escolha: Sendable {
        let padrao: Padrao
        /// Qual dos compassos do padrão toca.
        let parte: Int
    }

    let padroes: [Padrao]
    private let arestas: [[Double]]

    init(_ padroes: [Padrao]) {
        self.padroes = padroes
        arestas = padroes.map { a in padroes.map { b in 0.3 + 0.7 * (ClaveRitmica.correlacao(a.acentos, b.acentos) + 1) / 2 } }
    }

    /// Um padrão por compasso; vazia quando não há padrões ou o filtro tirou todos. Dentro da frase de 4 compassos o padrão tende a ficar, no
    /// último dela pode variar, e entre frases o que já tocou perde peso.
    func caminhar(compassos: Int, x: Double, y: Double, clave: ClaveRitmica? = nil, relacao: RelacaoComAClave = .acompanha,
                  peso: (Padrao) -> Double = { _ in 1 }, sorteio: inout Pcg64) -> [Escolha] {
        let fixos = padroes.map { p -> Double in
            let d = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y)
            return max(0, peso(p)) * exp(-9 * d) * afinidade(p, clave, relacao)
        }
        guard compassos > 0, fixos.contains(where: { $0 > 0 }) else { return [] }
        var escolhas: [Escolha] = []
        var anterior: Int?
        var usos = [Int](repeating: 0, count: padroes.count)
        while escolhas.count < compassos {
            let naFrase = escolhas.count % 4
            let pesos = padroes.indices.map { i -> Double in
                guard fixos[i] > 0 else { return 0 }
                guard let anterior else { return fixos[i] }
                // a variação cabe no fim da frase; a troca de verdade, no começo da próxima
                let ficar = i == anterior ? [1.2, 40, 25, 3][naFrase] : 1
                let repetido = naFrase == 0 ? pow(0.75, Double(usos[i])) : 1
                return fixos[i] * arestas[anterior][i] * ficar * repetido
            }
            let i = Self.sortear(pesos, &sorteio)
            if anterior != i || naFrase == 0 { usos[i] += 1 }
            anterior = i
            for parte in 0..<padroes[i].compassos where escolhas.count < compassos { escolhas.append(Escolha(padrao: padroes[i], parte: parte)) }
        }
        return escolhas
    }

    /// De 0,4 a 1,6: o ritmo seguido inclina a escolha, sem decidir sozinho.
    private func afinidade(_ p: Padrao, _ clave: ClaveRitmica?, _ relacao: RelacaoComAClave) -> Double {
        guard let clave, !clave.vazia else { return 1 }
        switch relacao {
        case .acompanha: return 1 + 0.6 * clave.correlacao(com: p.acentos)
        case .responde: return 0.4 + 1.2 * clave.espacoLivre(para: p.acentos)
        }
    }

    /// Um índice com probabilidade proporcional ao peso. Gasta sempre um número do sorteio, para um peso novo não deslocar o resto da caminhada.
    static func sortear(_ pesos: [Double], _ sorteio: inout Pcg64) -> Int {
        let total = pesos.reduce(0, +), alvo = sorteio.random() * total
        var soma = 0.0
        for (i, peso) in pesos.enumerated() where peso > 0 {
            soma += peso
            if alvo < soma { return i }
        }
        return pesos.lastIndex { $0 > 0 } ?? 0
    }
}
