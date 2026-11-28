import CryptoKit
import Foundation
import Testing
@testable import RemixCore

// Tarefa 6.10: a música de teste do motor é a de web._gerar_musica_demo. Referência: musica/musica.json (grupo "musica" da captura).

private let compassosDaMusica = 53 - 1  // 52 compassos de música (a faixa tem 2 s de cauda depois)

private func pcm16(_ audio: AudioNativo, via motor: MotorNativo) async throws -> [Int16] {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("musica-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    try await motor.gravarWAV(audio, em: url, bits: 16)
    let bytes = try Data(contentsOf: url).dropFirst(44)  // cabeçalho canônico de 44 bytes (RIFF, fmt, data)
    return bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
}

private func rmsPorCompasso(_ x: [Int16]) -> [Double] {
    let tempo = 60.0 / 118, anacruse = 2 * tempo
    // `round` do Python é meio-para-par, `rounded(.toNearestOrEven)` do Swift também
    let bordas = (0...52).map { Int(((anacruse + 4 * Double($0) * tempo) * 44100).rounded(.toNearestOrEven)) }
    return zip(bordas, bordas.dropFirst()).map { a, b in
        (x[a..<b].reduce(0.0) { $0 + (Double($1) / 32768) * (Double($1) / 32768) } / Double(b - a)).squareRoot()
    }
}

@Suite("Música de teste")
struct MusicaDeTesteTests {
    @Test("o mix e os 4 stems, em PCM_16, têm o mesmo hash do Python (D19)")
    func hashEmPCM16() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let referencia = (try lerJSONExato(Referencias.versionada("musica/musica.json")) as! [String: Any])["sinais"] as! [String: [String: Any]]
        let tudo: [(String, AudioNativo)] = [("mix", mix), ("drums", stems.drums), ("bass", stems.bass), ("other", stems.other), ("vocals", stems.vocals)]
        var falhas: [String] = []
        for (nome, audio) in tudo {
            #expect(audio.canais == 1 && audio.taxa == 44100)
            #expect(audio.amostras == inteiro(referencia[nome]!["amostras"]), "\(nome): comprimento")
            let amostras = try await pcm16(audio, via: motor)
            let hash = SHA256.hash(data: amostras.withUnsafeBytes { Data($0) }).map { String(format: "%02x", $0) }.joined()
            if hash != referencia[nome]!["sha256_pcm16"] as? String { falhas.append(nome) }
            #expect(hash == referencia[nome]!["sha256_pcm16"] as? String, "\(nome): hash do PCM_16")
        }
        if !falhas.isEmpty {
            // diagnóstico: onde começa a diferença? primeiro nos 3 trechos de 0,5 s e depois no RMS por compasso
            for nome in falhas {
                let amostras = try await pcm16(nome == "mix" ? mix : [("drums", stems.drums), ("bass", stems.bass), ("other", stems.other), ("vocals", stems.vocals)].first { $0.0 == nome }!.1, via: motor)
                let trechos = try ArrayNPY(url: Referencias.versionada("musica/trechos_\(nome).npy")).comoInt64()
                for (k, inicio) in [30, 60, 90].enumerated() {
                    let esperado = Array(trechos[(k * 22050)..<((k + 1) * 22050)])
                    let obtido = amostras[(inicio * 44100)..<(inicio * 44100 + 22050)].map(Int64.init)
                    let diferentes = zip(esperado, obtido).filter { $0 != $1 }.count
                    print("DIAGNÓSTICO \(nome) trecho \(k): \(diferentes) amostras diferentes de 22050")
                }
                let rmsEsperado = (referencia[nome]!["rms_por_compasso"] as! [Any]).map(numero)
                let rms = rmsPorCompasso(amostras)
                if let primeiro = zip(rms, rmsEsperado).enumerated().first(where: { abs($1.0 - $1.1) > 1e-12 }) {
                    print("DIAGNÓSTICO \(nome): o RMS por compasso diverge pela primeira vez no compasso \(primeiro.offset)")
                }
            }
        }
    }

    @Test("o RMS por compasso de cada stem confere (os 52 compassos da faixa)")
    func rms() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        let referencia = (try lerJSONExato(Referencias.versionada("musica/musica.json")) as! [String: Any])["sinais"] as! [String: [String: Any]]
        for (nome, audio) in [("mix", mix), ("drums", stems.drums), ("bass", stems.bass), ("other", stems.other), ("vocals", stems.vocals)] {
            let esperado = (referencia[nome]!["rms_por_compasso"] as! [Any]).map(numero)
            let obtido = rmsPorCompasso(try await pcm16(audio, via: motor))
            #expect(obtido.count == esperado.count && esperado.count == compassosDaMusica)
            for (k, (a, b)) in zip(obtido, esperado).enumerated() { #expect(abs(a - b) <= 1e-12, "\(nome), compasso \(k): \(a) contra \(b)") }
        }
    }

    @Test("os trechos de 0,5 s do Python (a 30 s, 60 s e 90 s) batem amostra a amostra")
    func trechos() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, stems) = try await motor.gerarMusicaDeTeste()
        for (nome, audio) in [("mix", mix), ("drums", stems.drums), ("bass", stems.bass), ("other", stems.other), ("vocals", stems.vocals)] {
            let esperado = try ArrayNPY(url: Referencias.versionada("musica/trechos_\(nome).npy")).comoInt64()
            let amostras = try await pcm16(audio, via: motor)
            for (k, inicio) in [30, 60, 90].enumerated() {
                let obtido = amostras[(inicio * 44100)..<(inicio * 44100 + 22050)].map(Int64.init)
                #expect(obtido == Array(esperado[(k * 22050)..<((k + 1) * 22050)]), "\(nome), trecho \(k)")
            }
        }
    }

    @Test("o mix a 22.050 Hz mono (o que a análise enxerga) bate com os 10 s iniciais capturados em 2.3 (fecha a tarefa 6.4)")
    func sinalDaAnalise() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let (mix, _) = try await motor.gerarMusicaDeTeste()
        let a22 = try await motor.converter(mix, taxa: 22050, canais: 1)
        let esperado = try ArrayNPY(url: Referencias.versionada("analise/sintetica-completa/etapas/sinal_22050_inicio_10s.npy")).comoFloat()
        #expect(a22.taxa == 22050 && a22.canais == 1)
        let obtido = Array(a22.copiarCanal(0).prefix(esperado.count))
        #expect(obtido.count == esperado.count)
        let tolerancia = try toleranciaDefinitiva("soxr")
        let erro = zip(obtido, esperado).map { abs(Double($0) - Double($1)) }.max() ?? 0
        print("diferença máxima do sinal a 22.050 Hz contra o capturado em 2.3: \(erro)")
        #expect(erro <= tolerancia)
        // o hash do sinal inteiro também confere (sha256_array da captura: "<f4" + forma + bytes)
        let etapas = try lerJSONExato(Referencias.versionada("analise/sintetica-completa/etapas.json")) as! [String: Any]
        let esperadoHash = (etapas["sinal"] as! [String: Any])["sha256"] as! String
        var dados = Data("<f4(\(a22.amostras),)".utf8)
        a22.comCanal(0) { buffer in dados.append(Data(buffer: buffer)) }
        #expect(SHA256.hash(data: dados).map { String(format: "%02x", $0) }.joined() == esperadoHash, "hash do sinal inteiro a 22.050 Hz")
    }
}
