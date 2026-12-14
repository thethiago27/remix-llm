import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 14.6 e 14.7: fidelidade de BancoDeSilabas (extrair, fundamental, notaBase, alvo e tocar)
// contra todas as fixtures em Tests/Referencias/chops/sintetica/ (T1 e T2) + Property 23: Chops.

/// Gerador determinístico leve (SplitMix64) para PropertyBased a partir de semente UInt64.
private struct GeradorDeterministico {
    var estado: UInt64
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E3779B97F4A7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func fracao() -> Double { Double(proximo() >> 11) / Double(UInt64(1) << 53) }
    mutating func inteiro(em faixa: ClosedRange<Int>) -> Int {
        let tam = UInt64(faixa.upperBound - faixa.lowerBound + 1)
        return faixa.lowerBound + Int(proximo() % tam)
    }
}

@Suite("Chops (BancoDeSilabas e Property 23)")
struct ChopsTests {
    @Test("Property 23: Chops — zona de tecla minimiza |alvo + transpor - midi|, ajuste em [-12, 12] e duração <= colcheia")
    func property23Chops() async throws {
        await propertyCheck(count: 250, input: Gen.uint64(in: 0...UInt64.max)) { semente in
            var rng = GeradorDeterministico(estado: semente)
            let nSilabas = rng.inteiro(em: 1...12)
            var midis: [Double] = []
            var silabasJSON: [String] = []
            for k in 0..<nSilabas {
                let m = 36.0 + rng.fracao() * 54.0  // [36, 90]
                midis.append(m)
                silabasJSON.append(#"{"inicio": \#(k * 1000), "fim": \#(k * 1000 + 8000), "midi": \#(m), "instabilidade": 0.05, "nivel_db": -5.0}"#)
            }
            let tonica = rng.inteiro(em: 0...11)
            let modo = rng.inteiro(em: 0...1) == 0 ? "maior" : "menor"
            let grau = rng.inteiro(em: 1...14)
            let transpor = rng.inteiro(em: -18...18)  // inclui extremos além de ±12 para exercitar o clip
            let bpm = 60.0 + rng.fracao() * 140.0
            let swing = rng.fracao() * 0.4
            let compasso = rng.inteiro(em: 0...31)
            let passo = rng.inteiro(em: 0...15)

            // Distância arbitrária até a próxima batida (de 1 semicolcheia até 2 compassos)
            let amostrasPorCompasso = (4.0 * 60.0 / bpm) * 44100.0
            let passoIni = Int64(((Double(compasso) + (Double(passo) + (passo % 2 == 1 ? swing : 0.0)) / 16.0) * amostrasPorCompasso).rounded(.toNearestOrEven))
            let deltaProx = Int64(Double(rng.inteiro(em: 1...32)) * (amostrasPorCompasso / 16.0))
            let proxima = passoIni + max(1, deltaProx)

            let params = """
            {"silabas": [\(silabasJSON.joined(separator: ","))], "tonica": \(tonica), "modo": "\(modo)", "grau": \(grau), "transpor": \(transpor), "bpm": \(bpm), "sr": 44100, "swing": \(swing), "compasso": \(compasso), "passo": \(passo), "proxima": \(proxima)}
            """
            let res = try diagnosticar("chops_escolher_zona", params)
            let alvoMidi = inteiro(res["alvo_midi"])
            let escolhida = res["silaba"] as! [String: Any]
            let midiEscolhida = numero(escolhida["midi"])
            let ajuste = numero(res["ajuste_semitons"])
            let colcheia = inteiro(res["colcheia"])
            let duracao = inteiro(res["duracao"])
            let duracaoTocada = inteiro(res["duracao_tocada"])

            // 1. Zona de tecla: minimiza |alvo + transpor - midi| sobre todas as sílabas do banco
            let distEscolhida = abs(Double(alvoMidi + transpor) - midiEscolhida)
            let menorDist = midis.map { abs(Double(alvoMidi + transpor) - $0) }.min()!
            #expect(abs(distEscolhida - menorDist) <= 1e-12, "semente \(semente): zona de tecla violada (\(distEscolhida) > \(menorDist))")

            // 2. Ajuste de afinação sempre em [-12, 12] e igual ao clamp exato
            #expect(ajuste >= -12.0 && ajuste <= 12.0, "semente \(semente): ajuste fora de [-12, 12]: \(ajuste)")
            let ajusteEsperado = min(12.0, max(-12.0, Double(alvoMidi + transpor) - midiEscolhida))
            #expect(abs(ajuste - ajusteEsperado) <= 1e-12)

            // 3. Duração tocada nunca passa de uma colcheia (e nem do intervalo até a próxima batida)
            #expect(duracao <= colcheia, "semente \(semente): duracao \(duracao) > colcheia \(colcheia)")
            #expect(duracaoTocada <= colcheia, "semente \(semente): duracaoTocada \(duracaoTocada) > colcheia \(colcheia)")
            #expect(duracaoTocada <= max(0, Int(proxima - passoIni)))
        }
    }
}
