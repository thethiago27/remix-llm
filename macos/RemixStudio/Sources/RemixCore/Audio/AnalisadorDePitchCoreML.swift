import CoreML
import Foundation

// Frente 2 (F-CHOPS-PITCH-NEURAL): extrator neural de contorno F0 vocal em CoreML (SwiftF0 FP32, licença MIT).
// Contrato do modelo: entrada `audio` Float32 [1, 16000] (1 s a 16 kHz) e saídas `pitch_hz` [1, 62] e `confidence` [1, 62] (hop de 256 amostras = 16 ms).

/// O contorno F0 vocal extraído pelo modelo neural, correspondente ao objeto `f0_vocal` lido pelo motor C++.
public struct PitchVocalNeural: Sendable, Equatable {
    public var modelo: String
    public var taxaHz: Double
    public var hopAmostras: Int
    public var f0Hz: [Double]
    public var confianca: [Double]

    public init(modelo: String, taxaHz: Double, hopAmostras: Int, f0Hz: [Double], confianca: [Double]) {
        self.modelo = modelo
        self.taxaHz = taxaHz
        self.hopAmostras = hopAmostras
        self.f0Hz = f0Hz
        self.confianca = confianca
    }

    public var json: JSONValor {
        .objeto(ObjetoJSON([
            ("modelo", .texto(modelo)),
            ("taxa_hz", .real(taxaHz)),
            ("hop_amostras", .inteiro(Int64(hopAmostras))),
            ("f0_hz", .lista(f0Hz.map { .real($0) })),
            ("confianca", .lista(confianca.map { .real($0) })),
        ]))
    }

    /// Lê o contorno de um JSON em cache ou dos detalhes; retorna `nil` se inválido ou incompleto.
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json,
              case .texto(let modelo)? = o["modelo"],
              let taxaHz = o["taxa_hz"]?.comoNumero, taxaHz.isFinite, taxaHz > 0,
              case .inteiro(let hop)? = o["hop_amostras"], hop > 0,
              case .lista(let f0Lista)? = o["f0_hz"],
              case .lista(let confLista)? = o["confianca"],
              !f0Lista.isEmpty, f0Lista.count == confLista.count
        else { return nil }

        let f0 = f0Lista.compactMap(\.comoNumero)
        let conf = confLista.compactMap(\.comoNumero)
        guard f0.count == f0Lista.count,
              conf.count == confLista.count,
              f0.allSatisfy({ $0.isFinite && $0 >= 0 }),
              conf.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })
        else { return nil }

        self.init(modelo: modelo, taxaHz: taxaHz, hopAmostras: Int(hop), f0Hz: f0, confianca: conf)
    }
}

/// Um modelo de F0 vocal que processa janelas de `AnalisadorDePitchVocal.amostrasPorJanela` amostras a 16 kHz.
public protocol ModeloDePitchVocal: Sendable {
    var identificador: String { get }
    func prever(janela: [Float]) throws -> (pitchHz: [Float], confianca: [Float])
}

public enum ErroDoPitchVocal: Error, Sendable, Equatable, LocalizedError {
    case modelo(String)

    public var errorDescription: String? {
        switch self {
        case .modelo(let motivo): "O modelo de pitch vocal não rodou: \(motivo)."
        }
    }
}

/// Wrapper CoreML (`.mlmodelc`) para o SwiftF0 ou modelo sintético compatível.
/// Usa `.cpuOnly` por padrão (benchmark ~1,18 ms/janela vs ~4,15 ms em `.all`, com precisão mediana <= 0,002 cents).
public final class ModeloDePitchVocalCoreML: ModeloDePitchVocal, @unchecked Sendable {
    public let identificador: String
    private let modelo: MLModel
    private let trava = NSLock()

    public init(compilado: URL, identificador: String, unidades: MLComputeUnits = .cpuOnly) throws {
        let configuracao = MLModelConfiguration()
        configuracao.computeUnits = unidades
        do {
            modelo = try MLModel(contentsOf: compilado, configuration: configuracao)
        } catch {
            throw ErroDoPitchVocal.modelo("não abriu \(compilado.lastPathComponent) (\(error.localizedDescription))")
        }
        self.identificador = identificador
    }

