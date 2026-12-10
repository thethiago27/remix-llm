import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes da flag `F-MASTER-ESTUDIO` (cadeia de masterização de estúdio inspirada no `CAutoMaster` do Logic Pro).

private func senoideEstereo(freqHz: Double, amplitude: Float = 0.25, duracaoS: Double = 1.0,
                            taxa: Double = 44100.0, faseDirRad: Double = 0.0) throws -> AudioNativo {
    let n = Int(duracaoS * taxa)
    return try AudioNativo.construir(canais: 2, amostras: n, taxa: taxa) { canal, buf in
        let fase = canal == 1 ? faseDirRad : 0.0
        for i in 0..<n {
            buf[i] = amplitude * Float(sin(2.0 * Double.pi * freqHz * Double(i) / taxa + fase))
        }
    }
}

private func rmsCanal(_ audio: AudioNativo, canal: Int) -> Double {
    var soma = 0.0
    audio.comCanal(canal) { amostras in
        for x in amostras { soma += Double(x) * Double(x) }
    }
    return sqrt(soma / Double(max(1, audio.amostras)))
}

private func picoAbsoluto(_ audio: AudioNativo) -> Float {
    var pico: Float = 0
    for c in 0..<audio.canais {
        audio.comCanal(c) { amostras in
            for x in amostras { pico = max(pico, abs(x)) }
        }
    }
    return pico
}

private func planoCurto(_ kit: Kit) -> Plano {
    var secao = SecaoDoPlano(nome: "estudio", compassos: 4)
    secao.kick = "x...x...x...x..."
    secao.clap = "....x.......x..."
    secao.hat = "..o...o...o...o."
    secao.baixo.padrao = "x.......x......."
    secao.baixo.timbre = .b808
    var plano = Plano(bpm: 124, secoes: [secao])
    plano.kit = kit
    return plano
}

@Suite("F-MASTER-ESTUDIO: masterização de estúdio (CAutoMaster)", .serialized)
struct MasterEstudioTests {
    @Test("a flag F-MASTER-ESTUDIO está no catálogo: sintomas [3, 5, 6], só bus master, experimental")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-MASTER-ESTUDIO" })
        #expect(flag == FlagDoMotor(id: "F-MASTER-ESTUDIO", sintomas: [3, 5, 6], busesAlterados: ["master"]))
    }

    @Test("spread Mid/Side seguro: remove Side no sub (<120 Hz) e protege correlação quando a entrada está fora de fase")
    func spreadMidSideProtecaoDeFase() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        // Sub-grave de 60 Hz com fase aberta/negativa (2,4 rad ≈ 137°, corr ≈ -0,74): o mono-maker <120 Hz deve puxar a correlação para positiva
        let subForaDeFase = try senoideEstereo(freqHz: 60.0, amplitude: 0.3, duracaoS: 0.6, faseDirRad: 2.4)
        let rSub = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread"}"#, entrada: subForaDeFase)
        let jSub = try #require(try LeitorJSON.ler(rSub.json).objeto)
        #expect((jSub["correlacao_antes"]?.comoDoublePython ?? 0) < -0.5)
        #expect((jSub["correlacao_depois"]?.comoDoublePython ?? -1) > 0.7, "mono-maker <120 Hz não corrigiu sub fora de fase: \(rSub.json)")

        // Sinal em 1 kHz com leve diferença estéreo (correlação saudável ~0.85): deve abrir suavemente (> 1.0) mantendo correlação segura
        let medioSaudavel = try senoideEstereo(freqHz: 1000.0, amplitude: 0.25, duracaoS: 0.6, faseDirRad: 0.55)
        let rMed = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"spread"}"#, entrada: medioSaudavel)
        let jMed = try #require(try LeitorJSON.ler(rMed.json).objeto)
        #expect((jMed["fator_spread"]?.comoDoublePython ?? 0) > 1.0)
        #expect((jMed["correlacao_depois"]?.comoDoublePython ?? 0) >= 0.35)
    }

    @Test("Match EQ adaptativo mantém ganhos dentro de ±2,5 dB e caráter analógico preserva nível RMS")
    func matchEqECarater() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let sinal = try senoideEstereo(freqHz: 440.0, amplitude: 0.2, duracaoS: 0.5)
        let rEq = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"match_eq","agressivo":false}"#, entrada: sinal)
        let ganhos = try #require(try LeitorJSON.ler(rEq.json).objeto?["ganhos_db"]?.lista).compactMap(\.comoDoublePython)
        #expect(ganhos.count == 6)
        #expect(ganhos.allSatisfy { abs($0) <= 2.5001 }, "ganho fora de ±2,5 dB: \(ganhos)")

        let rCar = try await motor.diagnosticar("master_estudio", parametros: #"{"estagio":"carater","agressivo":true}"#, entrada: sinal)
        let saidaCar = try #require(rCar.audio)
        let rmsIn = rmsCanal(sinal, canal: 0)
        let rmsOut = rmsCanal(saidaCar, canal: 0)
        #expect(abs(rmsOut - rmsIn) / rmsIn < 0.05, "compensação RMS do caráter desviou: in=\(rmsIn) out=\(rmsOut)")
    }

    @Test("render com F-MASTER-ESTUDIO isola todos os outros buses, respeita teto True Peak, é determinístico e compõe com F-MASTER-DINAMICO")
    func renderCompletoEComposicao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        for kit in [Kit.house, .funk] {
            let plano = planoCurto(kit)
            let semFlag = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                            opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: []))
            let comEstudio1 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                                opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO"]))
            let comEstudio2 = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                                opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO"]))
            let combinado = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                              opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, metricasV2: true, flags: ["F-MASTER-ESTUDIO", "F-MASTER-DINAMICO"]))

            let a = ImpressaoDoRender(semFlag), b1 = ImpressaoDoRender(comEstudio1), b2 = ImpressaoDoRender(comEstudio2)
            #expect(a.audio.filter { $0.key != "master" } == b1.audio.filter { $0.key != "master" }, "\(kit): F-MASTER-ESTUDIO alterou outro bus")
            #expect(b1.audio["master"] != a.audio["master"], "\(kit): F-MASTER-ESTUDIO não alterou o master")
            #expect(b1.audio["master"] == b2.audio["master"], "\(kit): F-MASTER-ESTUDIO não foi determinístico")
            #expect(picoAbsoluto(comEstudio1.master) <= 0.905, "\(kit): pico acima do teto -1 dBTP: \(picoAbsoluto(comEstudio1.master))")
            #expect(combinado.flagsEfetivas.contains("F-MASTER-ESTUDIO") && combinado.flagsEfetivas.contains("F-MASTER-DINAMICO"))
            #expect(combinado.master.amostras == semFlag.master.amostras)
            #expect(picoAbsoluto(combinado.master) <= 0.905)
        }
    }
}
