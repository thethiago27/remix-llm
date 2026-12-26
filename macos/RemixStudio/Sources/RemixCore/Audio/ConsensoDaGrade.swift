import Foundation

/// Os logits do modelo de grade, um por quadro de 20 ms.
public struct LogitsDaGrade: Equatable, Sendable {
    public var beat: [Float]
    public var downbeat: [Float]

    public init(beat: [Float], downbeat: [Float]) {
        self.beat = beat
        self.downbeat = downbeat
    }
}

/// A bateria como segunda evidência da grade (plano da grade rítmica, tarefa B3). O modelo ouve o mix e o stem da bateria em separado, e os logits
/// só se juntam onde os dois já concordam; em qualquer dúvida valem os do mix.
public enum ConsensoDaGrade {
    /// Muda quando a regra muda: entra na identidade da grade e do cache.
    public static let versao = "consenso-v1"
    static let compassosPorGrupo = 4
    static let minimoDePicos = 2
    /// A tolerância e mais um quadro, para o pico mais adiantado entrar com o vizinho dele.
    static let margem = AlinhamentoDaGradeNeural.tolerancia + 1 / AlinhamentoDaGradeNeural.quadrosPorSegundo

    /// Por que um grupo de compassos ficou com os logits do mix.
    enum Recusa: String, Sendable {
        case semBateria = "bateria ausente, não finita ou de outro tamanho"
        case poucosPicos = "menos de dois picos numa das entradas"
        case contagem = "contagens de batidas diferentes"
        case correspondencia = "uma batida sem par dentro da tolerância"
        case semApoio = "primeiro tempo sem dois downbeats na posição mais votada"
        case empate = "a votação do primeiro tempo empata"
        case fase = "o primeiro tempo em posições diferentes"
    }

    struct Relatorio: Equatable, Sendable {
        /// O primeiro compasso de cada grupo que juntou as duas entradas.
        var usados: [Int] = []
        var recusados: [Int: Recusa] = [:]
        /// O deslocamento do primeiro tempo em que as duas entradas concordaram, em cada grupo usado.
        var fases: [Int] = []
    }

    public static func combinar(mix: LogitsDaGrade, bateria: LogitsDaGrade?, inicios: [Double]) -> LogitsDaGrade {
        combinarComRelatorio(mix: mix, bateria: bateria, inicios: inicios).logits
    }

    static func combinarComRelatorio(mix: LogitsDaGrade, bateria: LogitsDaGrade?, inicios: [Double]) -> (logits: LogitsDaGrade, relatorio: Relatorio) {
        var saida = mix, relatorio = Relatorio()
        // só grupos inteiros: os compassos que sobram no fim ficam com o mix
        let grupos = Array(stride(from: 0, to: max(0, inicios.count - compassosPorGrupo), by: compassosPorGrupo))
        func finitos(_ l: LogitsDaGrade) -> Bool { (l.beat + l.downbeat).allSatisfy(\.isFinite) }
        guard let bateria, !mix.beat.isEmpty, [mix.downbeat, bateria.beat, bateria.downbeat].allSatisfy({ $0.count == mix.beat.count }),
              finitos(mix), finitos(bateria), zip(inicios, inicios.dropFirst()).allSatisfy({ $0 < $1 })
        else {
            for g in grupos { relatorio.recusados[g] = .semBateria }
            return (mix, relatorio)
        }
        let doMix = AlinhamentoDaGradeNeural.picos(mix.beat), daBateria = AlinhamentoDaGradeNeural.picos(bateria.beat)
        for g in grupos {
            let compassos = Array(inicios[g...(g + compassosPorGrupo)])
            // a borda fica logo antes da janela do primeiro tempo: ele pertence ao grupo que começa, e a virada que o antecede, ao que acaba
            let trecho = (compassos[0] - margem)..<(compassos[compassosPorGrupo] - margem)
            switch comparar(doMix.filter(trecho.contains), daBateria.filter(trecho.contains), mix: mix, bateria: bateria, compassos: compassos) {
            case .failure(let recusa):
                relatorio.recusados[g] = recusa.motivo
            case .success(let fase):
                relatorio.usados.append(g)
                relatorio.fases.append(fase)
                let quadros = AlinhamentoDaGradeNeural.quadrosPorSegundo
                let de = max(0, Int((trecho.lowerBound * quadros).rounded(.up))), ate = min(mix.beat.count, Int((trecho.upperBound * quadros).rounded(.up)))
                for q in de..<max(de, ate) {
                    saida.beat[q] = (mix.beat[q] + bateria.beat[q]) / 2
                    saida.downbeat[q] = (mix.downbeat[q] + bateria.downbeat[q]) / 2
                }
            }
        }
        return (saida, relatorio)
    }

    private struct SemConsenso: Error { let motivo: Recusa }

    /// O deslocamento do primeiro tempo em que as duas entradas concordam no grupo.
    private static func comparar(_ a: [Double], _ b: [Double], mix: LogitsDaGrade, bateria: LogitsDaGrade, compassos: [Double]) -> Result<Int, SemConsenso> {
        guard a.count >= minimoDePicos, b.count >= minimoDePicos else { return .failure(SemConsenso(motivo: .poucosPicos)) }
        guard a.count == b.count else { return .failure(SemConsenso(motivo: .contagem)) }
        guard zip(a, b).allSatisfy({ abs($0 - $1) <= AlinhamentoDaGradeNeural.tolerancia }) else { return .failure(SemConsenso(motivo: .correspondencia)) }
        return fase(mix.downbeat, compassos).flatMap { doMix in
            fase(bateria.downbeat, compassos).flatMap { $0 == doMix ? .success(doMix) : .failure(SemConsenso(motivo: .fase)) }
        }
    }

    /// O tempo mais votado, com o apoio de ao menos dois downbeats no limiar dos picos (0,5 cada). A parte dele no total não basta: entre quatro
    /// votos perto de zero, o maior também leva quase tudo.
    private static func fase(_ downbeat: [Float], _ compassos: [Double]) -> Result<Int, SemConsenso> {
        let votos = AlinhamentoDaGradeNeural.votos(iniciosDaAnalise: compassos, downbeat: downbeat), maior = votos.max() ?? 0
        guard maior >= Double(minimoDePicos) * 0.5 else { return .failure(SemConsenso(motivo: .semApoio)) }
        let primeiros = votos.indices.filter { maior - votos[$0] <= 1e-6 * maior }
        return primeiros.count == 1 ? .success(primeiros[0]) : .failure(SemConsenso(motivo: .empate))
    }
}
