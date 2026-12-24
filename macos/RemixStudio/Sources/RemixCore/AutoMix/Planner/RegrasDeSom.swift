import Foundation

/// O que o planejador segue e o `MixAuditor` cobra com os mesmos números, para um set não nascer com um defeito que a auditoria já conhece.
/// Os limites saíram da medição do set de 24/12.
public enum RegrasDeSom {
    // MARK: Efeitos de tensão

    /// Um efeito que cria tensão ou tira o grave: só faz sentido se a música volta inteira quando ele acaba. No meio de um drop, ele abre um
    /// buraco (um filter_sweep fora do lugar tirou 19 dB da música por 400 ms).
    public static func criaTensao(_ fx: EffectSpec) -> Bool {
        let modo: String? = if case .string(let m)? = fx.params["mode"] { m } else { nil }
        switch fx.kind {
        case .noiseRiser: return modo != "down"
        case .filterSweep: return modo == nil || modo!.hasPrefix("hp") || modo == "highpass"
        case .beatRepeat, .slipRoll: return true
        default: return false
        }
    }

    /// Onde a tensão resolve: os drops e os começos das seções de drop.
    static func resolucoes(_ facts: TrackFacts) -> [Int] {
        Set(facts.drops + facts.analysis.sections.filter { $0.label == .drop }.map { facts.analysis.grid.snapToBar(Double($0.startBeat)) }).sorted()
    }

    /// A resolução mais perto de `batida`, a no máximo um compasso dela.
    static func resolucao(perto batida: Int, em pontos: [Int], compasso: Int) -> Int? {
        pontos.min { abs($0 - batida) < abs($1 - batida) }.flatMap { abs($0 - batida) <= compasso ? $0 : nil }
    }

    // MARK: Loops

    /// Quanto, no máximo, o loop de saída pode ficar abaixo do que ele substitui.
    public static let quedaMaximaDoLoopDB = 2.5
    /// Quantas batidas antes da janela o loop de saída ainda pode buscar: o público acabou de ouvir aquele trecho.
    public static let alcanceDoLoop = 64

    /// Quanto o loop toca abaixo do trecho que ele substitui, em dB: o mais forte entre a janela e as 16 batidas antes dela.
    static func quedaDoLoop(inicio: Int, batidas: Int, cueOut: Int, janela: Int, perfil: BeatSpectralProfile) -> Double {
        func nivel(_ de: Int, _ ate: Int) -> Double? {
            let (a, b) = (max(0, de), min(perfil.count, ate))
            guard b > a else { return nil }
            return 10 * log10(perfil.rms[a..<b].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(b - a) + 1e-12)
        }
        let comeco = cueOut - janela
        guard let loop = nivel(inicio, inicio + batidas),
              let referencia = [nivel(comeco - 16, comeco), nivel(comeco, cueOut)].compactMap({ $0 }).max() else { return 0 }
        return referencia - loop
    }

    // MARK: Volume da janela

    /// Quanto o pior compasso da janela pode ficar abaixo das músicas em volta. No set de 24/12, as passagens boas ficaram em até 1,5 dB; o
    /// mashup sem base deu 12, e o fim de uma faixa sobre a pausa antes do drop da outra, 7.
    public static let quedaMaximaDaJanelaDB = 4.0
    /// A partir daqui o planejador já prefere outra janela.
    static let quedaToleradaNaEscolhaDB = 2.5

    /// A previsão, sem renderizar: a força de cada batida (o RMS da análise, no volume em que o set toca a faixa) vezes o fader de cada deck. Sem
    /// `ganhos`, dois faders de potência constante.
    static func quedaDaJanela(_ a: AutoMixTrackAnalysis, cueOut: Int, loopA: LoopSpec? = nil, _ b: AutoMixTrackAnalysis, cueIn: Int, batidas n: Int,
                              ganhos: (a: [Double], b: [Double])? = nil) -> Double {
        guard n > 0, a.profile.count > 0, b.profile.count > 0 else { return 0 }
        let escala = tempoScaleFor(bpmA: a.bpm, bpmB: b.bpm)
        func forca(_ t: AutoMixTrackAnalysis, _ batida: Int) -> Double {
            let rms = Double(t.profile.rms[min(max(0, batida), t.profile.count - 1)])
            return rms * rms * pow(10, (-14 - t.lufs) / 10)
        }
        func fader(_ curva: [Double], _ u: Double) -> Double {
            guard let ultimo = curva.last else { return 1 }
            let x = u * Double(curva.count - 1), i = Int(x)
            return i + 1 < curva.count ? curva[i] + (x - Double(i)) * (curva[i + 1] - curva[i]) : ultimo
        }
        func dB(_ x: [Double]) -> Double { 10 * log10(x.reduce(0, +) / Double(max(1, x.count)) + 1e-9) }
        let janela = (0..<n).map { j -> Double in
            let u = (Double(j) + 0.5) / Double(n)
            let (ga, gb) = ganhos.map { (fader($0.a, u), fader($0.b, u)) } ?? (cos(u * .pi / 2), sin(u * .pi / 2))
            let emA = loopA.map { Int($0.atBeat) + j % max(1, Int($0.lengthBeats)) } ?? cueOut - n + j
            return forca(a, emA) * ga * ga + forca(b, cueIn + Int(Double(j) / escala)) * gb * gb
        }
        let compasso = min(4, n)
        let pior = (0...(n - compasso)).map { dB(Array(janela[$0..<($0 + compasso)])) }.min() ?? 0
        let retorno = cueIn + Int(Double(n) / escala)
        return min(dB((1...8).map { forca(a, cueOut - n - $0) }), dB((0..<8).map { forca(b, retorno + $0) })) - pior
    }

    // MARK: Andamento

    /// Quanto cada deck foge do andamento original na janela, e o degrau no fim dela: a rampa constante segura o andamento de A, e B salta para o
    /// dele quando fica sozinho.
    static func esticamento(bpmA: Double, bpmB: Double, rampa: RampCurve) -> (maximo: Double, degrau: Double) {
        let b = bpmB * tempoScaleFor(bpmA: bpmA, bpmB: bpmB)
        guard bpmA > 0, b > 0 else { return (0, 0) }
        let deB = abs(bpmA / b - 1)
        return rampa == .constant ? (deB, deB) : (max(abs(b / bpmA - 1), deB), 0)
    }

    /// Acima disto o esticamento se ouve (voz arrastada, ataques borrados); o degrau se ouve bem antes.
    public static let esticamentoMaximo = 0.09
    public static let degrauMaximo = 0.015
}
