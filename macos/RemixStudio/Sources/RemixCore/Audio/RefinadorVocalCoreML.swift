import CoreML
import Foundation

// Frente 3A: refino vocal em 2º estágio com Mel-Band RoFormer (MIT) em CoreML FP16.
// Contrato do modelo: entrada `mix` Float32 [1, 2, L] (44,1 kHz estéreo, sem normalização global) -> saída `vocals` Float32/Float16 [1, 2, L].
// No `SeparadorCoreMLPro`, o HTDemucs roda primeiro para obter `drums` e `bass` e é liberado da RAM antes de carregar o Mel-Band RoFormer;
// o residual `other.wav` é reconstruído de forma limpa como `clamp(mix - vocals_roformer - drums - bass, -1, 1)` e gravado atomicamente no
// cache isolado `stems/htdemucs-roformer/<chave>/`.

/// Um modelo de extração/refino vocal que processa blocos estéreo a 44,1 kHz.
public protocol ModeloDeRefinoVocal: Sendable {
    var identificador: String { get }
    /// Amostras por canal de cada bloco.
    var bloco: Int { get }
    /// `mix` tem os dois canais em sequência (2 × `bloco`). Devolve 2 × `bloco` valores do vocal estéreo.
    func separarVocal(mix: [Float]) throws -> [Float]
}

/// Wrapper CoreML (`.mlmodelc`) para o Mel-Band RoFormer Vocals (ou fixture sintética compatível).
public final class ModeloDeRefinoVocalCoreML: ModeloDeRefinoVocal, @unchecked Sendable {
    public let identificador: String
    public let bloco: Int
    public let unidades: MLComputeUnits
    private let modelo: MLModel
    private let entrada: String
    private let saida: String
    private let trava = NSLock()

    public init(compilado: URL, identificador: String, unidades: MLComputeUnits = .cpuOnly) throws {
        let configuracao = MLModelConfiguration()
        configuracao.computeUnits = unidades
        self.unidades = unidades
        do {
            modelo = try MLModel(contentsOf: compilado, configuration: configuracao)
        } catch {
            throw ErroDaSeparacaoCoreML.modelo("o CoreML não abriu \(compilado.lastPathComponent) (\(error.localizedDescription))")
        }
        let entradas = modelo.modelDescription.inputDescriptionsByName
        let saidas = modelo.modelDescription.outputDescriptionsByName
        let interface = "a interface não é mix [1, 2, L] em Float32 -> vocals [1, 2, L] em Float32 ou Float16"
        guard entradas.count == 1, saidas.count == 1,
              let (nomeDaEntrada, descricaoDaEntrada) = entradas.first,
              let (nomeDaSaida, descricaoDaSaida) = saidas.first,
              let restricaoDaEntrada = descricaoDaEntrada.multiArrayConstraint,
              let restricaoDaSaida = descricaoDaSaida.multiArrayConstraint
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }

        let formaDaEntrada = restricaoDaEntrada.shape.map(\.intValue)
        let formaDaSaida = restricaoDaSaida.shape.map(\.intValue)
        guard restricaoDaEntrada.dataType == .float32,
              [.float32, .float16].contains(restricaoDaSaida.dataType),
              formaDaEntrada.count == 3, formaDaEntrada[0] == 1, formaDaEntrada[1] == 2, formaDaEntrada[2] > 0,
              formaDaSaida == [1, 2, formaDaEntrada[2]]
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }

        self.identificador = identificador
        self.bloco = formaDaEntrada[2]
        self.entrada = nomeDaEntrada
        self.saida = nomeDaSaida
    }

    public func separarVocal(mix: [Float]) throws -> [Float] {
        precondition(mix.count == 2 * bloco, "o bloco do mix precisa de 2 × \(bloco) amostras")
        let n = bloco
        let arrayDaEntrada = try MLMultiArray(shape: [1, 2, NSNumber(value: n)], dataType: .float32)
        arrayDaEntrada.withUnsafeMutableBufferPointer(ofType: Float.self) { destino, passos in
            for canal in 0..<2 {
                for i in 0..<n { destino[canal * passos[1] + i * passos[2]] = mix[canal * n + i] }
            }
        }
        let resultado = try trava.withLock {
            try modelo.prediction(from: MLDictionaryFeatureProvider(dictionary: [entrada: MLFeatureValue(multiArray: arrayDaEntrada)]))
        }
        guard let valores = resultado.featureValue(for: saida)?.multiArrayValue,
              valores.shape.map(\.intValue) == [1, 2, n]
        else {
            throw ErroDaSeparacaoCoreML.modelo("a saída não tem a forma [1, 2, \(n)]")
        }
        let passos = valores.strides.map(\.intValue)
        var vocals = [Float](repeating: 0, count: 2 * n)
        func copiar<T>(_ origem: UnsafeBufferPointer<T>, _ converter: (T) -> Float) {
            for canal in 0..<2 {
                let base = canal * passos[1]
                let destino = canal * n
                for i in 0..<n { vocals[destino + i] = converter(origem[base + i * passos[2]]) }
            }
        }
        switch valores.dataType {
        case .float32:
            valores.withUnsafeBufferPointer(ofType: Float.self) { copiar($0) { $0 } }
        case .float16:
            #if arch(arm64)
            valores.withUnsafeBufferPointer(ofType: Float16.self) { copiar($0) { Float($0) } }
            #else
            for canal in 0..<2 {
                for i in 0..<n { vocals[canal * n + i] = valores[[0, canal, i].map { NSNumber(value: $0) }].floatValue }
            }
            #endif
        default:
            throw ErroDaSeparacaoCoreML.modelo("a saída não é Float32 nem Float16")
        }
        return vocals
    }
}

