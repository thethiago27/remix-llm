import Foundation
import RemixMotor
import Testing
@testable import RemixCore

private func criarAnaliseEPlanoLoop(harmoniaOriginal: Bool = false) throws -> (Analise, Plano) {
    let n = 4
    let analise = try Analise(json: [
        "bpm": 120.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.6, "vocal": 0.5]],
        "duracao": .real(Double(n) * 2),
        "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
        "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
    var secao = SecaoDoPlano(nome: "drop", compassos: n)
    secao.fonte = "S1"
    secao.kick = "x...x...x...x..."
    secao.baixo.padrao = "x.......x......."
    secao.baixo.seguirOriginal = true
    secao.harmoniaOriginal = harmoniaOriginal
    return (analise, Plano(bpm: 120, secoes: [secao]))
}

private func audioLoopSintetico(segundos: Double = 4.0, freq: Double = 660.0) throws -> AudioNativo {
    let amostras = Int(segundos * 44100.0)
    return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100.0) { c, buf in
        let f = c == 0 ? freq : freq * 1.01
        for i in 0..<amostras {
            buf[i] = 0.4 * Float(sin(2.0 * .pi * f * Double(i) / 44100.0))
        }
    }
}

private func silencioEstereo(segundos: Double = 8.0) throws -> AudioNativo {
    let amostras = Int(segundos * 44100.0)
    return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100.0) { _, buf in
        buf.initialize(repeating: 0)
    }
}

@Suite("Loops do Catálogo no Motor (ABI 9)", .serialized)
struct AppleLoopsMotorTests {
    @Test("rm_versao_abi está na versão 12")
    func versaoABI() {
        #expect(rm_versao_abi() == 12)
        #expect(VersaoDoMotor.abi == 12)
    }

    @Test("loop com papel percussao altera bus bateria sem NaN nem clipping quando citado na seção")
    func loopRitmicoAlteraBateria() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        var (analise, plano) = try criarAnaliseEPlanoLoop()
        plano.secoes[0].loops = [LoopDoPlano(id: "loop:apple/perc-1", volume: 0.7, papel: .percussao)]
        let vocal = try silencioEstereo()
        let loop = try audioLoopSintetico(segundos: 4.0, freq: 1200.0)
        let opcoes = OpcoesDeRender(buses: ["bateria", "sintes"], flags: [LimitesDoPlano.flagDosSons])

        let base = try await motor.renderizar(
            analise: analise, plano: Plano(bpm: plano.bpm, secoes: [try criarAnaliseEPlanoLoop().1.secoes[0]]),
            stems: StemsDoRender(vocal: vocal), opcoes: OpcoesDeRender(buses: ["bateria", "sintes"])
        )
        let comLoop = try await motor.renderizar(
            analise: analise, plano: plano,
            stems: StemsDoRender(
                vocal: vocal,
                loops: [LoopDoCatalogoDoRender(id: "loop:apple/perc-1", audio: loop, compassos: 2, semitons: 0.0, ganho: 0.5, papel: .percussao)]
            ),
            opcoes: opcoes
        )
        let batBase = try #require(base.buses["bateria"]).copiarCanal(0)
        let batLoop = try #require(comLoop.buses["bateria"]).copiarCanal(0)
        #expect(batLoop != batBase)
        #expect(comLoop.master.copiarCanal(0).allSatisfy { $0.isFinite && abs($0) <= 1.05 })
    }

    @Test("loop harmonico entra em sintes só na seção que o cita e fica fora quando não citado")
    func loopHarmonicoPorSecao() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let vocal = try silencioEstereo()
        let loop = try audioLoopSintetico(segundos: 4.0, freq: 523.25)
        let opcoes = OpcoesDeRender(buses: ["sintes"], flags: [LimitesDoPlano.flagDosSons])

        let (analiseA, varPlanoA) = try criarAnaliseEPlanoLoop(harmoniaOriginal: false)
        var planoComLoop = varPlanoA
        planoComLoop.secoes[0].loops = [LoopDoPlano(id: "loop:apple/harm-1", volume: 0.6, papel: .harmonico)]
        let comTex = try await motor.renderizar(
            analise: analiseA, plano: planoComLoop,
            stems: StemsDoRender(
                vocal: vocal,
                loops: [LoopDoCatalogoDoRender(id: "loop:apple/harm-1", audio: loop, compassos: 2, semitons: 2.0, ganho: 0.4, papel: .harmonico)]
            ),
            opcoes: opcoes
        )
        let sintesTex = try #require(comTex.buses["sintes"])
        #expect(sintesTex.copiarCanal(0).contains { abs($0) > 1e-4 })

        let (analiseB, planoSemLoop) = try criarAnaliseEPlanoLoop(harmoniaOriginal: true)
        let semTex = try await motor.renderizar(
            analise: analiseB, plano: planoSemLoop,
            stems: StemsDoRender(
                vocal: vocal,
                harmonia: try silencioEstereo(),
                loops: [LoopDoCatalogoDoRender(id: "loop:apple/harm-1", audio: loop, compassos: 2, semitons: 2.0, ganho: 0.4, papel: .harmonico)]
            ),
            opcoes: opcoes
        )
        #expect(semTex.buses["sintes"] == nil)
    }
}
