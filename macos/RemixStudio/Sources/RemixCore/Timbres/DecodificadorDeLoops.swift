import Accelerate
import AVFoundation
import Foundation

/// Decodifica um loop (`.caf`, `.aif`, `.wav`) direto num `AudioNativo`, a 44.100 Hz por padrão.
public enum DecodificadorDeLoops {
    public static let taxaPadrao = 44_100.0

    /// O som como o render o recebe: um loop de áudio ou uma batida, que vem do patch do Logic.
    public static func som(_ url: URL) -> AudioNativo? {
        url.pathExtension.lowercased() == "patch" ? LeitorDePatch.decodificar(patch: url)
            : decodificar(url, duracaoMaximaS: 32, forcarEstereo: true)
    }

    /// `trecho` (em quadros do arquivo) e `semitons` (como um sampler: muda a altura e a duração juntas) servem às batidas avulsas; um trecho
    /// termina com 3 ms de fade.
    /// `nil` quando o arquivo não abre, está vazio, tem amostra não finita ou só silêncio.
    public static func decodificar(_ url: URL, taxaAlvo: Double = taxaPadrao,
                                         duracaoMaximaS: Double = 32,
                                         forcarEstereo: Bool = false,
                                         trecho: Range<Int>? = nil,
                                         semitons: Double = 0) -> AudioNativo? {
        guard let arquivo = try? AVAudioFile(forReading: url) else { return nil }
        let formatoDoArquivo = arquivo.processingFormat
        // ler com outra taxa é o que um sampler faz para afinar; sem semitons, o formato é o do arquivo
        let formatoEntrada: AVAudioFormat
        if semitons == 0 {
            formatoEntrada = formatoDoArquivo
        } else {
            guard let afinado = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: formatoDoArquivo.sampleRate * pow(2, semitons / 12),
                                              channels: formatoDoArquivo.channelCount, interleaved: false) else { return nil }
            formatoEntrada = afinado
        }
        let canaisSaida = forcarEstereo ? 2 : max(1, min(2, Int(formatoEntrada.channelCount)))
        guard let formatoSaida = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: taxaAlvo,
            channels: AVAudioChannelCount(canaisSaida),
            interleaved: false
        ) else { return nil }

        let inicio = max(0, trecho?.lowerBound ?? 0)
        let totalEntrada = min(Int(arquivo.length), trecho?.upperBound ?? .max) - inicio
        guard totalEntrada > 0 else { return nil }
        let limiteEntrada = min(totalEntrada, Int(duracaoMaximaS * formatoEntrada.sampleRate))
        guard let lido = AVAudioPCMBuffer(pcmFormat: formatoDoArquivo, frameCapacity: AVAudioFrameCount(limiteEntrada)) else {
            return nil
        }
        do {
            arquivo.framePosition = AVAudioFramePosition(inicio)
            try arquivo.read(into: lido, frameCount: AVAudioFrameCount(limiteEntrada))
        } catch {
            return nil
        }
        guard lido.frameLength > 0 else { return nil }
        let bufferEntrada: AVAudioPCMBuffer
        if semitons == 0 {
            bufferEntrada = lido
        } else {
            guard let afinado = AVAudioPCMBuffer(pcmFormat: formatoEntrada, frameCapacity: lido.frameLength),
                  let de = lido.floatChannelData, let para = afinado.floatChannelData else { return nil }
            afinado.frameLength = lido.frameLength
            for c in 0..<Int(formatoEntrada.channelCount) { para[c].update(from: de[c], count: Int(lido.frameLength)) }
            bufferEntrada = afinado
        }

        let bufferFinal: AVAudioPCMBuffer
        if formatoEntrada.sampleRate == taxaAlvo && formatoEntrada.commonFormat == .pcmFormatFloat32
            && !formatoEntrada.isInterleaved && Int(formatoEntrada.channelCount) == canaisSaida {
            bufferFinal = bufferEntrada
        } else {
            guard let conversor = AVAudioConverter(from: formatoEntrada, to: formatoSaida) else { return nil }
            let capacidadeSaida = AVAudioFrameCount(max(1, Int((Double(bufferEntrada.frameLength) * taxaAlvo / formatoEntrada.sampleRate).rounded(.up)) + 64))
            guard let convertido = AVAudioPCMBuffer(pcmFormat: formatoSaida, frameCapacity: capacidadeSaida) else { return nil }
            let jaEntregue = CaixaBool()
            var erro: NSError?
            let status = conversor.convert(to: convertido, error: &erro) { _, outStatus in
                if jaEntregue.trocarParaTrue() {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return bufferEntrada
            }
            guard status != .error, erro == nil, convertido.frameLength > 0 else { return nil }
            bufferFinal = convertido
        }

        let frames = min(Int(bufferFinal.frameLength), Int(duracaoMaximaS * taxaAlvo))
        guard frames > 0, let canaisPtr = bufferFinal.floatChannelData else { return nil }

        var pico: Float = 0
        for c in 0..<canaisSaida {
            // a soma dos módulos acusa a amostra não finita, que a busca do maior pode deixar passar
            var (soma, maior) = (Float(0), Float(0))
            vDSP_svemg(canaisPtr[c], 1, &soma, vDSP_Length(frames))
            guard soma.isFinite else { return nil }
            vDSP_maxmgv(canaisPtr[c], 1, &maior, vDSP_Length(frames))
            pico = max(pico, maior)
        }
        guard pico > 1e-5 else { return nil }

        return try? AudioNativo.construir(canais: canaisSaida, amostras: frames, taxa: taxaAlvo) { c, dst in
            dst.baseAddress?.update(from: canaisPtr[c], count: frames)
            guard trecho != nil else { return }
            let fade = min(frames, Int(0.003 * taxaAlvo))
            for i in 0..<fade { dst[frames - 1 - i] *= Float(i) / Float(fade) }
        }
    }
}

private final class CaixaBool: @unchecked Sendable {
    private let lock = NSLock()
    private var valor = false
    func trocarParaTrue() -> Bool {
        lock.withLock {
            let anterior = valor
            valor = true
            return anterior
        }
    }
}
