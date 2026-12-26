import Foundation

// Tarefa 47.8 (design de 09/12/2026, Frente C2, decisão do usuário): o pós-processamento determinístico da grade neural. O modelo de beat e
// downbeat (Beat This!) dá um logit por quadro de 20 ms para cada um; daqui sai a grade que vai para os detalhes, em `grade_neural`, sem
// mudar a contagem dos compassos da análise (as seções, os acordes, as notas do baixo e as sílabas ficam nos mesmos índices):
//   1. a votação circular: em cada compasso da análise, a probabilidade de downbeat perto de cada um dos 4 tempos; o tempo que junta mais
//      é o tempo 1 de verdade, e `deslocamento_tempos` é quantos tempos ele fica depois do início do compasso da análise. A confiança é a
//      parte desse tempo em tudo o que o modelo ouviu, inclusive os downbeats que não caem em tempo nenhum (0,25 quando os quatro empatam;
//      perto de 1 quando só ele tem downbeat). Quando ela é baixa e os downbeats estão todos a um mesmo desvio da grade, é a análise que
//      começou fora do lugar: todos os inícios andam esse desvio, e a votação é refeita;
//   2. cada um dos nCompassos() + 1 inícios anda esse deslocamento (um quarto do compasso dele por tempo) e encaixa no pico de downbeat que
//      está a até 70 ms; sem pico perto, fica onde andou. Nada sai de [0, duração], e os inícios continuam crescentes;
//   3. o bpm sai da mediana dos intervalos entre os picos de beat (só informativo: o render não o usa). Quando ele não bate com os compassos
//      da análise (a análise tomou 3 tempos por um compasso, por exemplo), a grade leva também os picos, para o AutoMix refazer a grade.

/// A grade neural de uma análise, o objeto `grade_neural` dos detalhes.
public struct GradeNeural: Sendable, Equatable {
    public var modelo: String
    public var iniciosCompasso: [Double]
    public var bpm: Double
    public var deslocamentoTempos: Int
    public var confiancaDownbeat: Double
    /// Os picos de beat e de downbeat do modelo, em segundos; só quando `discordaDosCompassos`.
    public var batidas: [Double]?
    public var downbeats: [Double]?

    public init(modelo: String, iniciosCompasso: [Double], bpm: Double, deslocamentoTempos: Int, confiancaDownbeat: Double,
                batidas: [Double]? = nil, downbeats: [Double]? = nil) {
        self.modelo = modelo
        self.iniciosCompasso = iniciosCompasso
        self.bpm = bpm
        self.deslocamentoTempos = deslocamentoTempos
        self.confiancaDownbeat = confiancaDownbeat
        self.batidas = batidas
        self.downbeats = downbeats
    }

    /// Diferença relativa de andamento a partir da qual as duas grades não podem ser a mesma. Nas músicas certas ela fica abaixo de 2,5%.
    public static let discordanciaMaxima = 0.04

    /// Os dois andamentos são o mesmo, ou um é o dobro do outro (as batidas continuam caindo nas batidas).
    public static func andamentosConcordam(_ a: Double, _ b: Double) -> Bool {
        guard a > 0, b > 0 else { return false }
        return [0.5, 1, 2].contains { abs(a / (b * $0) - 1) <= discordanciaMaxima }
    }

    /// O andamento medido pelo modelo não é o dos compassos da análise.
    public var discordaDosCompassos: Bool {
        let compassos = zip(iniciosCompasso.dropFirst(), iniciosCompasso).map { $0 - $1 }.filter { $0 > 0 }.sorted()
        guard bpm > 0, !compassos.isEmpty else { return false }
        return !Self.andamentosConcordam(bpm, 240 / compassos[compassos.count / 2])
    }

    public var json: JSONValor {
        var campos: [(String, JSONValor)] = [
            ("modelo", .texto(modelo)), ("inicios_compasso_s", .lista(iniciosCompasso.map { .real($0) })), ("bpm", .real(bpm)),
            ("deslocamento_tempos", .inteiro(Int64(deslocamentoTempos))), ("confianca_downbeat", .real(confiancaDownbeat)),
        ]
        if let batidas { campos.append(("batidas_s", .lista(batidas.map { .real($0) }))) }
        if let downbeats { campos.append(("downbeats_s", .lista(downbeats.map { .real($0) }))) }
        return .objeto(ObjetoJSON(campos))
    }

    /// Lida de volta do JSON (o cache da grade neural); nula se faltar um campo.
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json, case .texto(let modelo)? = o["modelo"], case .lista(let inicios)? = o["inicios_compasso_s"],
              let bpm = o["bpm"]?.comoNumero, case .inteiro(let deslocamento)? = o["deslocamento_tempos"],
              let confianca = o["confianca_downbeat"]?.comoNumero else { return nil }
        let valores = inicios.compactMap(\.comoNumero)
        guard valores.count == inicios.count else { return nil }
        func tempos(_ chave: String) -> [Double]? {
            guard case .lista(let itens)? = o[chave] else { return nil }
            return itens.compactMap(\.comoNumero)
        }
        self.init(modelo: modelo, iniciosCompasso: valores, bpm: bpm, deslocamentoTempos: Int(deslocamento), confiancaDownbeat: confianca,
                  batidas: tempos("batidas_s"), downbeats: tempos("downbeats_s"))
    }
}

