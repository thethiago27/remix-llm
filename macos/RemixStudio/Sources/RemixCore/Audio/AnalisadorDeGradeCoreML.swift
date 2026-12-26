import CoreML
import Foundation

// Tarefa 47.8 (design de 09/12/2026, Frente C2, decisão do usuário): o modelo de beat e downbeat em CoreML (Beat This!, exportado offline com o
// coremltools para `.mlmodelc`) e a grade neural de uma música. O contrato do modelo: `mel_spec` Float32 [1, 1500, 128] (30 s de log-mel) e
// `beat_logits` e `downbeat_logits` [1, 1500]. A música passa pelas janelas do `split_predict_aggregate` do próprio beat_this (bordas de 6
// quadros descartadas, a última janela terminando no fim da música, a janela anterior valendo onde duas se sobrepõem): com outro janelamento
// (30 s com 5 s de média de Hann, o do design), o modelo perdeu 13 dos 94 downbeats de uma música real. O resultado vai para o alinhamento
// (`AlinhamentoDaGradeNeural`), que devolve a grade dos detalhes.

/// Um modelo de beat e downbeat que trabalha por janela.
public protocol ModeloDeGrade: Sendable {
    /// O nome do modelo nos detalhes ("beat-this-small-fp32-v1"), que entra na chave do cache da grade neural.
    var identificador: String { get }
    /// Os logits de beat e de downbeat de uma janela de `AnalisadorDeGrade.quadrosPorJanela` quadros de 128 bandas (linha a linha).
    func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float])
}

public enum ErroDaGradeNeural: Error, Sendable, Equatable, LocalizedError {
    case modelo(String)

    public var errorDescription: String? {
        switch self {
        case .modelo(let motivo): "O modelo de grade não rodou: \(motivo)."
        }
    }
}

/// O modelo compilado (`.mlmodelc`), carregado uma vez, com as unidades de cálculo que o sistema escolher (ANE, GPU e CPU).
public final class ModeloDeGradeCoreML: ModeloDeGrade, @unchecked Sendable {
    public let identificador: String
    private let modelo: MLModel
    private let trava = NSLock()  // uma previsão por vez: o MLModel não promete previsões simultâneas

    public init(compilado: URL, identificador: String, unidades: MLComputeUnits = .all) throws {
        let configuracao = MLModelConfiguration()
        configuracao.computeUnits = unidades
        do {
            modelo = try MLModel(contentsOf: compilado, configuration: configuracao)
        } catch {
            throw ErroDaGradeNeural.modelo("não abriu \(compilado.lastPathComponent) (\(error.localizedDescription))")
        }
        self.identificador = identificador
    }

    public func logits(janela: [Float]) throws -> (beat: [Float], downbeat: [Float]) {
        let quadros = AnalisadorDeGrade.quadrosPorJanela, bandas = LogMelDoBeatThis.bandas
        guard janela.count == quadros * bandas else { throw ErroDaGradeNeural.modelo("a janela tem \(janela.count) valores, não \(quadros * bandas)") }
        let entrada = try MLMultiArray(shape: [1, NSNumber(value: quadros), NSNumber(value: bandas)], dataType: .float32)
        let passos = entrada.strides.map(\.intValue)
        entrada.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, _ in
            for q in 0..<quadros {
                for b in 0..<bandas { destino[q * passos[1] + b * passos[2]] = janela[q * bandas + b] }
            }
        }
        let saida: MLFeatureProvider
        do {
            saida = try trava.withLock { try modelo.prediction(from: MLDictionaryFeatureProvider(dictionary: ["mel_spec": entrada])) }
        } catch {
            throw ErroDaGradeNeural.modelo(error.localizedDescription)
        }
        func ler(_ nome: String) throws -> [Float] {
            guard let valores = saida.featureValue(for: nome)?.multiArrayValue, valores.count == quadros else {
                throw ErroDaGradeNeural.modelo("a saída '\(nome)' não tem \(quadros) quadros")
            }
            let passo = valores.strides.last?.intValue ?? 1
            return (0..<quadros).map { valores[$0 * passo].floatValue }
        }
        return (try ler("beat_logits"), try ler("downbeat_logits"))
    }
}

public enum AnalisadorDeGrade {
    public static let quadrosPorJanela = 1500  // 30 s a 50 quadros por segundo
    /// Os quadros de cada borda da janela que o beat_this descarta: o modelo não treinou nas bordas (o max-pool da perda).
    public static let borda = 6

    /// Os começos das janelas, como o `split_piece` do beat_this com `avoid_short_end`: a primeira em −6, avançando 1488 quadros; numa música
    /// de mais de 1488 quadros, a última passa a terminar 6 quadros depois do fim.
    public static func iniciosDasJanelas(quadros: Int) -> [Int] {
        guard quadros > 0 else { return [] }
        let passo = quadrosPorJanela - 2 * borda
        var inicios = Array(stride(from: -borda, to: quadros - borda, by: passo))
        if quadros > passo { inicios[inicios.count - 1] = quadros - (quadrosPorJanela - borda) }
        return inicios
    }

