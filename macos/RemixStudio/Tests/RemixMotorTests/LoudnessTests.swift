import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 6.5 e Property 15 (loudness). Referências: pyloudnorm 0.2.0, capturadas na tarefa 2.5 (dsp/loudness.json).

private let taxa = 44100.0

private func seno(_ nivelDb: Double, _ hz: Double = 1000, amostras: Int = 3 * 44100) -> [Double] {
    (0..<amostras).map { pow(10, nivelDb / 20) * sin(2 * .pi * hz * Double($0) / taxa) }
}

private func ruido(escala: Double, amostras: Int = 3 * 44100) throws -> [Double] {
    try valores(try diagnosticar("pcg64_valores", #"{"semente": 7, "n": \#(amostras)}"#)).map { $0 * escala }
}

private func audio(_ canais: [[Double]]) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais.count, amostras: canais[0].count, taxa: taxa) { canal, buffer in
        for i in buffer.indices { buffer[i] = Float(canais[canal][i]) }  // o motor guarda float32; o cálculo é em float64
    }
}

/// LUFS integrado pelo motor; nil quando o motor devolve null (o -inf do Python).
private func lufs(_ canais: [[Double]]) throws -> Double? {
    let a = try audio(canais)
    let r = try diagnosticar("lufs", entrada: a.handle)
    return r["lufs"] is NSNull ? nil : numero(r["lufs"])
}

@Suite("Loudness (pyloudnorm)")
struct LoudnessTests {
    @Test("os coeficientes do filtro K (high_shelf e high_pass a 44.100 Hz) batem com o IIRfilter do pyloudnorm")
    func filtroK() throws {
        let referencia = (try lerJSONExato(Referencias.versionada("dsp/loudness.json")) as! [String: Any])["filtros_k"] as! [String: [String: [Any]]]
        let r = try diagnosticar("lufs_filtro_k", #"{"taxa": 44100}"#)
        for estagio in ["high_shelf", "high_pass"] {
            let obtido = r[estagio] as! [String: [Any]]
            for chave in ["b", "a"] {
                for (x, y) in zip(obtido[chave]!.map(numero), referencia[estagio]![chave]!.map(numero)) {
                    #expect(abs(x - y) <= 1e-15 * max(abs(y), 1), "\(estagio).\(chave): \(x) contra \(y)")
                }
            }
        }
    }

    @Test("os casos de referência do pyloudnorm batem até 0,01 LU, e silêncio e áudio curto dão o mesmo que o Python")
    func casosDeReferencia() throws {
        let casos = (try lerJSONExato(Referencias.versionada("dsp/loudness.json")) as! [String: Any])["casos"] as! [String: [String: Any]]
        let tolerancia = try toleranciaDefinitiva("lufs")
        let ruido3s = try ruido(escala: 0.1)
        let entradas: [String: [[Double]]] = [
            "seno_1k_menos_20": [seno(-20)], "seno_1k_menos_10": [seno(-10)], "seno_100_menos_6": [seno(-6, 100)], "seno_8k_menos_6": [seno(-6, 8000)],
            "ruido_semente_7": [ruido3s],
            "estereo_assimetrico": [seno(-12, 440), ruido3s.map { $0 * 0.5 }],  // 0,05 = 0,1 * 0,5
            "gate_relativo": [seno(-50) + seno(-10) + seno(-30)],
            "silencio": [Array(repeating: 0, count: 3 * 44100)],
        ]
        var maior = 0.0
        for (nome, canais) in entradas {
            let esperado = casos[nome]!["lufs"]
            let obtido = try lufs(canais)
            if esperado is NSNull || esperado == nil {
                #expect(obtido == nil, "\(nome): o Python devolve -inf")
            } else {
                let valorObtido = try #require(obtido, "\(nome) devolveu nil")
                let diferenca = abs(valorObtido - numero(esperado))
                maior = max(maior, diferenca)
                #expect(diferenca <= tolerancia, "\(nome): \(valorObtido) contra \(numero(esperado))")
            }
        }
        print("diferença máxima de LUFS contra o pyloudnorm (tarefa 6.5): \(maior) LU")
        #expect(maior <= tolerancia / 4)
        // abaixo de 0,4 s o pyloudnorm lança ValueError("Audio must have length greater than the block size.")
        var erro: OpaquePointer?
        let curto = try audio([Array(seno(-10).prefix(Int(0.3 * taxa)))])
        let status = rm_diagnostico(nil, "lufs", "{}", curto.handle, nil, nil, &erro)
        #expect(status == RM_ERRO_ENTRADA)
        #expect(consumir(erro) == (casos["curto_0_3_s"]!["erro"] as! String))
    }
}

@Suite("Loudness: propriedades (Property 15)")
struct LoudnessPropriedadesTests {
    private func sinal(frequencia: Double, nivelDb: Double, amostras: Int, fase: Double) -> [Double] {
        (0..<amostras).map { pow(10, nivelDb / 20) * sin(2 * .pi * frequencia * Double($0) / taxa + fase) }
    }

    @Test("propriedade: um ganho g soma 20·log10(g) ao LUFS (até 0,01 LU), e trocar os canais não muda nada")
    func ganhoETrocaDeCanais() async {
        await propertyCheck(count: 40, input: Gen.int(in: 100...8000), Gen.int(in: -10 ... -3), Gen.int(in: 20_000...66_150), Gen.int(in: 1...1000)) { hz, nivel, amostras, milGanho in
            // ganho em [0,01, 10] numa escala logarítmica; o sinal é forte o bastante (>= -10 dBFS) para ficar acima da porta de -70 LUFS mesmo com g = 0,01
            let g = pow(10, (Double(milGanho) / 1000) * 3 - 2)
            let esquerda = sinal(frequencia: Double(hz), nivelDb: Double(nivel), amostras: amostras, fase: 0.3)
            let direita = sinal(frequencia: Double(hz) * 1.5, nivelDb: Double(nivel) - 3, amostras: amostras, fase: 1.1)
            let medidoBase = try lufs([esquerda, direita])
            let medidoAmplificado = try lufs([esquerda.map { $0 * g }, direita.map { $0 * g }])
            let base = try #require(medidoBase)
            let amplificado = try #require(medidoAmplificado)
            #expect(abs((amplificado - base) - 20 * log10(g)) <= 0.01, "g = \(g): \(amplificado - base) contra \(20 * log10(g))")
            let medidoTrocado = try lufs([direita, esquerda])
            let trocado = try #require(medidoTrocado)
            #expect(abs(trocado - base) <= 1e-9, "trocar os canais mudou o resultado")
        }
    }

    @Test("silêncio de qualquer duração a partir de 0,4 s devolve nil")
    func silencio() async {
        await propertyCheck(count: 15, input: Gen.int(in: 17_640...100_000)) { amostras in
            let medido = try lufs([Array(repeating: 0, count: amostras)])
            #expect(medido == nil)
        }
    }
}
