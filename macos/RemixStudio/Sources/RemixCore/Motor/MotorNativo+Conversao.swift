internal import RemixMotor

extension MotorNativo {
    /// Converte taxa e canais como o `librosa.load(sr:mono:)`.
    /// `canais = 1`: média dos canais, antes de reamostrar. `canais = 2`: mono vira estéreo e acima de 2 ficam os dois primeiros.
    /// A conversão não usa o `RMMotor`: roda na `filaDeArquivos`, fora da fila do motor, e várias podem correr ao mesmo tempo (item 1.1).
    public nonisolated func converter(_ audio: AudioNativo, taxa: Double, canais: Int,
                                      progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> AudioNativo {
        // já na taxa e nos canais pedidos, o `remix::dsp::converter` só copiaria (`reamostrar` devolve a entrada e `para_mono` de um canal
        // copia): o mesmo áudio selado serve, sem a cópia nem a memória dela
        if audio.taxa == taxa, audio.canais == canais, canais == 1 || canais == 2 {
            try Task.checkCancellation()
            progresso(Progresso(fracao: 1.0, etapa: "conversão"))
            return audio
        }
        return try await Self.comJobForaDoMotor(progresso: progresso) { job in
            var saida: OpaquePointer?
            var erro: OpaquePointer?
            let status = withExtendedLifetime(audio) { rm_audio_converter(job, audio.handle, taxa, Int32(canais), &saida, &erro) }
            try verificar(status, erro: erro)
            guard let saida else { throw ErroDoMotor.interno("rm_audio_converter não devolveu áudio.") }
            return AudioNativo(selado: saida)
        }
    }
}