    /// Os logits da música inteira (`quadros` quadros de 128 bandas em `mel`), como o `split_predict_aggregate` do beat_this
    /// (`overlap_mode="keep_first"`): cada janela de 1500 quadros começa em `iniciosDasJanelas`, com zeros antes do começo e depois do fim da
    /// música; de cada uma valem os quadros sem as 6 bordas (a primeira começa em −6, então todo quadro é coberto), e onde duas janelas se
    /// sobrepõem vale a anterior. A diferença: o modelo convertido tem a entrada fixa em 1500 quadros, e numa música de até 1488 quadros a
    /// janela única é completada com zeros até lá (o beat_this roda essa janela mais curta). `cancelado` é conferido antes de cada janela.
    public static func logits(mel: [Float], quadros: Int, modelo: any ModeloDeGrade,
                              cancelado: () -> Bool = { false }) throws -> (beat: [Float], downbeat: [Float]) {
        let bandas = LogMelDoBeatThis.bandas
        guard quadros > 0, mel.count == quadros * bandas else { return ([], []) }
        var beat = [Float](repeating: -1000, count: quadros), downbeat = beat  // o -1000 do beat_this; nenhum quadro fica nele
        var escrito = [Bool](repeating: false, count: quadros)
        for inicio in iniciosDasJanelas(quadros: quadros) {
            if cancelado() { throw CancellationError() }
            var janela = [Float](repeating: 0, count: quadrosPorJanela * bandas)
            let de = max(inicio, 0), ate = min(inicio + quadrosPorJanela, quadros)
            if ate > de {
                let destino = (de - inicio) * bandas
                janela.replaceSubrange(destino..<(destino + (ate - de) * bandas), with: mel[(de * bandas)..<(ate * bandas)])
            }
            let (b, d) = try modelo.logits(janela: janela)
            for j in borda..<(quadrosPorJanela - borda) {
                let quadro = inicio + j
                guard quadro >= 0, quadro < quadros, !escrito[quadro] else { continue }
                beat[quadro] = b[j]
                downbeat[quadro] = d[j]
                escrito[quadro] = true
            }
        }
        return (beat, downbeat)
    }

    /// A grade neural de um sinal mono a 22.050 Hz, alinhada à grade da análise; nula se o sinal for curto demais ou a análise não tiver compasso.
    public static func grade(sinal: [Float], analise: Analise, modelo: any ModeloDeGrade,
                             cancelado: () -> Bool = { false }) throws -> GradeNeural? {
        let mel = LogMelDoBeatThis.calcular(sinal)
        let quadros = mel.count / LogMelDoBeatThis.bandas
        let (beat, downbeat) = try logits(mel: mel, quadros: quadros, modelo: modelo, cancelado: cancelado)
        return AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: analise.iniciosCompasso, duracao: analise.duracao, beat: beat, downbeat: downbeat,
                                                modelo: modelo.identificador)
    }

    /// A grade com a bateria como segunda evidência, a do mix quando não há consenso ou o resultado não serve, e o que cada grupo de compassos fez.
    /// As duas entradas têm de vir dos mesmos pesos, com a mesma origem no tempo. Só o ensaio usa: a do app continua a do mix.
    static func gradeComConsenso(mix: LogitsDaGrade, bateria: LogitsDaGrade?, analise: Analise,
                                 modelo: String) -> (grade: GradeNeural?, relatorio: ConsensoDaGrade.Relatorio) {
        func alinhar(_ l: LogitsDaGrade, _ nome: String) -> GradeNeural? {
            AlinhamentoDaGradeNeural.alinhar(iniciosDaAnalise: analise.iniciosCompasso, duracao: analise.duracao, beat: l.beat, downbeat: l.downbeat, modelo: nome)
        }
        let doMix = alinhar(mix, modelo)
        let (juntos, relatorio) = ConsensoDaGrade.combinarComRelatorio(mix: mix, bateria: bateria, inicios: analise.iniciosCompasso)
        guard !relatorio.usados.isEmpty, let candidata = alinhar(juntos, modelo + "+" + ConsensoDaGrade.versao), let doMix else { return (doMix, relatorio) }
        // a fase da música só pode mudar para a que a maioria dos grupos com consenso apontou
        let contagem = (0..<4).map { fase in relatorio.fases.count { $0 == fase } }
        let faseConfere = candidata.deslocamentoTempos == doMix.deslocamentoTempos || contagem[candidata.deslocamentoTempos] * 2 > relatorio.fases.count
        let inicios = candidata.iniciosCompasso
        guard faseConfere, inicios.count == analise.iniciosCompasso.count, zip(inicios, inicios.dropFirst()).allSatisfy({ $0 < $1 }),
              let primeiro = inicios.first, let ultimo = inicios.last, primeiro >= 0, ultimo <= max(analise.duracao, analise.iniciosCompasso.last ?? 0)
        else { return (doMix, relatorio) }
        return (candidata, relatorio)
    }

    /// A grade neural da música: o mix decodificado, mono a 22.050 Hz pelo conversor do motor.
    public static func grade(musica: URL, analise: Analise, motor: MotorNativo, modelo: any ModeloDeGrade,
                             leitor: LeitorDeAudio? = nil) async throws -> GradeNeural? {
        let mono = try await motor.converter(musica, taxa: Double(LogMelDoBeatThis.taxa), canais: 1, via: leitor)
        return try grade(sinal: mono.copiarCanal(0), analise: analise, modelo: modelo) { Task.isCancelled }
    }
}