/// Separação vocal em blocos com sobreposição de 25% (`sin²/cos²`) e conferência de memória (orçamento 600 MB).
public enum RefinoVocalEmBlocos {
    public static let taxa = 44_100.0
    /// Orçamento declarado do Mel-Band RoFormer aberto no CoreML (~33,7M params em FP16 + buffers de atenção).
    public static let orcamentoDoModelo: UInt64 = 600_000_000
    public static let parteDaMemoriaFisica = SeparacaoEmBlocos.parteDaMemoriaFisica

    public static func sobreposicao(bloco: Int) -> Int { bloco / 4 }

    /// Memória necessária: orçamento do modelo + mix estéreo + vocal acumulado + residual `other`.
    public static func memoriaNecessaria(amostras: Int) -> UInt64 {
        orcamentoDoModelo + UInt64(max(amostras, 0)) * 4 * (2 + 2 + 2)
    }

    public static func conferirMemoria(amostras: Int, memoria: MemoriaDoSistema) throws {
        let teto = UInt64(Double(memoria.fisica) * parteDaMemoriaFisica)
        let limite = min(memoria.disponivel ?? teto, teto)
        let necessaria = memoriaNecessaria(amostras: amostras)
        guard necessaria <= limite else { throw ErroDaSeparacaoCoreML.memoria(necessaria: necessaria, limite: limite) }
    }

    /// Extrai o vocal estéreo (2 × `mix.amostras`) por blocos com janela `sin²/cos²`, sem normalização global de desvio.
    public static func separarVocal(_ mix: AudioNativo, modelo: any ModeloDeRefinoVocal,
                                    progresso: (Double) -> Void = { _ in },
                                    cancelado: () -> Bool = { false }) throws -> [Float] {
        precondition(mix.canais == 2 && mix.taxa == taxa, "o mix precisa ser estéreo a 44.100 Hz")
        let n = mix.amostras
        let bloco = modelo.bloco
        let cruzamento = sobreposicao(bloco: bloco)
        let avanco = max(bloco - cruzamento, 1)
        var vocals = [Float](repeating: 0, count: 2 * n)
        guard n > 0 else { return vocals }
        let inicios = Array(stride(from: 0, to: max(n - cruzamento, 1), by: avanco))

        try mix.comCanal(0) { esquerdo in
            try mix.comCanal(1) { direito in
                var entrada = [Float](repeating: 0, count: 2 * bloco)
                for (w, inicio) in inicios.enumerated() {
                    if cancelado() { throw CancellationError() }
                    let m = min(bloco, n - inicio)
                    for i in 0..<bloco {
                        entrada[i] = i < m ? esquerdo[inicio + i] : 0
                        entrada[bloco + i] = i < m ? direito[inicio + i] : 0
                    }
                    let saida = try modelo.separarVocal(mix: entrada)
                    guard saida.count == 2 * bloco else {
                        throw ErroDaSeparacaoCoreML.modelo("o modelo de refino vocal devolveu \(saida.count) valores no lugar de \(2 * bloco)")
                    }
                    for i in 0..<m {
                        var peso: Float = 1
                        if w > 0 && i < cruzamento {
                            peso = Float(pow(sin(Double.pi / 2 * (Double(i) + 0.5) / Double(cruzamento)), 2))
                        }
                        if w < inicios.count - 1 && i >= bloco - cruzamento {
                            peso = Float(pow(cos(Double.pi / 2 * (Double(i - (bloco - cruzamento)) + 0.5) / Double(cruzamento)), 2))
                        }
                        vocals[inicio + i] += peso * saida[i]
                        vocals[n + inicio + i] += peso * saida[bloco + i]
                    }
                    progresso(Double(w + 1) / Double(inicios.count))
                }
            }
        }
        return vocals
    }

    /// Reconstrói `other.wav` removendo o vocal refinado, `drums` e `bass` do mix original (com proteção de faixa `[-1, 1]`).
    public static func reconstruirOther(mix: AudioNativo, vocalsRefinado: [Float], drums: AudioNativo, bass: AudioNativo) throws -> AudioNativo {
        let n = mix.amostras
        precondition(vocalsRefinado.count == 2 * n && drums.amostras == n && bass.amostras == n)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { canal, destino in
            mix.comCanal(canal) { m in
                drums.comCanal(canal) { d in
                    bass.comCanal(canal) { b in
                        let baseV = canal * n
                        for i in 0..<n {
                            let val = m[i] - vocalsRefinado[baseV + i] - d[i] - b[i]
                            destino[i] = min(max(val, -1.0), 1.0)
                        }
                    }
                }
            }
        }
    }
}

