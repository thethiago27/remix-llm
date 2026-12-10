import CoreML
import Darwin
import Foundation

// Tarefa 47.8, Frente E1 do design de 09/12/2026: a separação pelo HTDemucs de 4 stems em CoreML (FP16, na CPU), ao lado da nativa
// (htdemucs-cpp), sem mudar a ABI C nem o demucs.cpp. Grava os mesmos 4 stems em float32 a 44.100 Hz, numa pasta de cache só dela
// (`stems/htdemucs-coreml/<chave>`), com a pasta temporária posta no lugar só no fim, como o `SeparadorNativo`.
//
// O modelo sai de tools/conversao-coreml/converter_htdemucs.py, com o STFT e o iSTFT reais dentro dele: `mix` [1, 2, 343980] em Float32 entra
// e `stems` [1, 4, 2, 343980] sai (drums, bass, other e vocals), a 44.100 Hz. Os nomes e o L saem da descrição do modelo, e o Float16 também
// é lido. Medido no Guess (2 min 23 s, 10/12/2026): 27 s na CPU contra 228 s do htdemucs-cpp, pico de 482 MB no processo, e o FP16 a 33 dB ou
// mais do PyTorch nos mesmos blocos, em todos os stems (ModelosReaisTests).

public enum ErroDaSeparacaoCoreML: Error, Equatable, Sendable, LocalizedError {
    case modelo(String)
    case memoria(necessaria: UInt64, limite: UInt64)

    public var errorDescription: String? {
        switch self {
        case .modelo(let motivo):
            "O modelo de separação em CoreML não serve: \(motivo)."
        case .memoria(let necessaria, let limite):
            "A separação em CoreML precisa de \(Self.gb(necessaria)) de memória e há \(Self.gb(limite)) livres. Feche outros apps ou use a "
                + "separação nativa (htdemucs-cpp)."
        }
    }

    static func gb(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1e9).replacingOccurrences(of: ".", with: ",")
    }
}

/// Um modelo que separa um bloco de áudio estéreo a 44.100 Hz nos 4 stems do demucs. Sem memória entre os blocos: a sobreposição deles fica
/// com `SeparacaoEmBlocos`.
public protocol ModeloDeSeparacao: Sendable {
    var identificador: String { get }
    /// Amostras por canal de cada bloco.
    var bloco: Int { get }
    /// `mix` tem os dois canais em sequência (2 × `bloco`). Devolve 8 × `bloco` valores: os stems na ordem de `Stems.doDemucs` (drums, bass,
    /// other, vocals), cada um com os dois canais em sequência.
    func separar(mix: [Float]) throws -> [Float]
}

/// O modelo compilado (`.mlmodelc`) no CoreML, na CPU por padrão.
public final class ModeloDeSeparacaoCoreML: ModeloDeSeparacao, @unchecked Sendable {
    public let identificador: String
    public let bloco: Int
    /// As unidades em que o modelo foi aberto.
    public let unidades: MLComputeUnits
    private let modelo: MLModel
    private let entrada: String
    private let saida: String
    private let trava = NSLock()  // uma previsão por vez: o MLModel não promete previsões simultâneas

