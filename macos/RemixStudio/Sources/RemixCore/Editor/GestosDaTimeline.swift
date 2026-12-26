/// Um loop desenhado na timeline: onde ele está no plano, a linha dele e os compassos em que toca no arranjo.
public struct BlocoDeLoop: Sendable, Equatable, Identifiable {
    /// A seção (o `indice` dela) e a posição do loop na lista da seção.
    public let secao: Int
    public let loop: Int
    /// A linha da faixa de loops, a partir de 0.
    public let linha: Int
    public let recurso: String
    public let papel: PapelDoLoop?
    public let volume: Double
    /// Os compassos da seção em que ele toca, a partir de 1.
    public let intervalo: ClosedRange<Int>
    /// O compasso do arranjo em que ele entra, a partir de 0.
    public let inicio: Int
    /// Toca a seção inteira.
    public let inteiro: Bool

    public var compassos: Int { intervalo.count }
    public var id: String { "\(secao).\(loop)" }
}

/// As contas dos gestos da timeline: do ponteiro, em compassos do arranjo, para a `OperacaoDoPlano`, já presa ao compasso e aos limites do
/// plano. A tela só desenha e aplica.
public enum GestosDaTimeline {
    public enum ParteDoLoop: Sendable { case corpo, comeco, fim }

    // MARK: Loops

    /// Os loops de todas as seções, com as linhas: o mesmo loop em seções vizinhas fica na mesma linha, para o olho seguir a camada.
    public static func blocos(_ secoes: [DocumentoDoPlano.Secao]) -> [BlocoDeLoop] {
        var saida: [BlocoDeLoop] = []
        var linhaAnterior: [String: Int] = [:]
        for secao in secoes {
            guard case .lista(let itens)? = secao.objeto["loops"] else {
                linhaAnterior = [:]
                continue
            }
            var linhaDoID: [String: Int] = [:]
            let ids = itens.map { item -> String in if case .objeto(let o) = item, case .texto(let id)? = o["id"] { id } else { "" } }
            var ocupadas = Set<Int>()
            for id in ids where linhaDoID[id] == nil {
                if let linha = linhaAnterior[id], ocupadas.insert(linha).inserted { linhaDoID[id] = linha }
            }
            for id in ids where linhaDoID[id] == nil {
                let livre = (0...).first { !ocupadas.contains($0) } ?? 0
                ocupadas.insert(livre)
                linhaDoID[id] = livre
            }
            for (posicao, item) in itens.enumerated() {
                guard case .objeto(let objeto) = item else { continue }
                func compasso(_ chave: String) -> Int? { if case .inteiro(let n)? = objeto[chave] { Int(clamping: n) } else { nil } }
                let intervalo = LoopDoPlano(id: "", entra: compasso("entra"), sai: compasso("sai")).intervalo(naSecaoDe: secao.compassos)
                let papel: PapelDoLoop? = if case .texto(let nome)? = objeto["papel"] { PapelDoLoop(rawValue: nome) } else { nil }
                saida.append(BlocoDeLoop(secao: secao.indice, loop: posicao, linha: linhaDoID[ids[posicao]] ?? posicao, recurso: ids[posicao], papel: papel,
                                         volume: objeto["volume"]?.comoNumero ?? 1, intervalo: intervalo, inicio: secao.inicio + intervalo.lowerBound - 1,
                                         inteiro: intervalo == 1...secao.compassos))
            }
            linhaAnterior = linhaDoID
        }
        return saida
    }

    /// O arrasto de um loop, do compasso onde o ponteiro o pegou até onde está; `nil` quando nada muda. O corpo leva o loop, também para outra
    /// seção (o que tocava a seção inteira toca a outra inteira); as bordas mudam a entrada e a saída.
    public static func arrastar(_ bloco: BlocoDeLoop, parte: ParteDoLoop, de inicio: Double, ate fim: Double,
                                secoes: [DocumentoDoPlano.Secao]) -> OperacaoDoPlano? {
        guard let origem = secoes.first(where: { $0.indice == bloco.secao }) else { return nil }
        let andou = Int((fim - inicio).rounded())
        var destino = origem
        var intervalo = bloco.intervalo
        switch parte {
        case .comeco:
            intervalo = min(max(1, bloco.intervalo.lowerBound + andou), bloco.intervalo.upperBound)...bloco.intervalo.upperBound
        case .fim:
            intervalo = bloco.intervalo.lowerBound...max(bloco.intervalo.lowerBound, min(origem.compassos, bloco.intervalo.upperBound + andou))
        case .corpo:
            destino = secao(em: fim, secoes) ?? origem
            if bloco.inteiro {
                intervalo = 1...destino.compassos
            } else {
                let tamanho = min(bloco.compassos, destino.compassos)
                let entra = min(max(1, bloco.inicio + andou - destino.inicio + 1), destino.compassos - tamanho + 1)
                intervalo = entra...(entra + tamanho - 1)
            }
        }
        guard destino.indice != origem.indice || intervalo != bloco.intervalo else { return nil }
        return .moverLoop(secao: bloco.secao, loop: bloco.loop, paraSecao: destino.indice, entra: intervalo.lowerBound, sai: intervalo.upperBound)
    }

