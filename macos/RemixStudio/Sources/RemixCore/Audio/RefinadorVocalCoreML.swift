import Accelerate
import CoreML
import Foundation
import Synchronization

// Frente 3A: refino vocal em 2º estágio com Mel-Band RoFormer (MIT) em CoreML FP16.
// Contrato do modelo: entrada `mix` Float32 [1, 2, L] (44,1 kHz estéreo, sem normalização global) -> saída `vocals` Float32/Float16 [1, 2, L].
// No `SeparadorCoreMLPro`, com o refino na GPU (v2) e memória para os dois, o HTDemucs (CPU) e o RoFormer (GPU) rodam ao mesmo tempo. Senão, o
// HTDemucs roda primeiro para obter `drums` e `bass` e é liberado da RAM antes de carregar o Mel-Band RoFormer. Nos dois casos o residual `other.wav` é reconstruído de forma limpa como `clamp(mix - vocals_roformer - drums - bass, -1, 1)` e gravado atomicamente no
// cache isolado `stems/htdemucs-roformer/<chave>/`.

/// Um modelo de extração/refino vocal que processa blocos estéreo a 44,1 kHz.
public protocol ModeloDeRefinoVocal: Sendable {
    var identificador: String { get }
    /// Amostras por canal de cada bloco.
    var bloco: Int { get }
    /// `mix` tem os dois canais em sequência (2 × `bloco`). Devolve 2 × `bloco` valores do vocal estéreo.
    func separarVocal(mix: [Float]) async throws -> [Float]
    /// Quantos blocos o modelo aceita ao mesmo tempo e a memória de cada bloco além do primeiro.
    var previsoesSimultaneas: Int { get }
    var memoriaPorPrevisaoExtra: UInt64 { get }
}

public extension ModeloDeRefinoVocal {
    var previsoesSimultaneas: Int { 1 }
    var memoriaPorPrevisaoExtra: UInt64 { 0 }
}

/// Wrapper CoreML (`.mlmodelc`) para o Mel-Band RoFormer Vocals (ou fixture sintética compatível).
public final class ModeloDeRefinoVocalCoreML: ModeloDeRefinoVocal, Sendable {
    public let identificador: String
    public var bloco: Int { previsor.bloco }
    public var unidades: MLComputeUnits { previsor.unidades }
    /// Na CPU de um M4, dois blocos juntos levam 0,70 s cada contra 0,90 s de um por vez; o terceiro não paga a memória (21/12/2026).
    public var previsoesSimultaneas: Int { unidades == .cpuOnly ? min(2, max(1, ProcessInfo.processInfo.activeProcessorCount / 4)) : 1 }
    public let memoriaPorPrevisaoExtra: UInt64 = 390_000_000
    private let previsor: PrevisorDeAudioCoreML

    public init(compilado: URL, identificador: String, unidades: MLComputeUnits = .cpuOnly) throws {
        previsor = try PrevisorDeAudioCoreML(compilado: compilado, unidades: unidades, faixas: [2],
                                             interface: "a interface não é mix [1, 2, L] em Float32 -> vocals [1, 2, L] em Float32 ou Float16")
        self.identificador = identificador
    }

    public func separarVocal(mix: [Float]) async throws -> [Float] { try await previsor.prever(mix) }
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
        let limite = memoria.limite
        let necessaria = memoriaNecessaria(amostras: amostras)
        guard necessaria <= limite else { throw ErroDaSeparacaoCoreML.memoria(necessaria: necessaria, limite: limite) }
    }

    /// Extrai o vocal estéreo (2 × `mix.amostras`) por blocos com janela `sin²/cos²`, sem normalização global de desvio.
    public static func separarVocal(_ mix: AudioNativo, modelo: any ModeloDeRefinoVocal, simultaneas: Int = 1,
                                    progresso: (Double) -> Void = { _ in },
                                    cancelado: () -> Bool = { false }) async throws -> [Float] {
        precondition(mix.canais == 2 && mix.taxa == taxa, "o mix precisa ser estéreo a 44.100 Hz")
        let contrato = MotorDeBlocos.Contrato(bloco: modelo.bloco, faixas: 2, faixasUteis: 2, nome: "o modelo de refino vocal")
        return try await MotorDeBlocos.processar(mix, contrato: contrato, simultaneas: simultaneas, progresso: progresso, cancelado: cancelado,
                                           prever: { try await modelo.separarVocal(mix: $0) })
    }

    /// Reconstrói `other.wav` removendo o vocal refinado, `drums` e `bass` do mix original (com proteção de faixa `[-1, 1]`).
    public static func reconstruirOther(mix: AudioNativo, vocalsRefinado: [Float], drums: AudioNativo, bass: AudioNativo) throws -> AudioNativo {
        let n = mix.amostras
        precondition(vocalsRefinado.count == 2 * n && drums.amostras == n && bass.amostras == n)
        return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { canal, destino in
            mix.comCanal(canal) { m in
                drums.comCanal(canal) { d in
                    bass.comCanal(canal) { b in
                        vocalsRefinado.withUnsafeBufferPointer { v in
                            guard n > 0, let alvo = destino.baseAddress else { return }
                            // vDSP_vsub(B, A, C): C = A − B
                            vDSP_vsub(v.baseAddress! + canal * n, 1, m.baseAddress!, 1, alvo, 1, vDSP_Length(n))
                            vDSP_vsub(d.baseAddress!, 1, alvo, 1, alvo, 1, vDSP_Length(n))
                            vDSP_vsub(b.baseAddress!, 1, alvo, 1, alvo, 1, vDSP_Length(n))
                            var (baixo, alto) = (Float(-1), Float(1))
                            vDSP_vclip(alvo, 1, &baixo, &alto, alvo, 1, vDSP_Length(n))
                        }
                    }
                }
            }
        }
    }
}

