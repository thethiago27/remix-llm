import AVFoundation
import Foundation
import Testing
@testable import RemixCore

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("remix-dec-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite("Decodificação com AVFoundation")
struct DecodificadorTests {
    @Test("o que o motor grava em WAV, o AVFoundation decodifica de volta idêntico ao valor quantizado (16, 24 e 32 bits, mono e estéreo)")
    func idaEVoltaDeWAV() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let n = 100_000  // > 2 s a 44,1 kHz: passa por mais de um bloco de 1 s
        for canais in [1, 2] {
            let original = try AudioNativo.construir(canais: canais, amostras: n, taxa: 44100) { c, b in
                for i in b.indices { b[i] = Float(sin(Double(i) * 0.01 * Double(c + 1))) * 0.9 }
            }
            for bits in [16, 24, 32] {
                let url = pasta.appendingPathComponent("t\(canais)_\(bits).wav")
                try await motor.gravarWAV(original, em: url, bits: bits)
                let lido = try await motor.decodificar(url)
                #expect(lido.canais == canais && lido.amostras == n && lido.taxa == 44100)
                for c in 0..<canais {
                    let a = original.copiarCanal(c), b = lido.copiarCanal(c)
                    let degrau = bits == 32 ? 0 : 1 / Float(1 << (bits - 1))
                    let pior = zip(a, b).map { abs($0 - $1) }.max()!
                    #expect(pior <= degrau, "\(canais) canais, \(bits) bits, canal \(c): diferença \(pior)")
                    if bits == 32 { #expect(a.map(\.bitPattern) == b.map(\.bitPattern)) }
                }
            }
        }
    }

    @Test("a taxa do arquivo é preservada (48 kHz e 22,05 kHz) e o AIFF também abre")
    func taxasEAIFF() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for taxa in [48000.0, 22050.0] {
            let a = try AudioNativo.construir(canais: 2, amostras: 5000, taxa: taxa) { _, b in for i in b.indices { b[i] = 0.25 } }
            let url = pasta.appendingPathComponent("taxa\(Int(taxa)).wav")
            try await motor.gravarWAV(a, em: url, bits: 16)
            let lido = try await motor.decodificar(url)
            #expect(lido.taxa == taxa && lido.amostras == 5000)
        }
        // AIFF de 16 bits escrito pelo próprio AVFoundation
        let aiff = pasta.appendingPathComponent("t.aiff")
        let formato = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false)!
        let ajustes: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100.0, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                                      AVLinearPCMIsBigEndianKey: true, AVLinearPCMIsFloatKey: false]
        do {
            let escrita = try AVAudioFile(forWriting: aiff, settings: ajustes, commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = AVAudioPCMBuffer(pcmFormat: formato, frameCapacity: 3000)!
            buffer.frameLength = 3000
            for i in 0..<3000 { buffer.floatChannelData![0][i] = Float(i % 100) / 200 }
            try escrita.write(from: buffer)
        }
        let lido = try await motor.decodificar(aiff)
        #expect(lido.canais == 1 && lido.amostras == 3000)
        #expect(abs(lido.copiarCanal(0)[150] - 0.25) < 1e-4)
    }

    @Test("arquivo ilegível vira ErroDoMotor.arquivo com a mensagem do plano")
    func arquivoIlegivel() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let falso = pasta.appendingPathComponent("nao-e-audio.mp3")
        try Data("isto não é áudio".utf8).write(to: falso)
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        do {
            _ = try await motor.decodificar(falso)
            Issue.record("devia falhar")
        } catch let erro as ErroDoMotor {
            guard case .arquivo(let mensagem) = erro else { Issue.record("era \(erro)"); return }
            #expect(mensagem.hasPrefix("Não foi possível ler 'nao-e-audio.mp3' ("))
            #expect(mensagem.hasSuffix("). Converta para WAV, FLAC, AIFF, M4A ou MP3."))
        }
        do {
            _ = try await motor.decodificar(pasta.appendingPathComponent("nao-existe.wav"))
            Issue.record("devia falhar")
        } catch is ErroDoMotor {}
    }
}