    /// Um loop da biblioteca solto num ponto do arranjo: entra no compasso do ponteiro, preso ao `passo`, e vai até o fim da seção.
    public static func soltar(_ id: String, papel: PapelDoLoop?, em compasso: Double, passo: Int, secoes: [DocumentoDoPlano.Secao]) -> OperacaoDoPlano? {
        guard let secao = secao(em: compasso, secoes) else { return nil }
        let dentro = max(0, Int(compasso.rounded(.down)) - secao.inicio)
        let entra = min(dentro / max(1, passo) * max(1, passo), secao.compassos - 1) + 1
        return .adicionarLoop(secao: secao.indice, id: id, papel: papel, entra: entra == 1 ? nil : entra)
    }

    /// De quantos em quantos compassos o solto se prende: com a timeline afastada, um compasso é estreito demais para mirar.
    public static func passoDoEncaixe(pontosPorCompasso: Double) -> Int { pontosPorCompasso >= 20 ? 1 : pontosPorCompasso >= 12 ? 2 : 4 }

    // MARK: Seções

    /// A seção que tem o compasso (com fração) do arranjo; fora dele, a primeira ou a última.
    public static func secao(em compasso: Double, _ secoes: [DocumentoDoPlano.Secao]) -> DocumentoDoPlano.Secao? {
        secoes.first { compasso < Double($0.inicio + $0.compassos) } ?? secoes.last
    }

    /// O arrasto de uma seção para outro lugar da ordem; `nil` quando ela volta para onde estava.
    public static func moverSecao(_ indice: Int, ate compasso: Double, secoes: [DocumentoDoPlano.Secao]) -> OperacaoDoPlano? {
        // com uma seção fora do formato no meio, os índices do desenho não são os do plano
        guard secoes.map(\.indice) == Array(0..<secoes.count) else { return nil }
        let destino = secoes.filter { $0.indice != indice && Double($0.inicio) + Double($0.compassos) / 2 < compasso }.count
        return destino == indice ? nil : .moverSecao(indice, para: destino)
    }

    /// A borda direita da seção arrastada, em passos de 4 compassos, de 4 a 32 e sem passar do máximo do remix; `nil` quando nada muda.
    public static func redimensionar(_ secao: DocumentoDoPlano.Secao, de inicio: Double, ate fim: Double, secoes: [DocumentoDoPlano.Secao]) -> OperacaoDoPlano? {
        let passo = LimitesDoPlano.passoDaSecao, faixa = LimitesDoPlano.compassosDaSecao
        let outras = secoes.reduce(0) { $0 + $1.compassos } - secao.compassos
        let teto = min(faixa.upperBound, (LimitesDoPlano.maximoDeCompassos - outras) / passo * passo)
        let pedido = Int(((Double(secao.compassos) + fim - inicio) / Double(passo)).rounded()) * passo
        let novo = max(faixa.lowerBound, min(teto, pedido))
        return novo == secao.compassos ? nil : .redimensionarSecao(secao.indice, compassos: novo)
    }

    /// Onde a seção pode ser dividida: de 4 em 4 compassos, menos no fim dela.
    public static func cortes(_ secao: DocumentoDoPlano.Secao) -> [Int] {
        Array(stride(from: LimitesDoPlano.passoDaSecao, to: secao.compassos, by: LimitesDoPlano.passoDaSecao))
    }

    /// Quantos compassos ainda cabem no remix.
    public static func compassosLivres(_ secoes: [DocumentoDoPlano.Secao]) -> Int {
        max(0, LimitesDoPlano.maximoDeCompassos - secoes.reduce(0) { $0 + $1.compassos })
    }
}