/// Separação em 2 estágios (Frente 3A): HTDemucs CoreML (`drums` + `bass`) e Mel-Band RoFormer CoreML (`vocals` ultra-limpo e `other`
/// residual). Com `refinadorNaGPU` e memória para os dois modelos, os estágios rodam juntos; senão, um depois do outro, liberando o HTDemucs da
/// RAM antes de abrir o RoFormer. Grava atomicamente em `stems/htdemucs-roformer/<chave>/`.
public struct SeparadorCoreMLPro: Separador {
    public let identificador = "htdemucs-roformer"
    public let motor: MotorNativo
    public let caches: GerenciadorDeCaches
    public let separarDeNovo: Bool
    /// O refino não disputa a CPU com o HTDemucs, então os dois podem rodar ao mesmo tempo.
    public let refinadorNaGPU: Bool
    public let carregarSeparador: @Sendable () throws -> any ModeloDeSeparacao
    public let carregarRefinador: @Sendable () throws -> any ModeloDeRefinoVocal
    public let memoria: @Sendable () -> MemoriaDoSistema

    public init(motor: MotorNativo, caches: GerenciadorDeCaches, separarDeNovo: Bool = false, refinadorNaGPU: Bool = false,
                memoria: @escaping @Sendable () -> MemoriaDoSistema = { MemoriaDoSistema.atual() },
                carregarSeparador: @escaping @Sendable () throws -> any ModeloDeSeparacao,
                carregarRefinador: @escaping @Sendable () throws -> any ModeloDeRefinoVocal) {
        self.motor = motor
        self.caches = caches
        self.separarDeNovo = separarDeNovo
        self.refinadorNaGPU = refinadorNaGPU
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
        let (base, vocalsRefinado) = try await estimar(mix, progresso: progresso)
        try Task.checkCancellation()

        let otherAudio = try RefinoVocalEmBlocos.reconstruirOther(mix: mix, vocalsRefinado: vocalsRefinado, drums: base.drums, bass: base.bass)
        let vocalsAudio = try Self.audio(vocalsRefinado, stem: 0, amostras: n)
        let finais = [base.drums, base.bass, otherAudio, vocalsAudio]
        try await Stems.gravarDoDemucs(em: destino.pasta, chave: chave, motor: motor) { finais[$0] }
        return destino
    }

    /// O que se aproveita da passagem do HTDemucs. A voz dele só vem quando pedida, para a comparação com a do RoFormer.
    struct BaseDoDemucs: Sendable {
        let drums: AudioNativo
        let bass: AudioNativo
        let vocals: AudioNativo?
    }

