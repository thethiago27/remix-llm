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

@Suite("Decodificação: MP3 reais contra o libsndfile (R2)", .enabled(if: Referencias.locaisDisponiveis, "sem .stems/referencias nesta máquina"))
struct DecodificadorMP3Tests {
    /// Correlação cruzada normalizada do primeiro trecho (mono) entre o AVFoundation e o libsndfile, procurando o deslocamento de -1200 a +1200 amostras (o atraso do decodificador MP3 é de 529).
    private func melhorDeslocamento(avf: [Float], sndfile: [Float]) -> (lag: Int, correlacao: Double) {
        let n = min(avf.count, sndfile.count) - 8192
        var melhor = (lag: 0, correlacao: -2.0)
        for lag in stride(from: -1200, through: 1200, by: 1) {
            var sab = 0.0, saa = 0.0, sbb = 0.0
            for i in stride(from: 4096, to: 4096 + min(n, 30_000), by: 1) {
                let a = Double(avf[i + lag]), b = Double(sndfile[i])
                sab += a * b; saa += a * a; sbb += b * b
            }
            let c = sab / (saa * sbb).squareRoot()
            if c > melhor.correlacao { melhor = (lag, c) }
        }
        return melhor
    }

    @Test("número de amostras, taxa e canais, e o deslocamento do início, contra o libsndfile")
    func contraOLibsndfile() async throws {
        let repositorio = Referencias.locais.deletingLastPathComponent().deletingLastPathComponent()
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        var comparados = 0
        for musica in try FileManager.default.contentsOfDirectory(atPath: Referencias.locais.path).sorted() {
            let json = Referencias.local("\(musica)/decodificacao.json")
            guard FileManager.default.fileExists(atPath: json.path) else { continue }
            let ref = try lerJSONExato(json) as! [String: Any]
            let nome = ref["arquivo"] as! String
            let sessoes = repositorio.appendingPathComponent(".stems/gui/sessoes")
            guard let mp3 = try FileManager.default.contentsOfDirectory(atPath: sessoes.path).map({ sessoes.appendingPathComponent($0).appendingPathComponent(nome) })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { continue }
            let audio = try await motor.decodificar(mp3)
            let esperadas = inteiro(ref["amostras_decodificadas"])
            let inicio = try ArrayNPY(url: Referencias.local("\(musica)/decodificacao_inicio_2s.npy")).comoFloat()
            let canaisRef = inteiro(ref["canais"])
            #expect(audio.taxa == numero(ref["taxa"]) && audio.canais == canaisRef, "\(musica)")
            let porCanal = inicio.count / canaisRef
            let mono = { (c: (Int) -> [Float]) in (0..<canaisRef).reduce([Float](repeating: 0, count: porCanal)) { acc, ch in zip(acc, c(ch)).map { $0 + $1 } } }
            let avfMono = mono { audio.copiarCanal($0).prefix(porCanal).map { $0 } }
            let sndMono = mono { Array(inicio[$0 * porCanal..<($0 + 1) * porCanal]) }
            let (lag, correlacao) = melhorDeslocamento(avf: avfMono, sndfile: sndMono)
            print("R2 \(musica): amostras AVFoundation \(audio.amostras) contra libsndfile \(esperadas) (diferença \(audio.amostras - esperadas)); deslocamento do início \(lag) amostras, correlação \(correlacao)")
            #expect(correlacao > 0.99, "\(musica): correlação \(correlacao) com deslocamento \(lag)")
            #expect(lag == 0, "\(musica): o MP3 decodificado precisa ficar alinhado com o libsndfile (o AVFoundation sozinho deslocava -529 amostras)")
            #expect(abs(audio.amostras - esperadas) <= 4800, "\(musica): \(audio.amostras) contra \(esperadas)")
            comparados += 1
        }
        #expect(comparados >= 2)
    }
}
