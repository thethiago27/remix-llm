@preconcurrency import AVFoundation
import Foundation
internal import RemixMotor

extension MotorNativo {
    /// Atraso do decodificador MP3 (528 + 1 amostras): o que o libsndfile mantém e o AVFoundation descarta.
    static let atrasoDoDecodificadorMP3 = 529

    /// Decodifica um arquivo de áudio (WAV, FLAC, AIFF, M4A, MP3...) com o AVFoundation, em float32 não intercalado, em blocos de 1 s,
    /// direto na memória do motor (o `AVAudioPCMBuffer` aponta para o buffer de `rm_audio_criar`, sem cópia intermediária).
    /// A taxa e os canais são os do arquivo; a conversão para 22.050 ou 44.100 Hz é do `converter`.
    /// A leitura não usa o `RMMotor`: roda na `filaDeArquivos`, fora da fila do motor, e várias podem correr ao mesmo tempo (item 1.1).
    public nonisolated func decodificar(_ url: URL) async throws -> AudioNativo {
        try await Self.naFilaDeArquivos { cancelado in try Self.decodificarAgora(url, cancelado: cancelado) }
    }

    /// Os stems pedidos lidos em paralelo, na ordem dos URLs.
    public nonisolated func decodificarTodos(_ urls: [URL]) async throws -> [AudioNativo] {
        try await withThrowingTaskGroup(of: (Int, AudioNativo).self) { grupo in
            for (i, url) in urls.enumerated() { grupo.addTask { (i, try await self.decodificar(url)) } }
            var lidos = [AudioNativo?](repeating: nil, count: urls.count)
            for try await (i, audio) in grupo { lidos[i] = audio }
            return lidos.map { $0! }
        }
    }

    /// A decodificação síncrona, na thread de quem chama; `cancelado` é conferido a cada bloco de 1 s.
    nonisolated static func decodificarAgora(_ url: URL, cancelado: () -> Bool) throws -> AudioNativo {
        func falha(_ motivo: String) -> ErroDoMotor {
            .arquivo("Não foi possível ler '\(url.lastPathComponent)' (\(motivo)). Converta para WAV, FLAC, AIFF, M4A ou MP3.")
        }
        let arquivo: AVAudioFile
        do {
            arquivo = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        } catch {
            throw falha(error.localizedDescription)
        }
        let formato = arquivo.processingFormat
        let canais = Int(formato.channelCount), taxa = formato.sampleRate
        guard canais >= 1, taxa > 0 else { throw falha("formato sem canais ou sem taxa") }
        // Em MP3 e AAC `length` é uma estimativa. Se o arquivo entregar mais que isso, o excedente é descartado; a tarefa 6.8 mede a diferença.
        let previstas = Int(arquivo.length)
        guard let handle = rm_audio_criar(Int32(canais), Int64(previstas), taxa) else {
            throw ErroDoMotor.memoria("Memória insuficiente para decodificar '\(url.lastPathComponent)'.")
        }
        var lidas = 0
        do {
            let bloco = AVAudioFrameCount(max(1, Int(taxa)))  // 1 s
            let ponteiros = (0..<canais).map { rm_audio_canal_mutavel(handle, Int32($0)) }
            while lidas < previstas {
                if cancelado() { throw CancellationError() }
                let quantas = min(Int(bloco), previstas - lidas)
                var lista = AudioBufferList.allocate(maximumBuffers: canais)
                defer { free(lista.unsafeMutablePointer) }
                for c in 0..<canais {
                    lista[c] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(quantas * 4), mData: ponteiros[c].map { UnsafeMutableRawPointer($0 + lidas) })
                }
                guard let buffer = AVAudioPCMBuffer(pcmFormat: formato, bufferListNoCopy: lista.unsafePointer, deallocator: nil) else {
                    throw falha("não foi possível criar o buffer de leitura")
                }
                buffer.frameLength = 0
                do { try arquivo.read(into: buffer, frameCount: AVAudioFrameCount(quantas)) } catch { throw falha(error.localizedDescription) }
                let feitas = Int(buffer.frameLength)
                if feitas == 0 { break }  // acabou antes do previsto
                lidas += feitas
            }
        } catch {
            rm_audio_destruir(handle)
            throw error
        }
        if url.pathExtension.lowercased() == "mp3" && lidas > Self.atrasoDoDecodificadorMP3 {
            // O AVFoundation já descarta o atraso do decodificador MP3 e o libsndfile o mantém: 529 amostras de silêncio no começo e as 529
            // últimas descartadas dão o alinhamento do libsndfile, e os inícios de compasso da análise batem (docs/spikes-da-fase-2.md, R2).
            for c in 0..<canais {
                guard let p = rm_audio_canal_mutavel(handle, Int32(c)) else { continue }
                let atraso = Self.atrasoDoDecodificadorMP3
                memmove(p + atraso, p, (lidas - atraso) * MemoryLayout<Float>.size)
                p.update(repeating: 0, count: atraso)
            }
        }
        if lidas == previstas {
            rm_audio_selar(handle)
            return AudioNativo(selado: handle)
        }
        // o arquivo entregou menos do que `length` prometia (MP3, AAC): refaz com o tamanho exato, copiando uma vez
        guard let exato = rm_audio_criar(Int32(canais), Int64(lidas), taxa) else {
            rm_audio_destruir(handle)
            throw ErroDoMotor.memoria("Memória insuficiente para decodificar '\(url.lastPathComponent)'.")
        }
        for c in 0..<canais {
            rm_audio_canal_mutavel(exato, Int32(c))!.update(from: rm_audio_canal(handle, Int32(c))!, count: lidas)
        }
        rm_audio_destruir(handle)
        rm_audio_selar(exato)
        return AudioNativo(selado: exato)
    }
}
