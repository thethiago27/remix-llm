import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.15 (Componente 12, Requisitos 36.3 e 49.3): a afinação de referência das quatro músicas, conferida nos detalhes da linha de base
// contra `L-AFINACAO-REFERENCIA-CENTS`, e a F-AFINACAO-REFERENCIA, que a 36.15 implementa porque "I'm your girl right" passa do limiar: com a
// flag, a síntese do baixo, dos sintes e dos chops sobe `afinacao_cents` / 100 semitons. O sintoma é o 2 da triagem (desafinado). Buses `baixo`,
// `sintes`, `chops` e master; que a flag sozinha não muda os outros buses é a Propriedade 28, e aqui também.

private let flag: Set<FlagDoMotor.ID> = ["F-AFINACAO-REFERENCIA"]
private let taxa = 44100.0

/// A frequência de maior energia de `sinal` entre `de` e `ate` Hz, de 0,01 em 0,01 Hz (Goertzel).
private func frequenciaDoPico(_ sinal: [Float], de: Double, ate: Double) -> Double {
    var melhor = (frequencia: de, energia: -1.0)
    var f = de
    while f <= ate {
        let w = 2 * Double.pi * f / taxa, c = 2 * cos(w)
        var s1 = 0.0, s2 = 0.0
        for x in sinal {
            let s0 = Double(x) + c * s1 - s2
            s2 = s1
            s1 = s0
        }
        let energia = s1 * s1 + s2 * s2 - c * s1 * s2
        if energia > melhor.energia { melhor = (f, energia) }
        f += 0.01
    }
    return melhor.frequencia
}

@Suite("F-AFINACAO-REFERENCIA (tarefa 36.15)", .serialized)
struct AfinacaoReferenciaTests {
    @Test("a F-AFINACAO-REFERENCIA está no catálogo do motor: sintoma 2, buses baixo, sintes, chops e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-AFINACAO-REFERENCIA" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-AFINACAO-REFERENCIA", sintomas: [2], busesAlterados: ["baixo", "sintes", "chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a síntese afinada: o baixo sintetizado com 20 cents a mais soa 2^(0,2/12) acima, e sem desvio o 808, o baixo e o slap saem iguais, bit a bit")
    func sinteseAfinada() throws {
        let n = 44100
        let a440 = try diagnosticarAudio("sintese_baixo", #"{"midi": 45, "n": \#(n)}"#)[0]
        let afinado = try diagnosticarAudio("sintese_baixo", #"{"midi": 45, "n": \#(n), "desvio_semitons": 0.2}"#)[0]
        let f0 = frequenciaDoPico(a440, de: 105, ate: 115), f1 = frequenciaDoPico(afinado, de: 105, ate: 115)
        print("AFINACAO-REFERENCIA: lá 2 em \(f0) Hz sem desvio e \(f1) Hz com 20 cents")
        #expect(abs(f0 - 110) < 0.05, "sem desvio: \(f0) Hz")
        #expect(abs(f1 - 110 * pow(2, 0.2 / 12)) < 0.05, "com 20 cents: \(f1) Hz")
        for (primitiva, parametros) in [("sintese_808", #""midi": 40, "n": 20000, "seco": true"#), ("sintese_baixo", #""midi": 40, "n": 20000"#),
                                        ("sintese_slap", #""midi": 40, "n": 20000"#)] {
            #expect(try diagnosticarAudio(primitiva, "{\(parametros)}") == diagnosticarAudio(primitiva, "{\(parametros), \"desvio_semitons\": 0}"),
                    "\(primitiva): sem desvio, outro áudio")
        }
    }
}

