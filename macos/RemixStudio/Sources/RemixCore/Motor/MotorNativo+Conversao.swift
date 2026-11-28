internal import RemixMotor

extension MotorNativo {
    /// Converte taxa e canais como o `librosa.load(sr:mono:)` e o `Stems.carregar` do Python.
    /// `canais = 1`: média dos canais, antes de reamostrar. `canais = 2`: mono vira estéreo e acima de 2 ficam os dois primeiros.
    public func converter(_ audio: AudioNativo, taxa: Double, canais: Int,
                          progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> AudioNativo {
        try await noMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audio) { rm_audio_converter(job, audio.handle, taxa, Int32(canais), &saida, &erro) }
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_audio_converter não devolveu áudio.") }
            return AudioNativo(selado: saida)
        }
    }
}
