import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes da flag `F-VOZ-ESTUDIO` (cadeia vocal de estúdio inspirada no `CAutoVox` do Logic Pro).

private func vozSintetica(freqHz: Double, amplitude: Float, duracaoS: Double = 0.8, taxa: Double = 44100.0) throws -> AudioNativo {
    let n = Int(duracaoS * taxa)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { _, buf in
        for i in 0..<n {
            buf[i] = amplitude * Float(sin(2.0 * Double.pi * freqHz * Double(i) / taxa))
        }
    }
}

@Suite("F-VOZ-ESTUDIO: cadeia vocal de estúdio (CAutoVox)", .serialized)
struct VozEstudioTests {
    @Test("a flag F-VOZ-ESTUDIO está no catálogo: sintoma [6], buses [vocal, master], experimental")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-VOZ-ESTUDIO" })
        #expect(flag == FlagDoMotor(id: "F-VOZ-ESTUDIO", sintomas: [6], busesAlterados: ["vocal", "master"]))
    }

    @Test("de-esser split-band atua fortemente em sibilância de 7 kHz e quase nada em fundamental vocal limpa de 1 kHz")
    func deEsserSplitBand() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let sibilante = try vozSintetica(freqHz: 7000.0, amplitude: 0.25)
        let rSib = try await motor.diagnosticar("voz_estudio", entrada: sibilante)
        let jSib = try #require(try LeitorJSON.ler(rSib.json).objeto)
        let redSib = jSib["reducao_maxima_deesser_db"]?.comoDoublePython ?? 0

        let limpa = try vozSintetica(freqHz: 1000.0, amplitude: 0.25)
        let rLimpa = try await motor.diagnosticar("voz_estudio", entrada: limpa)
        let jLimpa = try #require(try LeitorJSON.ler(rLimpa.json).objeto)
        let redLimpa = jLimpa["reducao_maxima_deesser_db"]?.comoDoublePython ?? 0

        #expect(redSib > 3.0, "de-esser não atuou em sibilância 7 kHz: \(redSib) dB")
        #expect(redLimpa < 0.5, "de-esser atuou indevidamente em voz limpa 1 kHz: \(redLimpa) dB")
    }

    @Test("render com F-VOZ-ESTUDIO altera apenas vocal e master e compõe com F-VOZ-POR-SECAO e F-MASTER-ESTUDIO")
    func isolamentoEComposicao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        var secao = SecaoDoPlano(nome: "voz", compassos: 4)
        secao.fonte = "S2"
        secao.vocal = .normal
        secao.kick = "x...x...x...x..."
        secao.baixo.padrao = "x.......x......."
        let plano = Plano(bpm: 124, secoes: [secao])

        let semFlag = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                        opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: []))
        let comVoz = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                       opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: ["F-VOZ-ESTUDIO"]))
        let combinadas = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                           opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: ["F-VOZ-ESTUDIO", "F-VOZ-POR-SECAO", "F-MASTER-ESTUDIO"]))

        let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comVoz)
        for (bus, hash) in a.audio where bus != "vocal" && bus != "master" {
            #expect(b.audio[bus] == hash, "F-VOZ-ESTUDIO alterou bus não declarado: \(bus)")
        }
        #expect(b.audio["vocal"] != a.audio["vocal"])
        #expect(b.audio["master"] != a.audio["master"])
        #expect(combinadas.flagsEfetivas == ["F-VOZ-POR-SECAO", "F-MASTER-ESTUDIO", "F-VOZ-ESTUDIO"])
        #expect(combinadas.master.amostras == semFlag.master.amostras)
    }
}
