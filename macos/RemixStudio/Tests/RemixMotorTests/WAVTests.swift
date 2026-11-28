import AVFoundation
import Foundation
import Testing
@testable import RemixCore

// Tarefa 6.7. A conversão float -> PCM é a do libsndfile 1.2.2 do soundfile 0.14 (a que gravou os WAV do Python): lrint(x * 2^31) saturado
// em int32 e depois shift aritmético para 16 ou 24 bits. Os valores esperados saíram de `sf.write(...)` lido de volta em int32.

private let entradaDeBits: [UInt32] = [0x00000000, 0x3F000000, 0xBF000000, 0x3F800000, 0xBF800000, 0x40000000, 0xC0000000, 0x3E800000, 0x38C00000,
    0x37800000, 0x38400000, 0xB7800000, 0x3089705F, 0xB089705F, 0x3F7FFFFF, 0xBF7FFFFF, 0x3F7FFFFE, 0x3F7FFFFF, 0x3B0D53FF, 0xBB0D53FF, 0x3F350481, 0xBDFCD680]
private let esperado16: [Int32] = [0, 16384, -16384, 32767, -32768, 32767, -32768, 8192, 3, 0, 1, -1, 0, -1, 32767, -32768, 32767, 32767, 70, -71, 23170, -4046]
private let esperado24: [Int32] = [0, 4194304, -4194304, 8388607, -8388608, 8388607, -8388608, 2097152, 768, 128, 384, -128, 0, -1, 8388607, -8388608,
    8388607, 8388607, 18090, -18090, 5931584, -1035624]

