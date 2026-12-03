import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.15 (Componente 12, Requisitos 36.3 e 49.3): a afinação de referência das quatro músicas, conferida nos detalhes da linha de base
// contra `L-AFINACAO-REFERENCIA-CENTS`, e a F-AFINACAO-REFERENCIA, que a 36.15 implementa porque "I'm your girl right" passa do limiar: com a
// flag, a síntese do baixo, dos sintes e dos chops sobe `afinacao_cents` / 100 semitons. O sintoma é o 2 da triagem (desafinado). Buses `baixo`,
// `sintes`, `chops` e master; que a flag sozinha não muda os outros buses é a Propriedade 28 (`IsolamentoDasFlagsTests`), e aqui também.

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

/// Uma seção com voz, harmonia original, 808, sintes e chops: o baixo, os sintes e os chops são sintetizados (ou afinados) em A440.
private func planoDaSintese() -> Plano {
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.fonte = "S4"
    drop.vocal = .normal
    drop.harmoniaOriginal = true
    drop.kick = "x...x...x...x..."
    drop.baixo.padrao = "x.x.x.x.x.x.x.x."
    drop.baixo.timbre = .b808
    drop.baixo.graus = [1, 5]
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    drop.sintes = [saw]
    var chops = Chops(padrao: "x...x...x...x...")
    chops.graus = [1, 3, 5]
    drop.chops = chops
    return Plano(bpm: 120, secoes: [drop])
}

@Suite("F-AFINACAO-REFERENCIA (tarefa 36.15)", .serialized)
struct AfinacaoReferenciaTests {
    @Test("a F-AFINACAO-REFERENCIA está no catálogo do motor: sintoma 2, buses baixo, sintes, chops e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-AFINACAO-REFERENCIA" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-AFINACAO-REFERENCIA", sintomas: [2], busesAlterados: ["baixo", "sintes", "chops", "master"]))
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

    @Test("no render: com 20 cents nos detalhes, o baixo, os sintes, os chops e o master mudam, e a bateria, a harmonia, a voz e o fx ficam iguais; com 3 cents (abaixo do limiar) a flag vale e não muda nada; sem os detalhes, ela fica de fora com o aviso")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDaSintese()
        var d = DetalhesDeTeste()
        d.afinacaoCents = 20
        let semFlag = try await musica.impressao(plano)
        let comFlag = try await musica.impressao(plano, flags: flag, detalhes: try d.detalhes(para: musica.analise))
        #expect(comFlag.flagsEfetivas == ["F-AFINACAO-REFERENCIA"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        for bus in ["baixo", "sintes", "chops", "master"] {
            #expect(semFlag.audio[bus] != nil && semFlag.audio[bus] != comFlag.audio[bus], "a flag não mudou o bus \(bus)")
        }
        for bus in ["bateria", "harmonia", "vocal", "fx"] where semFlag.audio[bus] != nil {
            #expect(semFlag.audio[bus] == comFlag.audio[bus], "a flag mudou o bus \(bus), que ela não declara")
        }
        d.afinacaoCents = 3
        let abaixo = try await musica.impressao(plano, flags: flag, detalhes: try d.detalhes(para: musica.analise))
        #expect(abaixo.flagsEfetivas == ["F-AFINACAO-REFERENCIA"] && abaixo.audio == semFlag.audio, "3 cents: \(abaixo.flagsEfetivas)")
        let semDetalhes = try await musica.impressao(plano, flags: flag)
        #expect(semDetalhes.flagsEfetivas.isEmpty && semDetalhes.avisos == ["Flag F-AFINACAO-REFERENCIA ignorada: a análise não tem os detalhes."],
                "\(semDetalhes.avisos)")
    }
}

@Suite("Afinação de referência das quatro músicas (tarefa 36.15)", .serialized,
       .enabled(if: ["guess", "hot-sexy", "danceteria", "im-your-girl-right"].allSatisfy {
           FileManager.default.fileExists(atPath: Referencias.local("qualidade/linha-de-base-v1-2026-11-30/\($0)/detalhes.json").path)
       }))
struct AfinacaoDasQuatroMusicasTests {
    @Test("nos detalhes da linha de base, só I'm your girl right passa de L-AFINACAO-REFERENCIA-CENTS (9,2 cents na voz); Guess, Hot & Sexy e Danceteria ficam abaixo")
    func quatroMusicas() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let limiares = try #require(try LeitorJSON.ler(try await motor.diagnosticar("limiares_do_motor").json).objeto)
        let limiar = try #require(limiares["L-AFINACAO-REFERENCIA-CENTS"]?.comoDoublePython)
        var passam: [String] = []
        for musica in ["guess", "hot-sexy", "danceteria", "im-your-girl-right"] {
            let url = try EntradasDaTriagem.conferido("\(musica)/detalhes.json", raiz: Referencias.local("qualidade/linha-de-base-v1-2026-11-30"))
            let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: url, encoding: .utf8))
            let porStem = detalhes.objeto["afinacao_cents_por_stem"]?.objeto
            let stems = ["voz", "harmonia", "baixo"].map { "\($0) \(porStem?[$0]?.comoDoublePython.map { String(format: "%.1f", $0) } ?? "-")" }
            print("AFINACAO-REFERENCIA \(musica): \(String(format: "%.1f", detalhes.afinacaoCents)) cents (\(stems.joined(separator: ", "))); limiar \(limiar)")
            if abs(detalhes.afinacaoCents) >= limiar { passam.append(musica) }
        }
        #expect(passam == ["im-your-girl-right"], "passam do limiar: \(passam)")
    }
}
