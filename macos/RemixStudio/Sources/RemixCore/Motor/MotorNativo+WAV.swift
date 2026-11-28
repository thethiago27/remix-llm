import Foundation
internal import RemixMotor

extension MotorNativo {
    /// Grava o áudio em WAV: `bits` 16 ou 24 (PCM) ou 32 (float). Escreve num temporário e renomeia; em erro não deixa arquivo pela metade.
    public func gravarWAV(_ audio: AudioNativo, em url: URL, bits: Int) throws {
        var erro: OpaquePointer?
        let status = withExtendedLifetime(audio) { rm_audio_gravar_wav(audio.handle, url.path, Int32(bits), &erro) }
        try verificar(status, erro: erro)
    }
}