private func pastaTemporaria() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("remix-wav-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Lê os campos do cabeçalho e as amostras inteiras de um WAV PCM, sem usar o AVFoundation.
private struct WAVLido {
    let formato: UInt16, canais: Int, taxa: Int, bits: Int
    let dados: Data
    init(_ url: URL) throws {
        let d = try Data(contentsOf: url)
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        #expect(String(decoding: d[0..<4], as: UTF8.self) == "RIFF" && String(decoding: d[8..<12], as: UTF8.self) == "WAVE")
        var o = 12
        var fmt = (UInt16(0), 0, 0, 0)
        var corpo = Data()
        while o + 8 <= d.count {
            let tag = String(decoding: d[o..<(o + 4)], as: UTF8.self), tamanho = u32(o + 4)
            if tag == "fmt " { fmt = (UInt16(u16(o + 8)), u16(o + 10), u32(o + 12), u16(o + 22)) }
            if tag == "data" { corpo = d.subdata(in: (o + 8)..<(o + 8 + tamanho)) }
            o += 8 + tamanho + (tamanho % 2)
        }
        (formato, canais, taxa, bits) = fmt
        dados = corpo
    }
    func inteiros() -> [Int32] {
        let n = bits / 8
        return stride(from: 0, to: dados.count, by: n).map { i in
            var v = 0
            for b in 0..<n { v |= Int(dados[i + b]) << (8 * b) }
            if v >= 1 << (bits - 1) { v -= 1 << bits }
            return Int32(v)
        }
    }
}

@Suite("Gravação de WAV")
struct WAVTests {
    private func audio() -> [Float] { entradaDeBits.map { Float(bitPattern: $0) } }

    @Test("PCM de 16 e 24 bits: a conversão float para inteiro é a do libsndfile (inclui saturação e o desvio de 2⁻⁹ nos 24 bits)")
    func conversaoParaPCM() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let x = audio()
        let nativo = try AudioNativo.construir(canais: 1, amostras: x.count, taxa: 44100) { _, buffer in for i in buffer.indices { buffer[i] = x[i] } }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for (bits, esperado) in [(16, esperado16), (24, esperado24)] {
            let url = pasta.appendingPathComponent("teste\(bits).wav")
            try await motor.gravarWAV(nativo, em: url, bits: bits)
            let lido = try WAVLido(url)
            #expect(lido.formato == 1 && lido.bits == bits && lido.canais == 1 && lido.taxa == 44100)
            #expect(lido.inteiros() == esperado, "PCM de \(bits) bits")
        }
    }

    @Test("float32: as amostras saem idênticas, sem saturar")
    func float32() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let x = audio() + [3.5, -7.25, .infinity]
        let nativo = try AudioNativo.construir(canais: 1, amostras: x.count, taxa: 48000) { _, buffer in for i in buffer.indices { buffer[i] = x[i] } }
        let url = pasta.appendingPathComponent("f32.wav")
        try await MotorNativo(threads: 1, cacheDeCompassosMB: 0).gravarWAV(nativo, em: url, bits: 32)
        let lido = try WAVLido(url)
        #expect(lido.formato == 3 && lido.bits == 32 && lido.taxa == 48000)
        let relido = lido.dados.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(relido.map(\.bitPattern) == x.map(\.bitPattern))
    }

    @Test("ida e volta: o motor grava e o AVAudioFile lê, em estéreo, nas três profundidades")
    func idaEVolta() async throws {
        let pasta = try pastaTemporaria()
        defer { try? FileManager.default.removeItem(at: pasta) }
        let n = 5000
        let esquerda = (0..<n).map { Float(sin(Double($0) * 0.05)) * 0.8 }
        let direita = (0..<n).map { Float($0 % 200) / 200 - 0.5 }
        let nativo = try AudioNativo.construir(canais: 2, amostras: n, taxa: 44100) { canal, buffer in
            for i in buffer.indices { buffer[i] = canal == 0 ? esquerda[i] : direita[i] }
        }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for bits in [16, 24, 32] {
            let url = pasta.appendingPathComponent("estereo\(bits).wav")
            try await motor.gravarWAV(nativo, em: url, bits: bits)
            let arquivo = try AVAudioFile(forReading: url)
            #expect(arquivo.length == n)
            #expect(arquivo.fileFormat.sampleRate == 44100)
            #expect(arquivo.fileFormat.channelCount == 2)
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: arquivo.processingFormat, frameCapacity: AVAudioFrameCount(n)))
            try arquivo.read(into: buffer)
            let lidoEsq = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: n))
            let lidoDir = Array(UnsafeBufferPointer(start: buffer.floatChannelData![1], count: n))
            let passo = bits == 32 ? 0 : 1 / Float(1 << (bits - 1))  // um degrau de quantização
            for i in 0..<n {
                #expect(abs(lidoEsq[i] - esquerda[i]) <= passo, "\(bits) bits, esquerda[\(i)]")
                #expect(abs(lidoDir[i] - direita[i]) <= passo, "\(bits) bits, direita[\(i)]")
            }
        }
        // nenhum temporário sobra
        let restos = try FileManager.default.contentsOfDirectory(atPath: pasta.path).filter { $0.contains(".tmp-") }
        #expect(restos.isEmpty)
    }

    @Test("pasta inexistente vira ErroDoMotor.arquivo com a mensagem 'Não foi possível gravar'; bits inválidos vira erro de entrada")
    func erros() async throws {
        let nativo = try AudioNativo.construir(canais: 1, amostras: 10, taxa: 44100) { _, _ in }
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let inexistente = FileManager.default.temporaryDirectory.appendingPathComponent("nao-existe-\(UUID().uuidString)/x.wav")
        do {
            try await motor.gravarWAV(nativo, em: inexistente, bits: 16)
            Issue.record("devia falhar")
        } catch let erro as ErroDoMotor {
            guard case .arquivo(let mensagem) = erro else { Issue.record("era \(erro)"); return }
            #expect(mensagem.hasPrefix("Não foi possível gravar 'x.wav': "))
        }
        do {
            try await motor.gravarWAV(nativo, em: FileManager.default.temporaryDirectory.appendingPathComponent("a.wav"), bits: 8)
            Issue.record("devia falhar")
        } catch let erro as ErroDoMotor {
            guard case .entrada = erro else { Issue.record("era \(erro)"); return }
        }
    }
}
