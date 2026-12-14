import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefa 13.4 — Property 6: Grade.
// Para todo BPM em [40, 240], todo swing em [0, 0.4] e todo compasso c em [0, 160]:
// - amostra é não decrescente;
// - amostra(c + 1) - amostra(c) difere de 240*sr/bpm em no máximo 1 amostra;
// - passo(c, i) não depende de swing para i par, e aplica swing nas semicolcheias ímpares.

private func gradeAmostra(bpm: Double, sr: Int, compasso: Double, swing: Double = 0.0) throws -> Int64 {
    let r = try diagnosticar("grade_amostra", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compasso": \#(compasso)}"#)
    return Int64(inteiro(r["amostra"]))
}

private func gradeAmostras(bpm: Double, sr: Int, compassos: [Double], swing: Double = 0.0) throws -> [Int64] {
    let r = try diagnosticar("grade_amostra", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compassos": \#(listaJSON(compassos))}"#)
    return try #require(r["amostras"] as? [Any]).map { Int64(inteiro($0)) }
}

private func gradePasso(bpm: Double, sr: Int, swing: Double, compasso: Int, passo: Int) throws -> Int64 {
    let r = try diagnosticar("grade_passo", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "compasso": \#(compasso), "passo": \#(passo)}"#)
    return Int64(inteiro(r["amostra"]))
}

private func gradePassos(bpm: Double, sr: Int, swing: Double, passos: [(Int, Int)]) throws -> [Int64] {
    let pares = "[" + passos.map { "[\($0.0),\($0.1)]" }.joined(separator: ",") + "]"
    let r = try diagnosticar("grade_passo", #"{"bpm": \#(bpm), "sr": \#(sr), "swing": \#(swing), "passos": \#(pares)}"#)
    return try #require(r["amostras"] as? [Any]).map { Int64(inteiro($0)) }
}

@Suite("Grade de tempo (Property 6)")
struct GradeTests {
    @Test("arredondamento meio-para-par (FE_TONEAREST)")
    func arredondamentoMeioParaPar() throws {
        // bpm=160, sr=44100: 1 compasso = 66150 amostras; 1/4 = 16537.5 -> 16538 (par); 3/4 = 49612.5 -> 49612 (par, diferente de std::round!)
        #expect(try gradePasso(bpm: 160.0, sr: 44100, swing: 0.0, compasso: 0, passo: 4) == 16538)
        #expect(try gradePasso(bpm: 160.0, sr: 44100, swing: 0.0, compasso: 0, passo: 12) == 49612)
        // bpm=240, sr=128 (potência de 2): frações exatas .5 em IEEE-754 testam o desempate meio-para-par
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 0.5 / 128.0) == 0)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 1.5 / 128.0) == 2)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 2.5 / 128.0) == 2)
        #expect(try gradeAmostra(bpm: 240.0, sr: 128, compasso: 3.5 / 128.0) == 4)
        // Em IEEE-754, 0.015 * 240 / 240 * 100 = 1.4999999999999998 -> 1
        #expect(try gradeAmostra(bpm: 240.0, sr: 100, compasso: 0.015) == 1)
    }

    @Test("propriedade: monotonicidade, erro de no máximo 1 amostra por compasso e swing só nas semicolcheias ímpares")
    func propriedadeGrade() async throws {
        let taxas = [22050, 44100, 48000]
        await propertyCheck(
            count: 200,
            input: Gen.double(in: 40.0...240.0),
            Gen.double(in: 0.0...0.4),
            Gen.int(in: 0..<taxas.count),
            Gen.int(in: 0...159)
        ) { bpm, swing, idxSR, compassoAmostrado in
            let sr = taxas[idxSR]
            // 1. Monotonicidade e passo por compasso em todo [0, 160]
            let compassos = (0...160).map(Double.init)
            let amostras = try gradeAmostras(bpm: bpm, sr: sr, compassos: compassos, swing: swing)
            #expect(amostras.count == 161)
            #expect(amostras[0] == 0)

            let esperadoPorCompasso = 240.0 * Double(sr) / bpm
            for c in 0..<160 {
                let delta = amostras[c + 1] - amostras[c]
                #expect(delta >= 0, "não decrescente em c=\(c)")
                #expect(abs(Double(delta) - esperadoPorCompasso) <= 1.0, "delta=\(delta) vs \(esperadoPorCompasso) em bpm=\(bpm)")
            }

            // 2. Passos 0..15 em dois compassos (0 e compassoAmostrado) com swing vs swing=0
            let pares = (0..<16).map { (compassoAmostrado, $0) }
            let comSwing = try gradePassos(bpm: bpm, sr: sr, swing: swing, passos: pares)
            let semSwing = try gradePassos(bpm: bpm, sr: sr, swing: 0.0, passos: pares)
            let fracoesComSwing = (0..<16).map { i in
                Double(compassoAmostrado) + (Double(i) + (i % 2 == 1 ? swing : 0.0)) / 16.0
            }
            let amostrasEsperadas = try gradeAmostras(bpm: bpm, sr: sr, compassos: fracoesComSwing, swing: swing)

            for i in 0..<16 {
                #expect(comSwing[i] == amostrasEsperadas[i], "fórmula exata passo(\(compassoAmostrado), \(i))")
                if i % 2 == 0 {
                    #expect(comSwing[i] == semSwing[i], "i par (\(i)) não depende de swing")
                } else {
                    #expect(comSwing[i] >= semSwing[i], "i ímpar (\(i)) atrasa com swing >= 0")
                }
                if i > 0 {
                    #expect(comSwing[i] >= comSwing[i - 1], "passos não decrescentes com swing em [0, 0.4]")
                }
            }
            #expect(comSwing[15] <= amostras[compassoAmostrado + 1])
        }
    }

    @Test("parâmetros inválidos na grade devolvem RM_ERRO_ENTRADA")
    func parametrosInvalidos() {
        for payload in [
            #"{"bpm": 0, "sr": 44100, "compasso": 0}"#,
            #"{"bpm": -120, "sr": 44100, "compasso": 0}"#,
            #"{"bpm": 120, "sr": 0, "compasso": 0}"#,
            #"{"bpm": 120, "sr": -44100, "compasso": 0}"#,
        ] {
            var erro: OpaquePointer?
            let status = rm_diagnostico_para_teste("grade_amostra", payload, &erro)
            #expect(status == Int32(RM_ERRO_ENTRADA.rawValue))
            #expect(!consumir(erro).isEmpty)
        }
    }
}