    /// `unidades` é a CPU por padrão: com o HTDemucs de verdade, a CPU separa um bloco de 7,8 s em menos de 1 s, e a GPU (em FP32) passou de
    /// 100 s e a Neural Engine de 3 s no mesmo bloco (tarefa 47.8, medido com o coremltools).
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
        let interface = "a interface não é mix [1, 2, L] em Float32 -> stems [1, 4, 2, L] em Float32 ou Float16"
        guard entradas.count == 1, saidas.count == 1, let (nomeDaEntrada, descricaoDaEntrada) = entradas.first,
              let (nomeDaSaida, descricaoDaSaida) = saidas.first,
              let restricaoDaEntrada = descricaoDaEntrada.multiArrayConstraint, let restricaoDaSaida = descricaoDaSaida.multiArrayConstraint
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }
        let formaDaEntrada = restricaoDaEntrada.shape.map(\.intValue)
        let formaDaSaida = restricaoDaSaida.shape.map(\.intValue)
        guard restricaoDaEntrada.dataType == .float32, [.float32, .float16].contains(restricaoDaSaida.dataType),
              formaDaEntrada.count == 3, formaDaEntrada[0] == 1, formaDaEntrada[1] == 2, formaDaEntrada[2] > 0,
              formaDaSaida == [1, 4, 2, formaDaEntrada[2]]
        else { throw ErroDaSeparacaoCoreML.modelo(interface) }
        self.identificador = identificador
        self.bloco = formaDaEntrada[2]
        self.entrada = nomeDaEntrada
        self.saida = nomeDaSaida
    }

    public func separar(mix: [Float]) throws -> [Float] {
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
        guard let valores = resultado.featureValue(for: saida)?.multiArrayValue, valores.shape.map(\.intValue) == [1, 4, 2, n] else {
            throw ErroDaSeparacaoCoreML.modelo("a saída não tem a forma [1, 4, 2, \(n)]")
        }
        // a saída pode vir com as linhas acolchoadas (a Neural Engine alinha a última dimensão): os strides mandam, nunca o índice corrido
        let passos = valores.strides.map(\.intValue)
        var stems = [Float](repeating: 0, count: 8 * n)
        func copiar<T>(_ origem: UnsafeBufferPointer<T>, _ converter: (T) -> Float) {
            for stem in 0..<4 {
                for canal in 0..<2 {
                    let base = stem * passos[1] + canal * passos[2]
                    let destino = (2 * stem + canal) * n
                    for i in 0..<n { stems[destino + i] = converter(origem[base + i * passos[3]]) }
                }
            }
        }
        switch valores.dataType {
        case .float32:
            valores.withUnsafeBufferPointer(ofType: Float.self) { copiar($0) { $0 } }
        case .float16:
            #if arch(arm64)
            valores.withUnsafeBufferPointer(ofType: Float16.self) { copiar($0) { Float($0) } }
            #else
            for stem in 0..<4 {
                for canal in 0..<2 {
                    for i in 0..<n {
                        stems[(2 * stem + canal) * n + i] = valores[[0, stem, canal, i].map { NSNumber(value: $0) }].floatValue
                    }
                }
            }
            #endif
        default:
            throw ErroDaSeparacaoCoreML.modelo("a saída não é Float32 nem Float16")
        }
        return stems
    }
}

/// A memória do Mac para a conferência antes de abrir o modelo. `disponivel` é nula quando o `host_statistics64` falha.
public struct MemoriaDoSistema: Sendable, Equatable {
    public let disponivel: UInt64?
    public let fisica: UInt64

    public init(disponivel: UInt64?, fisica: UInt64) {
        self.disponivel = disponivel
        self.fisica = fisica
    }

    /// As páginas livres, inativas e purgáveis (`vm_statistics64`; o `os_proc_available_memory` não existe no macOS) e a RAM do Mac.
    public static func atual() -> MemoriaDoSistema {
        var estatisticas = vm_statistics64()
        var contagem = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let resultado = withUnsafeMutablePointer(to: &estatisticas) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(contagem)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &contagem) }
        }
        let pagina = UInt64(getpagesize())
        let livres = UInt64(estatisticas.free_count) + UInt64(estatisticas.inactive_count) + UInt64(estatisticas.purgeable_count)
        return MemoriaDoSistema(disponivel: resultado == KERN_SUCCESS ? livres * pagina : nil, fisica: ProcessInfo.processInfo.physicalMemory)
    }
}

/// A separação de uma música inteira por blocos do modelo, com a geometria, a sobreposição e a conferência da memória.
public enum SeparacaoEmBlocos {
    /// A taxa dos stems e do modelo.
    public static let taxa = 44_100.0
    /// O orçamento declarado do HTDemucs FP16 aberto no CoreML, com os buffers de um bloco. Medido em 10/12/2026: uns 170 MB além do áudio
    /// (pico de 482 MB nas duas medidas, numa música de 6,3 M amostras, das quais 304 MB são os 48 bytes por amostra); o FP32 ficou
    /// entre 360 e 450 MB.
    public static let orcamentoDoModelo: UInt64 = 450_000_000
    /// A parte da RAM do Mac que a separação pode ocupar, como o `Renderizador::conferirMemoria` do motor.
    public static let parteDaMemoriaFisica = 0.8

    /// Os tamanhos de bloco e os avanços na taxa da entrada e na do modelo. O separador converte o mix para 44.100 Hz antes, e aí as duas
    /// geometrias são iguais; com outra taxa, o bloco da entrada é arredondado para cima, para cobrir o do modelo inteiro.
    public struct Geometria: Equatable, Sendable {
        public let blocoDeEntrada: Int
        public let avancoDeEntrada: Int
        public let blocoDeSaida: Int
        public let avancoDeSaida: Int

