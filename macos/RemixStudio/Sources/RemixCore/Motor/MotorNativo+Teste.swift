internal import RemixMotor

extension MotorNativo {
    /// A música de teste (118 BPM, Lá menor, anacruse de 2 tempos): o mix e os 4 stems, mono a 44.100 Hz, já quantizados em PCM_16
    /// como o Python os lê dos WAV (tarefa 6.10).
    public func gerarMusicaDeTeste(progresso: @escaping @Sendable (Progresso) -> Void = { _ in }) async throws -> (mix: AudioNativo, stems: StemsSeparados) {
        try await noMotor(progresso: progresso) { job in
            var mix: OpaquePointer?
            var bruto: [OpaquePointer?] = [nil, nil, nil, nil]
            var erro: OpaquePointer?
            let status = bruto.withUnsafeMutableBufferPointer { rm_gerar_musica_teste(job, &mix, $0.baseAddress, &erro) }
            do { try verificar(status, erro: erro) } catch {
                if let mix { rm_audio_destruir(mix) }
                for stem in bruto { if let stem { rm_audio_destruir(stem) } }
                throw error
            }
            guard let mix, let drums = bruto[0], let bass = bruto[1], let other = bruto[2], let vocals = bruto[3] else {
                throw ErroDoMotor.interno("rm_gerar_musica_teste não devolveu os cinco áudios.")
            }
            return (AudioNativo(selado: mix), StemsSeparados(drums: AudioNativo(selado: drums), bass: AudioNativo(selado: bass),
                                                              other: AudioNativo(selado: other), vocals: AudioNativo(selado: vocals)))
        }
    }
}
