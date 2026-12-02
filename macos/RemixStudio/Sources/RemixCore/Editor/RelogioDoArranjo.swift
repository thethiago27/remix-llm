/// O relógio do render que toca (Requisito 2.11): converte segundos em compassos com o BPM do `plano.json` e os marcos do `render.json` desse
/// render, nunca com o `bpm` do texto editado (R1-M3). O compasso dura 240/bpm segundos (4 tempos); com marcos, o começo de cada seção vem do
/// `inicio_s` dela, e dentro da seção vale a conta.
public struct RelogioDoArranjo: Sendable, Equatable {
    /// A posição do player pode ficar a um fio do começo de um compasso (os marcos vêm em amostras arredondadas); `andar` conta isso como o começo.
    static let tolerancia = 1e-6

    private let segundosPorCompasso: Double
    private let marcos: [MarcoDoRemix]
    /// O primeiro compasso de cada marco no arranjo.
    private let inicios: [Int]
    /// O total de compassos do `plano.json` do render, que é o fim do arranjo quando o render não tem marcos (R4-M5).
    private let compassosDoRender: Int?

    public init(bpmDoRender: Double, marcos: [MarcoDoRemix], compassosDoRender: Int? = nil) {
        segundosPorCompasso = 240 / bpmDoRender
        self.marcos = marcos
        self.compassosDoRender = compassosDoRender
        var inicio = 0
        inicios = marcos.map { marco in
            defer { inicio += marco.compassos }
            return inicio
        }
    }

    public func segundos(doCompasso compasso: Double) -> Double {
        guard let k = marco(onde: { Double(inicios[$0]) <= compasso }) else { return compasso * segundosPorCompasso }
        return marcos[k].inicioS + (compasso - Double(inicios[k])) * segundosPorCompasso
    }

    public func compasso(emSegundos segundos: Double) -> Double {
        guard let k = marco(onde: { marcos[$0].inicioS <= segundos }) else { return segundos / segundosPorCompasso }
        let dentro = Double(inicios[k]) + (segundos - marcos[k].inicioS) / segundosPorCompasso
        // entre o fim da conta de uma seção e o inicio_s da seguinte, a cabeça espera no fim dela, sem voltar
        return k < marcos.count - 1 ? min(dentro, Double(inicios[k] + marcos[k].compassos)) : dentro
    }

    /// Anda `compassos` para a frente ou para trás, até o começo de um compasso; para trás, do meio de um compasso, vai ao começo dele. Não passa
    /// do começo nem do fim do arranjo.
    public func andar(_ compassos: Int, de segundos: Double) -> Double {
        let atual = compasso(emSegundos: segundos)
        let base = abs(atual - atual.rounded()) <= Self.tolerancia ? atual.rounded() : atual
        let alvo = (compassos < 0 ? base.rounded(.up) : base.rounded(.down)) + Double(compassos)
        // o fim do arranjo vem dos marcos; sem eles (render importado do Python, que não tem render.json), do total de compassos do plano.json
        // desse render (R4-M5); sem os dois, só o começo limita
        let fim = marcos.last.map { Double(inicios[inicios.count - 1] + $0.compassos) } ?? compassosDoRender.map(Double.init) ?? .infinity
        return self.segundos(doCompasso: min(max(alvo, 0), fim))
    }

    /// O marco da seção onde a posição cai: o último que começa até ela, ou o primeiro, antes dele; `nil` sem marcos.
    private func marco(onde comecaAte: (Int) -> Bool) -> Int? {
        guard !marcos.isEmpty else { return nil }
        return marcos.indices.last(where: comecaAte) ?? 0
    }
}