        public init(blocoDeEntrada: Int, avancoDeEntrada: Int, blocoDeSaida: Int, avancoDeSaida: Int) {
            self.blocoDeEntrada = blocoDeEntrada
            self.avancoDeEntrada = avancoDeEntrada
            self.blocoDeSaida = blocoDeSaida
            self.avancoDeSaida = avancoDeSaida
        }
    }

    public static func geometriaDeBloco(taxaEntrada: Double, taxaModelo: Double, blocoModelo: Int, hopModelo: Int) -> Geometria {
        let razao = taxaEntrada / taxaModelo
        return Geometria(blocoDeEntrada: Int((Double(blocoModelo) * razao).rounded(.up)), avancoDeEntrada: Int((Double(hopModelo) * razao).rounded()),
                         blocoDeSaida: blocoModelo, avancoDeSaida: hopModelo)
    }

    /// A sobreposição entre dois blocos: um quarto do bloco, como o `overlap = 0.25` do demucs.
    public static func sobreposicao(bloco: Int) -> Int { bloco / 4 }

    /// A memória da separação de `amostras` por canal: o modelo, o mix estéreo no motor, os 4 stems estéreo acumulados e o stem que está sendo
    /// gravado, tudo em float32.
    public static func memoriaNecessaria(amostras: Int) -> UInt64 {
        orcamentoDoModelo + UInt64(max(amostras, 0)) * 4 * (2 + 8 + 2)
    }

    /// Recusa antes de abrir o modelo quando a memória livre (ou 80% da RAM, o que for menor) não cabe a separação.
    public static func conferirMemoria(amostras: Int, memoria: MemoriaDoSistema) throws {
        let teto = UInt64(Double(memoria.fisica) * parteDaMemoriaFisica)
        let limite = min(memoria.disponivel ?? teto, teto)
        let necessaria = memoriaNecessaria(amostras: amostras)
        guard necessaria <= limite else { throw ErroDaSeparacaoCoreML.memoria(necessaria: necessaria, limite: limite) }
    }

    /// A média e o desvio (com n − 1) do mix mono da música inteira: o demucs e o htdemucs-cpp separam a música normalizada por eles
    /// (`wav = (wav - ref.mean()) / ref.std()`) e devolvem a escala aos stems depois. Sem variação (silêncio ou uma amostra só), o desvio fica 1.
    public static func normalizacao(_ mix: AudioNativo) -> (media: Float, desvio: Float) {
        let n = mix.amostras
        guard n > 0 else { return (0, 1) }
        return mix.comCanal(0) { esquerdo in
            mix.comCanal(1) { direito in
                var soma = 0.0
                for i in 0..<n { soma += (Double(esquerdo[i]) + Double(direito[i])) / 2 }
                let media = soma / Double(n)
                var quadrados = 0.0
                for i in 0..<n {
                    let d = (Double(esquerdo[i]) + Double(direito[i])) / 2 - media
                    quadrados += d * d
                }
                let desvio = n > 1 ? (quadrados / Double(n - 1)).squareRoot() : 0
                return (Float(media), desvio > 1e-8 ? Float(desvio) : 1)
            }
        }
    }