/// Separação em 2 estágios (Frente 3A): HTDemucs CoreML (`drums` + `bass`) seguido de Mel-Band RoFormer CoreML (`vocals` ultra-limpo e
/// `other` residual), liberando o HTDemucs da RAM antes de abrir o RoFormer. Grava atomicamente em `stems/htdemucs-roformer/<chave>/`.
public struct SeparadorCoreMLPro: Separador {
    public let identificador = "htdemucs-roformer"
    public let motor: MotorNativo
    public let caches: GerenciadorDeCaches
    public let separarDeNovo: Bool
    public let carregarSeparador: @Sendable () throws -> any ModeloDeSeparacao
    public let carregarRefinador: @Sendable () throws -> any ModeloDeRefinoVocal
    public let memoria: @Sendable () -> MemoriaDoSistema

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, separarDeNovo: Bool = false,
                memoria: @escaping @Sendable () -> MemoriaDoSistema = { MemoriaDoSistema.atual() },
                carregarSeparador: @escaping @Sendable () throws -> any ModeloDeSeparacao,
                carregarRefinador: @escaping @Sendable () throws -> any ModeloDeRefinoVocal) {
        self.motor = motor
        self.caches = caches
        self.separarDeNovo = separarDeNovo
        self.memoria = memoria
        self.carregarSeparador = carregarSeparador
        self.carregarRefinador = carregarRefinador
    }

    public func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> Stems {
        let chave = try chaveDaMusica(musica)
        let destino = Stems(pasta: caches.pastaStemsRoformer(chave: chave))
        if !separarDeNovo, Stems.doDemucs.allSatisfy(destino.tem) { return destino }

        let mix = try await motor.converter(try await motor.decodificar(musica), taxa: SeparacaoEmBlocos.taxa, canais: 2)
        let n = mix.amostras

        // Estágio 1: HTDemucs para obter drums e bass; o modelo e seus buffers ObjC são liberados ao sair do autoreleasepool antes de abrir o Mel-Band RoFormer.
        let (drumsAudio, bassAudio): (AudioNativo, AudioNativo) = try autoreleasepool {
            try SeparacaoEmBlocos.conferirMemoria(amostras: n, memoria: memoria())
            let htdemucs = try carregarSeparador()
            let brutos = try SeparacaoEmBlocos.separar(mix, modelo: htdemucs, progresso: {
                progresso(Progresso(fracao: $0 * 0.5, etapa: "Estágio 1/2: separando com HTDemucs em CoreML"))
            }, cancelado: { Task.isCancelled })
            func extrair(_ indice: Int) throws -> AudioNativo {
                try AudioNativo.construir(canais: 2, amostras: n, taxa: SeparacaoEmBlocos.taxa) { canal, buffer in
                    let inicio = (2 * indice + canal) * n
                    brutos.withUnsafeBufferPointer {
                        _ = buffer.update(fromContentsOf: UnsafeBufferPointer(rebasing: $0[inicio..<(inicio + n)]))
                    }
                }
            }
            return (try extrair(0), try extrair(1))
        }

        try Task.checkCancellation()

        // Estágio 2: Mel-Band RoFormer no mix inteiro (com HTDemucs já liberado da memória).
        let vocalsRefinado: [Float] = try autoreleasepool {
            try RefinoVocalEmBlocos.conferirMemoria(amostras: n, memoria: memoria())
            let roformer = try carregarRefinador()
            return try RefinoVocalEmBlocos.separarVocal(mix, modelo: roformer, progresso: {
                progresso(Progresso(fracao: 0.5 + $0 * 0.5, etapa: "Estágio 2/2: refinando vocal com Mel-Band RoFormer"))
            }, cancelado: { Task.isCancelled })
        }

        try Task.checkCancellation()

        let otherAudio = try RefinoVocalEmBlocos.reconstruirOther(mix: mix, vocalsRefinado: vocalsRefinado, drums: drumsAudio, bass: bassAudio)
        let vocalsAudio = try AudioNativo.construir(canais: 2, amostras: n, taxa: RefinoVocalEmBlocos.taxa) { canal, buffer in
            let inicio = canal * n
            vocalsRefinado.withUnsafeBufferPointer {
                _ = buffer.update(fromContentsOf: UnsafeBufferPointer(rebasing: $0[inicio..<(inicio + n)]))
            }
        }
        let finais = [drumsAudio, bassAudio, otherAudio, vocalsAudio]
        try await Stems.gravarDoDemucs(em: destino.pasta, chave: chave, motor: motor) { finais[$0] }
        return destino
    }
}
