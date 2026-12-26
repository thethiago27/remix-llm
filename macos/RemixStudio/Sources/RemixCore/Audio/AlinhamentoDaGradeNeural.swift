import Foundation

// Tarefa 47.8 (design de 09/12/2026, Frente C2, decisão do usuário): o pós-processamento determinístico da grade neural. O modelo de beat e
// downbeat (Beat This!) dá um logit por quadro de 20 ms para cada um; daqui sai a grade que vai para os detalhes, em `grade_neural`, sem
// mudar a contagem dos compassos da análise (as seções, os acordes, as notas do baixo e as sílabas ficam nos mesmos índices):
//   1. a votação circular: em cada compasso da análise, a probabilidade de downbeat perto de cada um dos 4 tempos; o tempo que junta mais
//      é o tempo 1 de verdade, e `deslocamento_tempos` é quantos tempos ele fica depois do início do compasso da análise. A confiança é a
//      parte desse tempo no total (0,25 quando os quatro empatam; perto de 1 quando só ele tem downbeat);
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

    /// A votação circular: o deslocamento do tempo 1 (de 0 a 3 tempos) e a parte dele no total; (0, 0) sem downbeat nenhum.
    public static func votacao(iniciosDaAnalise inicios: [Double], downbeat: [Float]) -> (deslocamento: Int, confianca: Double) {
        let votos = votos(iniciosDaAnalise: inicios, downbeat: downbeat)
        let total = votos.reduce(0, +)
        guard total > 1e-9 else { return (0, 0) }
        let melhor = votos.indices.max { votos[$0] < votos[$1] || (votos[$0] == votos[$1] && $0 > $1) } ?? 0
        return (melhor, votos[melhor] / total)
    }

    /// A grade neural a partir dos inícios da análise e dos logits do modelo (um por quadro, os dois do mesmo tamanho). Nula com menos de um
    /// compasso ou sem logits.
    public static func alinhar(iniciosDaAnalise inicios: [Double], duracao: Double, beat: [Float], downbeat: [Float], modelo: String) -> GradeNeural? {
        guard inicios.count >= 2, !downbeat.isEmpty, beat.count == downbeat.count else { return nil }
        let (deslocamento, confianca) = votacao(iniciosDaAnalise: inicios, downbeat: downbeat)
        let fim = max(duracao, inicios[inicios.count - 1])
        let downbeats = picos(downbeat)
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