    /// Os 4 stems do mix estéreo a 44.100 Hz, em 8 × `mix.amostras` valores (stem por stem, canal por canal, na ordem de `Stems.doDemucs`).
    /// O modelo recebe a música normalizada (`normalizacao`), e cada stem volta com o desvio e a média, como no demucs. Os blocos avançam três
    /// quartos do bloco; na sobreposição, o bloco que sai desce com cosseno² e o que entra sobe com seno² (somam 1). O último bloco é
    /// completado com zeros (depois da normalização). `cancelado` é conferido antes de cada bloco e `progresso` recebe a fração depois de cada um.
    public static func separar(_ mix: AudioNativo, modelo: any ModeloDeSeparacao, progresso: (Double) -> Void = { _ in },
                               cancelado: () -> Bool = { false }) throws -> [Float] {
        precondition(mix.canais == 2 && mix.taxa == taxa, "o mix precisa ser estéreo a 44.100 Hz")
        let n = mix.amostras
        let bloco = modelo.bloco
        let cruzamento = sobreposicao(bloco: bloco)
        let geometria = geometriaDeBloco(taxaEntrada: mix.taxa, taxaModelo: taxa, blocoModelo: bloco, hopModelo: bloco - cruzamento)
        var stems = [Float](repeating: 0, count: 8 * n)
        guard n > 0 else { return stems }
        let inicios = Array(stride(from: 0, to: max(n - cruzamento, 1), by: geometria.avancoDeSaida))
        let (media, desvio) = normalizacao(mix)
        try mix.comCanal(0) { esquerdo in
            try mix.comCanal(1) { direito in
                var entrada = [Float](repeating: 0, count: 2 * bloco)
                for (w, inicio) in inicios.enumerated() {
                    if cancelado() { throw CancellationError() }
                    let m = min(bloco, n - inicio)
                    for i in 0..<bloco {
                        entrada[i] = i < m ? (esquerdo[inicio + i] - media) / desvio : 0
                        entrada[bloco + i] = i < m ? (direito[inicio + i] - media) / desvio : 0
                    }
                    let saida = try modelo.separar(mix: entrada)
                    guard saida.count == 8 * bloco else {
                        throw ErroDaSeparacaoCoreML.modelo("o modelo devolveu \(saida.count) valores no lugar de \(8 * bloco)")
                    }
                    for i in 0..<m {
                        var peso: Float = 1
                        if w > 0 && i < cruzamento {
                            peso = Float(pow(sin(Double.pi / 2 * (Double(i) + 0.5) / Double(cruzamento)), 2))
                        }
                        if w < inicios.count - 1 && i >= bloco - cruzamento {
                            peso = Float(pow(cos(Double.pi / 2 * (Double(i - (bloco - cruzamento)) + 0.5) / Double(cruzamento)), 2))
                        }
                        for faixa in 0..<8 { stems[faixa * n + inicio + i] += peso * (saida[faixa * bloco + i] * desvio + media) }
                    }
                    progresso(Double(w + 1) / Double(inicios.count))
                }
            }
        }
        return stems
    }
}

/// A separação pelo HTDemucs em CoreML: decodifica a música, converte para 44.100 Hz estéreo, confere a memória, só então abre o modelo, separa
/// por blocos e grava os 4 stems em float32 em `stems/htdemucs-coreml/<chave>/`. Os stems já em cache voltam sem abrir o modelo.
public struct SeparadorCoreML: Separador {
    public let identificador = "htdemucs-coreml"
    public let motor: MotorNativo
    public let caches: GerenciadorDeCaches
    /// "Separar de novo": ignora os stems já em cache e separa outra vez.
    public let separarDeNovo: Bool
    /// Abre o modelo; só é chamado depois da conferência da memória.
    public let carregarModelo: @Sendable () throws -> any ModeloDeSeparacao
    public let memoria: @Sendable () -> MemoriaDoSistema

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, separarDeNovo: Bool = false,
                memoria: @escaping @Sendable () -> MemoriaDoSistema = { MemoriaDoSistema.atual() },
                carregarModelo: @escaping @Sendable () throws -> any ModeloDeSeparacao) {
        self.motor = motor
        self.caches = caches
        self.separarDeNovo = separarDeNovo
        self.memoria = memoria
        self.carregarModelo = carregarModelo
    }

    public func separar(_ musica: URL, progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> Stems {
        let chave = try chaveDaMusica(musica)
        let destino = Stems(pasta: caches.pastaStemsCoreML(chave: chave))
        if !separarDeNovo, Stems.doDemucs.allSatisfy(destino.tem) { return destino }

        let mix = try await motor.converter(try await motor.decodificar(musica), taxa: SeparacaoEmBlocos.taxa, canais: 2)
        try SeparacaoEmBlocos.conferirMemoria(amostras: mix.amostras, memoria: memoria())
        let modelo = try carregarModelo()
        let n = mix.amostras
        let stems = try SeparacaoEmBlocos.separar(mix, modelo: modelo, progresso: {
            progresso(Progresso(fracao: $0, etapa: "Separando com o HTDemucs em CoreML"))
        }, cancelado: { Task.isCancelled })
        try await Stems.gravarDoDemucs(em: destino.pasta, chave: chave, motor: motor) { indice in
            try AudioNativo.construir(canais: 2, amostras: n, taxa: SeparacaoEmBlocos.taxa) { canal, buffer in
                let inicio = (2 * indice + canal) * n
                stems.withUnsafeBufferPointer { _ = buffer.update(fromContentsOf: UnsafeBufferPointer(rebasing: $0[inicio..<(inicio + n)])) }
            }
        }
        return destino
    }
}