public enum AlinhamentoDaGradeNeural {
    /// Os quadros do modelo: 50 por segundo (hop de 441 amostras a 22.050 Hz).
    public static let quadrosPorSegundo = 50.0
    /// O máximo local em ±3 quadros, como o pós-processamento mínimo do Beat This! (max-pool de 7 quadros).
    public static let raioDoPico = 3
    /// A janela da votação e do encaixe: ±70 ms.
    public static let tolerancia = 0.07

    /// Abaixo disto o render usa a grade da análise: a `CONFIANCA_MINIMA_DA_GRADE_NEURAL` do motor (`grade_neural.hpp`).
    public static let confiancaMinima = 0.60
    /// Quantos downbeats o tempo mais votado precisa ter para valer.
    static let minimoDeDownbeats = 2
    /// Quantos downbeats no mesmo desvio fazem a grade inteira andar.
    static let minimoParaAndar = 4

    static func probabilidade(_ logit: Float) -> Double { 1 / (1 + exp(-Double(logit))) }

    /// Os tempos (em segundos) dos picos de uma curva de logits: o quadro com logit acima de 0 (probabilidade acima de 0,5) que é o maior em
    /// ±3 quadros (num platô, o primeiro), com a posição fina pela parábola da probabilidade nos dois vizinhos.
    public static func picos(_ logits: [Float]) -> [Double] {
        let p = logits.map(probabilidade)
        var saida: [Double] = []
        for i in p.indices where logits[i] > 0 {
            let janela = max(0, i - raioDoPico)...min(p.count - 1, i + raioDoPico)
            // o maior da janela, e o primeiro dele num platô
            guard janela.allSatisfy({ p[$0] <= p[i] }), !(janela.lowerBound..<i).contains(where: { p[$0] == p[i] }) else { continue }
            var fino = Double(i)
            if i > 0 && i + 1 < p.count {
                let curvatura = p[i - 1] - 2 * p[i] + p[i + 1]
                if curvatura < 0 { fino += max(-0.5, min(0.5, 0.5 * (p[i - 1] - p[i + 1]) / curvatura)) }
            }
            saida.append(fino / quadrosPorSegundo)
        }
        return saida
    }

    /// A maior probabilidade em `t` ± a tolerância.
    static func ativacao(_ p: [Double], em t: Double) -> Double {
        let primeiro = max(0, Int(((t - tolerancia) * quadrosPorSegundo).rounded(.up)))
        let ultimo = min(p.count - 1, Int(((t + tolerancia) * quadrosPorSegundo).rounded(.down)))
        guard primeiro <= ultimo else { return 0 }
        return p[primeiro...ultimo].max() ?? 0
    }

    /// A soma das ativações de downbeat em cada um dos 4 tempos dos compassos.
    static func votos(iniciosDaAnalise inicios: [Double], downbeat: [Float]) -> [Double] {
        let p = downbeat.map(probabilidade)
        var votos = [Double](repeating: 0, count: 4)
        for k in 0..<(inicios.count - 1) {
            let tempo = (inicios[k + 1] - inicios[k]) / 4
            for j in 0..<4 { votos[j] += ativacao(p, em: inicios[k] + Double(j) * tempo) }
        }
        return votos
    }

    /// A votação circular: o deslocamento do tempo 1 (de 0 a 3 tempos) e a parte dele no total, que junta os votos dos 4 tempos e os downbeats
    /// que não caem em nenhum. (0, 0) com menos de dois downbeats no tempo mais votado: entre votos perto de zero, o maior também leva quase tudo.
    public static func votacao(iniciosDaAnalise inicios: [Double], downbeat: [Float]) -> (deslocamento: Int, confianca: Double) {
        let votos = votos(iniciosDaAnalise: inicios, downbeat: downbeat)
        let melhor = votos.indices.max { votos[$0] < votos[$1] || (votos[$0] == votos[$1] && $0 > $1) } ?? 0
        let p = downbeat.map(probabilidade)
        var noTempo = 0, fora = 0.0
        for posicao in posicoes(picos(downbeat), em: inicios) {
            if abs(posicao.desvio) > tolerancia { fora += ativacao(p, em: posicao.pico) } else if posicao.tempo == melhor { noTempo += 1 }
        }
        guard noTempo >= min(minimoDeDownbeats, inicios.count - 1) else { return (0, 0) }
        return (melhor, votos[melhor] / (votos.reduce(0, +) + fora))
    }

