import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 6.4: reamostragem soxr HQ e conversão de canais, contra o librosa 0.11.0 + soxr 1.1.0 (reamostragem/*.npy, grupo "reamostragem").

private func audioDe(_ npy: ArrayNPY, taxa: Double) throws -> AudioNativo {
    let canais = npy.forma[0], amostras = npy.forma[1]
    let dados = npy.comoFloat()
    return try AudioNativo.construir(canais: canais, amostras: amostras, taxa: taxa) { c, buffer in
        for i in buffer.indices { buffer[i] = dados[c * amostras + i] }
    }
}

@Suite("Conversão de taxa e canais")
struct ConversaoTests {
    @Test("a reamostragem bate com o librosa.resample(soxr_hq) nos casos de referência")
    func contraOLibrosa() async throws {
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 16)
        let indice = (try lerJSONExato(Referencias.versionada("reamostragem/reamostragem.json")) as! [String: Any])["casos"] as! [[String: Any]]
        var maior: Double = 0
        let tolerancia = try toleranciaDefinitiva("soxr")
        for caso in indice {
            let i = inteiro(caso["caso"]), taxaIn = numero(caso["taxa_entrada"]), taxaOut = numero(caso["taxa_saida"]), canais = inteiro(caso["canais"])
            let entrada = try ArrayNPY(url: Referencias.versionada("reamostragem/entrada_\(i).npy"))
            let esperado = try ArrayNPY(url: Referencias.versionada("reamostragem/saida_\(i).npy"))
            // `converter` entrega 1 ou 2 canais; a entrada de 3 canais do caso 9 volta com os dois primeiros (os do librosa, canal a canal)
            let canaisDeSaida = min(canais, 2)
            let obtido = try await motor.converter(audioDe(entrada, taxa: taxaIn), taxa: taxaOut, canais: canaisDeSaida)
            #expect(obtido.canais == canaisDeSaida)
            #expect(obtido.amostras == inteiro(caso["amostras_esperadas"]), "caso \(i): ceil(N * razão)")
            #expect(obtido.amostras == esperado.forma[1])
            let ref = esperado.comoFloat()
            for c in 0..<canaisDeSaida {
                let o = obtido.copiarCanal(c)
                let r = Array(ref[c * obtido.amostras..<(c + 1) * obtido.amostras])
                let escala = max(r.map { abs(Double($0)) }.max() ?? 0, 1e-30)
                let erro = zip(o, r).map { abs(Double($0) - Double($1)) }.max()! / escala
                maior = max(maior, erro)
                #expect(erro <= tolerancia, "caso \(i) (\(Int(taxaIn)) -> \(Int(taxaOut)) Hz, \(canais) canais), canal \(c): \(erro)")
            }
        }
        print("erro relativo máximo da reamostragem contra o librosa (tarefa 6.4): \(maior)")
    }

    @Test("mono: a média dos canais em float32 é a do librosa.to_mono, para 2 e 3 canais")
    func paraMono() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for canais in [2, 3] {
            let entrada = try ArrayNPY(url: Referencias.versionada("reamostragem/mono_entrada_\(canais).npy"))
            let esperado = try ArrayNPY(url: Referencias.versionada("reamostragem/mono_saida_\(canais).npy")).comoFloat()
            let mono = try await motor.converter(audioDe(entrada, taxa: 44100), taxa: 44100, canais: 1)
            #expect(mono.canais == 1)
            #expect(mono.copiarCanal(0).map(\.bitPattern) == esperado.map(\.bitPattern), "\(canais) canais")
        }
    }

    @Test("estéreo: mono é duplicado e acima de 2 canais ficam os dois primeiros")
    func paraEstereo() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let mono = try AudioNativo.construir(canais: 1, amostras: 100, taxa: 44100) { _, b in for i in b.indices { b[i] = Float(i) / 100 } }
        let estereo = try await motor.converter(mono, taxa: 44100, canais: 2)
        #expect(estereo.canais == 2)
        #expect(estereo.copiarCanal(0) == estereo.copiarCanal(1))
        #expect(estereo.copiarCanal(0) == mono.copiarCanal(0))
        let tres = try AudioNativo.construir(canais: 3, amostras: 50, taxa: 44100) { c, b in for i in b.indices { b[i] = Float(c * 100 + i) } }
        let dois = try await motor.converter(tres, taxa: 44100, canais: 2)
        #expect(dois.canais == 2)
        #expect(dois.copiarCanal(0) == tres.copiarCanal(0) && dois.copiarCanal(1) == tres.copiarCanal(1))
    }

    @Test("o tamanho de saída é ceil(N · razão) e a taxa do resultado é a pedida")
    func tamanhos() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        for (n, taxaIn, taxaOut) in [(44100, 44100.0, 22050.0), (44101, 44100.0, 22050.0), (22050, 22050.0, 44100.0), (100_001, 48000.0, 44100.0), (3, 44100.0, 22050.0)] {
            let a = try AudioNativo.construir(canais: 1, amostras: n, taxa: taxaIn) { _, b in for i in b.indices { b[i] = sinf(Float(i) * 0.1) } }
            let r = try await motor.converter(a, taxa: taxaOut, canais: 1)
            #expect(r.amostras == Int((Double(n) * taxaOut / taxaIn).rounded(.up)), "N = \(n), \(taxaIn) -> \(taxaOut)")
            #expect(r.taxa == taxaOut)
        }
    }

    @Test("argumentos inválidos viram erro de entrada e job cancelado vira CancellationError")
    func errosECancelamento() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 0)
        let a = try AudioNativo.construir(canais: 1, amostras: 1000, taxa: 44100) { _, _ in }
        await #expect(throws: ErroDoMotor.self) { _ = try await motor.converter(a, taxa: 22050, canais: 3) }
        await #expect(throws: ErroDoMotor.self) { _ = try await motor.converter(a, taxa: -1, canais: 1) }
        let tarefa = Task { await Task.yield(); return try await motor.converter(a, taxa: 22050, canais: 1) }
        tarefa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await tarefa.value }
    }
}