    /// As duas estimativas do mesmo mix: a base do HTDemucs e a voz do RoFormer, os dois canais em sequência. `comVozDoDemucs` guarda também a voz
    /// da base, que o modelo já calcula: não há inferência a mais, só a memória dela, conferida antes de abrir os modelos.
    func estimar(_ mix: AudioNativo, comVozDoDemucs: Bool = false,
                 progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> (base: BaseDoDemucs, vocal: [Float]) {
        let n = mix.amostras
        let livre = memoria()
        let vozDoDemucs = comVozDoDemucs ? UInt64(n) * 4 * 2 : 0
        let daBase = SeparacaoEmBlocos.memoriaNecessaria(amostras: n) + vozDoDemucs
        let doRefino = RefinoVocalEmBlocos.memoriaNecessaria(amostras: n)
        if refinadorNaGPU, livre.limite >= daBase + doRefino {
            let fracoes = Mutex((separacao: 0.0, refino: 0.0))
            // o refino é a parte longa (uns 19 s contra 7 s do HTDemucs numa música de 2 min 23 s)
            let avisar: @Sendable (Double?, Double?) -> Void = { separacao, refino in
                fracoes.withLock {
                    $0 = (separacao ?? $0.separacao, refino ?? $0.refino)
                    progresso(Progresso(fracao: $0.separacao * 0.25 + $0.refino * 0.75,
                                        etapa: "Separando bateria e baixo (HTDemucs) e vocal (Mel-Band RoFormer) ao mesmo tempo"))
                }
            }
            return try await withThrowingTaskGroup(of: ParteDaSeparacao.self) { grupo in
                grupo.addTask {
                    .base(try await separarBase(mix, comVoz: comVozDoDemucs, limite: livre.limite - doRefino - vozDoDemucs) { avisar($0, nil) })
                }
                grupo.addTask { .vocal(try await refinarVocal(mix, limite: livre.limite) { avisar(nil, $0) }) }
                var base: BaseDoDemucs?, vocal: [Float]?
                // o primeiro erro sai daqui e cancela o outro estágio
                for try await parte in grupo {
                    switch parte {
                    case .base(let separada): base = separada
                    case .vocal(let refinado): vocal = refinado
                    }
                }
                guard let base, let vocal else { throw CancellationError() }
                return (base, vocal)
            }
        }
        // Estágio 1: HTDemucs para drums e bass; o modelo e seus buffers ObjC saem da memória antes de abrir o Mel-Band RoFormer.
        guard daBase <= livre.limite else { throw ErroDaSeparacaoCoreML.memoria(necessaria: daBase, limite: livre.limite) }
        let base = try await separarBase(mix, comVoz: comVozDoDemucs, limite: livre.limite - vozDoDemucs) {
            progresso(Progresso(fracao: $0 * 0.5, etapa: "Estágio 1/2: separando com HTDemucs em CoreML"))
        }
        try Task.checkCancellation()

        // Estágio 2: Mel-Band RoFormer no mix inteiro.
        let depois = memoria()
        try RefinoVocalEmBlocos.conferirMemoria(amostras: n, memoria: depois)
        let vocal = try await refinarVocal(mix, limite: depois.limite) {
            progresso(Progresso(fracao: 0.5 + $0 * 0.5, etapa: "Estágio 2/2: refinando vocal com Mel-Band RoFormer"))
        }
        return (base, vocal)
    }

    private enum ParteDaSeparacao: Sendable {
        case base(BaseDoDemucs)
        case vocal([Float])
    }

    /// Um stem estéreo de `valores`, que traz stem por stem e canal por canal.
    private static func audio(_ valores: [Float], stem: Int, amostras n: Int) throws -> AudioNativo {
        try AudioNativo.construir(canais: 2, amostras: n, taxa: SeparacaoEmBlocos.taxa) { canal, buffer in
            let inicio = (2 * stem + canal) * n
            valores.withUnsafeBufferPointer { _ = buffer.update(fromContentsOf: UnsafeBufferPointer(rebasing: $0[inicio..<(inicio + n)])) }
        }
    }

    /// O modelo sai da memória ao voltar.
    private func separarBase(_ mix: AudioNativo, comVoz: Bool, limite: UInt64, progresso: (Double) -> Void) async throws -> BaseDoDemucs {
        let n = mix.amostras
        let htdemucs = try carregarSeparador()
        // drums e bass são os 2 primeiros stems e a voz é o último; o `other` do HTDemucs não é usado aqui
        let brutos = try await SeparacaoEmBlocos.separar(mix, modelo: htdemucs, stems: comVoz ? 4 : 2,
                                                         simultaneas: SeparacaoEmBlocos.simultaneas(htdemucs, amostras: n, limite: limite),
                                                         progresso: progresso, cancelado: { Task.isCancelled })
        return BaseDoDemucs(drums: try Self.audio(brutos, stem: 0, amostras: n), bass: try Self.audio(brutos, stem: 1, amostras: n),
                            vocals: comVoz ? try Self.audio(brutos, stem: 3, amostras: n) : nil)
    }

    private func refinarVocal(_ mix: AudioNativo, limite: UInt64, progresso: (Double) -> Void) async throws -> [Float] {
        let roformer = try carregarRefinador()
        let simultaneas = MotorDeBlocos.simultaneas(
            maximo: roformer.previsoesSimultaneas, extraPorBloco: roformer.memoriaPorPrevisaoExtra,
            necessaria: RefinoVocalEmBlocos.memoriaNecessaria(amostras: mix.amostras), limite: limite)
        return try await RefinoVocalEmBlocos.separarVocal(mix, modelo: roformer, simultaneas: simultaneas, progresso: progresso,
                                                          cancelado: { Task.isCancelled })
    }
}