    /// Onde cada pico cai na grade: o tempo mais próximo no compasso (de 0 a 3) e a distância até ele, em segundos. Só os picos dentro da grade.
    private static func posicoes(_ picos: [Double], em inicios: [Double]) -> [(pico: Double, tempo: Int, desvio: Double, compasso: Double)] {
        var saida: [(pico: Double, tempo: Int, desvio: Double, compasso: Double)] = [], k = 0
        for pico in picos {
            while k + 2 < inicios.count, inicios[k + 1] <= pico { k += 1 }
            guard k + 1 < inicios.count, pico >= inicios[0] - tolerancia, pico <= inicios[inicios.count - 1] + tolerancia else { continue }
            let compasso = inicios[k + 1] - inicios[k]
            let tempos = ((pico - inicios[k]) * 4 / compasso).rounded()
            saida.append((pico, Int(tempos) % 4, pico - inicios[k] - tempos * compasso / 4, compasso))
        }
        return saida
    }

    /// O desvio comum dos downbeats até o tempo mais próximo, em segundos: a mediana do maior grupo deles que cabe em ± a tolerância na mesma
    /// posição do compasso. Nulo se o grupo tem menos de 4 downbeats ou menos da parte que a confiança mínima pede.
    static func desvioConstante(iniciosDaAnalise inicios: [Double], downbeats: [Double]) -> Double? {
        let posicoes = posicoes(downbeats, em: inicios)
        // no compasso circular: perto do meio de um tempo, o vizinho mais próximo de cada pico pode ser outro
        let voltas = posicoes.map { Double($0.tempo) * $0.compasso / 4 + $0.desvio }
        var grupo: [Double] = [], centro = 0
        for i in posicoes.indices {
            let distancias = voltas.map { ($0 - voltas[i]).remainder(dividingBy: posicoes[i].compasso) }.filter { abs($0) <= tolerancia }
            if distancias.count > grupo.count { (grupo, centro) = (distancias, i) }
        }
        guard grupo.count >= minimoParaAndar, Double(grupo.count) >= confiancaMinima * Double(posicoes.count) else { return nil }
        return (posicoes[centro].desvio + grupo.sorted()[grupo.count / 2]).remainder(dividingBy: posicoes[centro].compasso / 4)
    }

    /// A grade neural a partir dos inícios da análise e dos logits do modelo (um por quadro, os dois do mesmo tamanho). Nula com menos de um
    /// compasso ou sem logits.
    public static func alinhar(iniciosDaAnalise inicios: [Double], duracao: Double, beat: [Float], downbeat: [Float], modelo: String) -> GradeNeural? {
        guard inicios.count >= 2, !downbeat.isEmpty, beat.count == downbeat.count else { return nil }
        let fim = max(duracao, inicios[inicios.count - 1])
        let downbeats = picos(downbeat)
        var inicios = inicios, (deslocamento, confianca) = votacao(iniciosDaAnalise: inicios, downbeat: downbeat)
        if confianca < confiancaMinima, let desvio = desvioConstante(iniciosDaAnalise: inicios, downbeats: downbeats) {
            let andados = inicios.map { $0 + desvio }, nova = votacao(iniciosDaAnalise: andados, downbeat: downbeat)
            if nova.confianca >= confiancaMinima { (inicios, deslocamento, confianca) = (andados, nova.deslocamento, nova.confianca) }
        }
        var alinhados: [Double] = []
        alinhados.reserveCapacity(inicios.count)
        for k in inicios.indices {
            let compasso = k + 1 < inicios.count ? inicios[k + 1] - inicios[k] : inicios[k] - inicios[k - 1]
            let andado = min(inicios[k] + Double(deslocamento) * compasso / 4, fim)
            let perto = downbeats.min { abs($0 - andado) < abs($1 - andado) }.flatMap { abs($0 - andado) <= tolerancia ? $0 : nil }
            var t = min(max(perto ?? andado, 0), fim)
            if let anterior = alinhados.last, !(t > anterior) {
                t = andado  // o encaixe não pode passar o início anterior; andado, ele não passa (os compassos têm duração)
                guard t > anterior else { return nil }
            }
            alinhados.append(t)
        }
        let batidas = picos(beat)
        let intervalos = zip(batidas.dropFirst(), batidas).map { $0 - $1 }.filter { $0 > 0 }.sorted()
        let bpm: Double
        if !intervalos.isEmpty {
            bpm = 60 / intervalos[intervalos.count / 2]
        } else {
            let compassos = zip(alinhados.dropFirst(), alinhados).map { $0 - $1 }.sorted()
            bpm = 240 / compassos[compassos.count / 2]
        }
        var grade = GradeNeural(modelo: modelo, iniciosCompasso: alinhados, bpm: bpm, deslocamentoTempos: deslocamento, confiancaDownbeat: confianca)
        if grade.discordaDosCompassos { (grade.batidas, grade.downbeats) = (batidas, downbeats) }
        return grade
    }
}
