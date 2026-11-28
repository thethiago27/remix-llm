internal import RemixMotor

/// Áudio do motor (float32 planar). `@unchecked Sendable` é seguro porque o `RMAudio` é selado antes de este objeto ficar visível:
/// depois disso só há leituras.
public final class AudioNativo: @unchecked Sendable {
    let handle: OpaquePointer

    init(selado handle: OpaquePointer) { self.handle = handle }
    deinit { rm_audio_destruir(handle) }

    public var canais: Int { Int(rm_audio_canais(handle)) }
    public var amostras: Int { Int(rm_audio_amostras(handle)) }
    public var taxa: Double { rm_audio_taxa(handle) }
    public var duracao: Double { taxa > 0 ? Double(amostras) / taxa : 0 }

    /// O ponteiro não pode escapar do bloco.
    public func comCanal<R>(_ canal: Int, _ corpo: (UnsafeBufferPointer<Float>) throws -> R) rethrows -> R {
        try corpo(UnsafeBufferPointer(start: rm_audio_canal(handle, Int32(canal)), count: amostras))
    }

    /// Cria um áudio zerado, deixa `preencher` escrever cada canal direto na memória do motor e sela. É o caminho do decodificador
    /// (tarefa 6.8): sem cópia intermediária.
    public static func construir(canais: Int, amostras: Int, taxa: Double,
                                 _ preencher: (_ canal: Int, _ buffer: UnsafeMutableBufferPointer<Float>) throws -> Void) throws -> AudioNativo {
        guard let handle = rm_audio_criar(Int32(canais), Int64(amostras), taxa) else {
            throw ErroDoMotor.memoria("Memória insuficiente para criar o áudio (\(canais) canais, \(amostras) amostras).")
        }
        do {
            for canal in 0..<canais {
                let ponteiro = rm_audio_canal_mutavel(handle, Int32(canal))
                try preencher(canal, UnsafeMutableBufferPointer(start: ponteiro, count: amostras))
            }
        } catch {
            rm_audio_destruir(handle)
            throw error
        }
        rm_audio_selar(handle)
        return AudioNativo(selado: handle)
    }

    /// Copia um canal para um array (para os testes e para telas que desenham formas de onda pequenas).
    public func copiarCanal(_ canal: Int) -> [Float] { comCanal(canal) { Array($0) } }
}