    public func prever(janela: [Float]) throws -> (pitchHz: [Float], confianca: [Float]) {
        let nAmostras = AnalisadorDePitchVocal.amostrasPorJanela
        let nQuadros = AnalisadorDePitchVocal.quadrosPorJanela
        guard janela.count == nAmostras else {
            throw ErroDoPitchVocal.modelo("a janela tem \(janela.count) amostras, não \(nAmostras)")
        }
        let entrada = try MLMultiArray(shape: [1, NSNumber(value: nAmostras)], dataType: .float32)
        let passoEntrada = entrada.strides.last?.intValue ?? 1
        entrada.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, _ in
            if passoEntrada == 1 {
                for i in 0..<nAmostras { destino[i] = janela[i] }
            } else {
                for i in 0..<nAmostras { destino[i * passoEntrada] = janela[i] }
            }
        }
        let saida: MLFeatureProvider
        do {
            saida = try trava.withLock {
                try modelo.prediction(from: MLDictionaryFeatureProvider(dictionary: ["audio": entrada]))
            }
        } catch {
            throw ErroDoPitchVocal.modelo(error.localizedDescription)
        }
        func ler(_ nome: String) throws -> [Float] {
            guard let valores = saida.featureValue(for: nome)?.multiArrayValue, valores.count == nQuadros else {
                throw ErroDoPitchVocal.modelo("a saída '\(nome)' não tem \(nQuadros) quadros")
            }
            let passo = valores.strides.last?.intValue ?? 1
            return (0..<nQuadros).map { valores[$0 * passo].floatValue }
        }
        return (try ler("pitch_hz"), try ler("confidence"))
    }
}

public enum AnalisadorDePitchVocal {
    public static let taxaHz = 16_000
    public static let hopAmostras = 256
    public static let amostrasPorJanela = 16_000
    public static let quadrosPorJanela = 62
    public static let bordaEsquerda = 11
    public static let bordaDireita = 10
    public static let passoQuadros = quadrosPorJanela - bordaEsquerda - bordaDireita  // 41 quadros úteis por janela

    /// Extrai o contorno F0 quadro a quadro de um sinal mono a 16 kHz, preservando o campo receptivo com sobreposição nas bordas.
    public static func pitch(sinal: [Float], modelo: any ModeloDePitchVocal,
                             cancelado: () -> Bool = { false }) throws -> PitchVocalNeural? {
        guard !sinal.isEmpty else { return nil }
        let totalQuadros = max(1, sinal.count / hopAmostras)
        var f0Hz = [Double](repeating: 0, count: totalQuadros)
        var confianca = [Double](repeating: 0, count: totalQuadros)

        @inline(__always)
        func registrar(quadro: Int, pitch: Float, conf: Float) {
            f0Hz[quadro] = (pitch.isFinite && pitch >= 0) ? Double(pitch) : 0.0
            confianca[quadro] = conf.isFinite ? min(max(Double(conf), 0.0), 1.0) : 0.0
        }

        if totalQuadros <= quadrosPorJanela {
            if cancelado() { throw CancellationError() }
            var janela = [Float](repeating: 0, count: amostrasPorJanela)
            let nCopiar = min(sinal.count, amostrasPorJanela)
            janela.replaceSubrange(0..<nCopiar, with: sinal[0..<nCopiar])
            let (p, c) = try modelo.prever(janela: janela)
            for q in 0..<totalQuadros { registrar(quadro: q, pitch: p[q], conf: c[q]) }
        } else {
            for inicio in stride(from: 0, to: totalQuadros, by: passoQuadros) {
                if cancelado() { throw CancellationError() }
                let fim = min(inicio + passoQuadros, totalQuadros)
                let esquerda = max(0, inicio - bordaEsquerda)
                let amostraInicio = esquerda * hopAmostras
                let amostraFim = min(sinal.count, amostraInicio + amostrasPorJanela)
                var janela = [Float](repeating: 0, count: amostrasPorJanela)
                if amostraFim > amostraInicio {
                    janela.replaceSubrange(0..<(amostraFim - amostraInicio), with: sinal[amostraInicio..<amostraFim])
                }
                let (p, c) = try modelo.prever(janela: janela)
                for quadro in inicio..<fim {
                    let local = quadro - esquerda
                    registrar(quadro: quadro, pitch: p[local], conf: c[local])
                }
            }
        }

        return PitchVocalNeural(modelo: modelo.identificador, taxaHz: Double(taxaHz), hopAmostras: hopAmostras,
                                f0Hz: f0Hz, confianca: confianca)
    }

    /// Extrai o contorno F0 de um stem vocal em disco (converte para mono 16 kHz via `MotorNativo`).
    public static func pitch(vocal: URL, motor: MotorNativo, modelo: any ModeloDePitchVocal,
                             leitor: LeitorDeAudio? = nil) async throws -> PitchVocalNeural? {
        let mono = try await motor.converter(vocal, taxa: Double(taxaHz), canais: 1, via: leitor)
        return try pitch(sinal: mono.copiarCanal(0), modelo: modelo) { Task.isCancelled }
    }
}
