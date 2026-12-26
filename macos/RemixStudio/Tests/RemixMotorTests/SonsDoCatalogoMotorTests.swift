import Foundation
import PropertyBased
import RemixMotor
import Testing
@testable import RemixCore

// Tarefas 12.4 e 12.5:
// - colocação por seção/papel, HPF por bus, fade de 5 ms, ganho×volume, ID fora da tabela e tabela inválida
// - Property 23: bits idênticos sem F-SONS-DO-CATALOGO (Requisitos 14.12, 14.13)

@Suite("Motor ABI 9: F-SONS-DO-CATALOGO (tarefas 12.4 e 12.5)", .serialized)
struct SonsDoCatalogoMotorTests {
    private func analiseDuasSecoes(n: Int = 4) throws -> Analise {
        let total = n * 2
        return try Analise(json: [
            "bpm": 120.0,
            "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...total).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.4, "vocal": 0.5],
                ["id": "S2", "rotulo": "b", "compasso_inicio": .inteiro(Int64(n)), "compassos": .inteiro(Int64(n)), "energia": 0.8, "vocal": 0.5],
            ],
            "duracao": .real(Double(total) * 2),
            "notas_baixo": .lista((0..<total).map { _ in .inteiro(0) }),
            "acordes": .lista((0..<total).map { _ in .lista([0, "maior"]) }),
        ])
    }

    private func senoEstereo(segundos: Double, freq: Double, amp: Float = 0.4) throws -> AudioNativo {
        let amostras = Int(segundos * 44100.0)
        return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100.0) { _, buf in
            for i in 0..<amostras {
                buf[i] = amp * Float(sin(2.0 * .pi * freq * Double(i) / 44100.0))
            }
        }
    }

    private func silencioEstereo(segundos: Double = 16.0) throws -> AudioNativo {
        let amostras = Int(segundos * 44100.0)
        return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100.0) { _, buf in
            buf.initialize(repeating: 0)
        }
    }

    private func rms(_ x: [Float], de: Int, ate: Int) -> Float {
        let lo = max(0, de), hi = min(x.count, ate)
        guard hi > lo else { return 0 }
        var soma: Double = 0
        for i in lo..<hi { soma += Double(x[i]) * Double(x[i]) }
        return Float((soma / Double(hi - lo)).squareRoot())
    }

    @Test("loop toca só na seção que o cita, respeita papel e fade de 5 ms")
    func colocacaoPorSecaoEPapel() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 4)
        let vocal = try silencioEstereo(segundos: 16.0)
        let loop = try senoEstereo(segundos: 4.0, freq: 880.0, amp: 0.5)

        var s1 = SecaoDoPlano(nome: "intro", compassos: 4)
        s1.fonte = "S1"
        var s2 = SecaoDoPlano(nome: "drop", compassos: 4)
        s2.fonte = "S2"
        s2.loops = [LoopDoPlano(id: "loop:test/pad", volume: 0.8, papel: .harmonico)]
        let plano = Plano(bpm: 120, secoes: [s1, s2])

        let render = try await motor.renderizar(
            analise: analise, plano: plano,
            stems: StemsDoRender(vocal: vocal, loops: [LoopDoCatalogoDoRender(id: "loop:test/pad", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .harmonico)]),
            opcoes: OpcoesDeRender(buses: ["sintes", "bateria"], flags: [LimitesDoPlano.flagDosSons])
        )
        let sintes = try #require(render.buses["sintes"]).copiarCanal(0)
        let meio = 8 * 44100 // S1 = [0..8s], S2 = [8..16s]
        let rmsS1 = rms(sintes, de: 44100, ate: meio - 4410)
        let rmsS2 = rms(sintes, de: meio + 4410, ate: meio + 4 * 44100)
        #expect(rmsS1 < 1e-4, "S1 não citou o loop mas teve RMS \(rmsS1)")
        #expect(rmsS2 > 0.01, "S2 deveria ter sinal do loop, RMS \(rmsS2)")
        // Fade de início em S2: primeira amostra próxima de zero
        #expect(abs(sintes[meio]) < 0.01)
    }

    @Test("HPF de percussao atenua grave abaixo de 220 Hz")
    func hpfPercussao() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 2)
        let vocal = try silencioEstereo(segundos: 8.0)
        let sub = try senoEstereo(segundos: 4.0, freq: 60.0, amp: 0.5)
        let agudo = try senoEstereo(segundos: 4.0, freq: 1200.0, amp: 0.5)

        var s1 = SecaoDoPlano(nome: "a", compassos: 2); s1.fonte = "S1"
        s1.loops = [LoopDoPlano(id: "loop:test/sub", volume: 0.8, papel: .percussao)]
        var s2 = SecaoDoPlano(nome: "b", compassos: 2); s2.fonte = "S2"
        s2.loops = [LoopDoPlano(id: "loop:test/agudo", volume: 0.8, papel: .percussao)]
        let plano = Plano(bpm: 120, secoes: [s1, s2])

        let render = try await motor.renderizar(
            analise: analise, plano: plano,
            stems: StemsDoRender(vocal: vocal, loops: [
                LoopDoCatalogoDoRender(id: "loop:test/sub", audio: sub, compassos: 2, semitons: 0, ganho: 0.6, papel: .percussao),
                LoopDoCatalogoDoRender(id: "loop:test/agudo", audio: agudo, compassos: 2, semitons: 0, ganho: 0.6, papel: .percussao),
            ]),
            opcoes: OpcoesDeRender(buses: ["bateria"], flags: [LimitesDoPlano.flagDosSons])
        )
        let bat = try #require(render.buses["bateria"]).copiarCanal(0)
        let rmsSub = rms(bat, de: 22050, ate: 3 * 44100)
        let rmsAgudo = rms(bat, de: 4 * 44100 + 22050, ate: 7 * 44100)
        #expect(rmsAgudo > rmsSub * 3.0, "esperava HPF atenuar 60 Hz em percussao (sub=\(rmsSub), agudo=\(rmsAgudo))")
    }

    @Test("ganho x volume escala amplitude proporcionalmente")
    func ganhoVezesVolume() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 2)
        let vocal = try silencioEstereo(segundos: 8.0)
        let loop = try senoEstereo(segundos: 4.0, freq: 800.0, amp: 0.4)

        var s1 = SecaoDoPlano(nome: "a", compassos: 2); s1.fonte = "S1"
        s1.loops = [LoopDoPlano(id: "loop:test/g", volume: 0.25, papel: .harmonico)]
        var s2 = SecaoDoPlano(nome: "b", compassos: 2); s2.fonte = "S2"
        s2.loops = [LoopDoPlano(id: "loop:test/g", volume: 0.5, papel: .harmonico)]
        let plano = Plano(bpm: 120, secoes: [s1, s2])

        let render = try await motor.renderizar(
            analise: analise, plano: plano,
            stems: StemsDoRender(vocal: vocal, loops: [LoopDoCatalogoDoRender(id: "loop:test/g", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .harmonico)]),
            opcoes: OpcoesDeRender(buses: ["sintes"], flags: [LimitesDoPlano.flagDosSons])
        )
        let sintes = try #require(render.buses["sintes"]).copiarCanal(0)
        let rms1 = rms(sintes, de: 22050, ate: 3 * 44100)
        let rms2 = rms(sintes, de: 4 * 44100 + 22050, ate: 7 * 44100)
        #expect(rms1 > 0.001)
        let razao = rms2 / rms1
        #expect(abs(razao - 2.0) < 0.15, "esperava razão ~2.0, veio \(razao)")
    }

    @Test("ID fora da tabela e tabela inválida retornam erro de entrada")
    func errosDeEntrada() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 2)
        let vocal = try silencioEstereo(segundos: 8.0)
        let loop = try senoEstereo(segundos: 4.0, freq: 440.0)

        var s1 = SecaoDoPlano(nome: "a", compassos: 2); s1.fonte = "S1"
        s1.loops = [LoopDoPlano(id: "loop:test/faltando", volume: 0.5, papel: .harmonico)]
        let plano = Plano(bpm: 120, secoes: [s1])

        // ID fora da tabela
        do {
            _ = try await motor.renderizar(
                analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal),
                opcoes: OpcoesDeRender(flags: [LimitesDoPlano.flagDosSons])
            )
            Issue.record("esperava ErroDoMotor para ID ausente na tabela")
        } catch let ErroDoMotor.entrada(msg) {
            #expect(msg.contains("faltando"))
        }

        // Compassos inválido (3 não está em {1,2,4,8})
        do {
            _ = try await motor.renderizar(
                analise: analise, plano: plano,
                stems: StemsDoRender(vocal: vocal, loops: [LoopDoCatalogoDoRender(id: "loop:test/faltando", audio: loop, compassos: 3, semitons: 0, ganho: 0.5, papel: .harmonico)]),
                opcoes: OpcoesDeRender(flags: [LimitesDoPlano.flagDosSons])
            )
            Issue.record("esperava ErroDoMotor para compassos == 3")
        } catch is ErroDoMotor {}

        // IDs duplicados na tabela
        do {
            _ = try await motor.renderizar(
                analise: analise, plano: plano,
                stems: StemsDoRender(vocal: vocal, loops: [
                    LoopDoCatalogoDoRender(id: "loop:test/faltando", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .harmonico),
                    LoopDoCatalogoDoRender(id: "loop:test/faltando", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .harmonico),
                ]),
                opcoes: OpcoesDeRender(flags: [LimitesDoPlano.flagDosSons])
            )
            Issue.record("esperava ErroDoMotor para IDs duplicados na tabela")
        } catch is ErroDoMotor {}
    }

    @Test("entra e sai: o loop toca só nos compassos pedidos, com fade nas duas bordas, e o mesmo loop pode voltar na seção")
    func entradaESaida() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 8)
        let loop = try senoEstereo(segundos: 4.0, freq: 880.0, amp: 0.5)
        var secao = SecaoDoPlano(nome: "drop", compassos: 8)
        secao.fonte = "S1"
        secao.loops = [LoopDoPlano(id: "loop:test/perc", volume: 0.8, papel: .percussao, entra: 3, sai: 4),
                       LoopDoPlano(id: "loop:test/perc", volume: 0.8, papel: .percussao, entra: 7)]
        let render = try await motor.renderizar(
            analise: analise, plano: Plano(bpm: 120, secoes: [secao]),
            stems: StemsDoRender(vocal: try silencioEstereo(segundos: 32), loops: [
                LoopDoCatalogoDoRender(id: "loop:test/perc", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .percussao)]),
            opcoes: OpcoesDeRender(buses: ["bateria"], flags: [LimitesDoPlano.flagDosSons])
        )
        let bateria = try #require(render.buses["bateria"]).copiarCanal(0)
        // percussão, e não harmônico: o reverb dos harmônicos deixa cauda depois do `sai`
        let compasso = 2 * 44100
        let margem = 4410
        for c in 0..<8 {
            let nivel = rms(bateria, de: c * compasso + margem, ate: (c + 1) * compasso - margem)
            if [2, 3, 6, 7].contains(c) {
                #expect(nivel > 0.01, "compasso \(c + 1) deveria tocar, RMS \(nivel)")
            } else {
                #expect(nivel < 1e-4, "compasso \(c + 1) deveria ficar em silêncio, RMS \(nivel)")
            }
        }
        #expect(abs(bateria[2 * compasso]) < 0.01 && abs(bateria[4 * compasso - 1]) < 0.01)
    }

    @Test("entra 1 e sai no fim dão os mesmos bits do loop sem os campos")
    func intervaloInteiroNaoMudaBits() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 4)
        let loop = try senoEstereo(segundos: 4.0, freq: 740.0, amp: 0.5)
        func render(_ citado: LoopDoPlano) async throws -> [UInt32] {
            var secao = SecaoDoPlano(nome: "drop", compassos: 4)
            secao.fonte = "S1"
            secao.loops = [citado]
            return try await motor.renderizar(
                analise: analise, plano: Plano(bpm: 120, secoes: [secao]),
                stems: StemsDoRender(vocal: try silencioEstereo(), loops: [
                    LoopDoCatalogoDoRender(id: "loop:test/x", audio: loop, compassos: 2, semitons: 0, ganho: 0.5, papel: .percussao)]),
                opcoes: OpcoesDeRender(flags: [LimitesDoPlano.flagDosSons])
            ).master.copiarCanal(0).map(\.bitPattern)
        }
        let semCampos = try await render(LoopDoPlano(id: "loop:test/x", volume: 0.7))
        let inteiro = try await render(LoopDoPlano(id: "loop:test/x", volume: 0.7, entra: 1, sai: 4))
        #expect(semCampos == inteiro)
    }

    @Test("seis loops na seção entram; sete, intervalo invertido, fora da seção ou cruzado com o mesmo loop são erro de entrada")
    func limitesDoIntervalo() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 4)
        let loop = try senoEstereo(segundos: 4.0, freq: 500.0, amp: 0.2)
        let tabela = (1...7).map { LoopDoCatalogoDoRender(id: "loop:test/\($0)", audio: loop, compassos: 2, semitons: 0, ganho: 0.3, papel: .percussao) }
        let vocal = try silencioEstereo()
        func rodar(_ loops: [LoopDoPlano]) async throws {
            var secao = SecaoDoPlano(nome: "drop", compassos: 4)
            secao.fonte = "S1"
            secao.loops = loops
            _ = try await motor.renderizar(analise: analise, plano: Plano(bpm: 120, secoes: [secao]), stems: StemsDoRender(vocal: vocal, loops: tabela),
                                           opcoes: OpcoesDeRender(flags: [LimitesDoPlano.flagDosSons]))
        }
        try await rodar((1...6).map { LoopDoPlano(id: "loop:test/\($0)", volume: 0.5) })
        let ruins: [[LoopDoPlano]] = [
            (1...7).map { LoopDoPlano(id: "loop:test/\($0)", volume: 0.5) },
            [LoopDoPlano(id: "loop:test/1", entra: 3, sai: 2)],
            [LoopDoPlano(id: "loop:test/1", entra: 5)],
            [LoopDoPlano(id: "loop:test/1", sai: 5)],
            [LoopDoPlano(id: "loop:test/1", entra: 1, sai: 2), LoopDoPlano(id: "loop:test/1", entra: 2)],
        ]
        for loops in ruins {
            do {
                try await rodar(loops)
                Issue.record("esperava erro de entrada para \(loops)")
            } catch ErroDoMotor.entrada {}
        }
    }

    @Test("Propriedade 23: sem F-SONS-DO-CATALOGO os bits do render são idênticos mesmo com loops no plano e na tabela")
    func bitsIdenticosSemFlag() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 32)
        let analise = try analiseDuasSecoes(n: 2)
        let vocal = try silencioEstereo(segundos: 8.0)
        let loop = try senoEstereo(segundos: 4.0, freq: 740.0, amp: 0.6)

        await propertyCheck(count: 6, input: Gen.int(in: 0...1), Gen.int(in: 1...3)) { usarHarm, seed in
            do {
                var s1 = SecaoDoPlano(nome: "a", compassos: 2); s1.fonte = "S1"
                let planoLimpo = Plano(bpm: 120, secoes: [s1])
                var s1ComLoop = s1
                s1ComLoop.loops = [LoopDoPlano(id: "loop:test/ignorado-\(seed)", volume: 0.9, papel: usarHarm == 1 ? .harmonico : .percussao)]
                let planoComLoop = Plano(bpm: 120, secoes: [s1ComLoop])

                let base = try await motor.renderizar(
                    analise: analise, plano: planoLimpo,
                    stems: StemsDoRender(vocal: vocal),
                    opcoes: OpcoesDeRender(flags: [])
                )
                let comLoopSemFlag = try await motor.renderizar(
                    analise: analise, plano: planoComLoop,
                    stems: StemsDoRender(vocal: vocal, loops: [
                        LoopDoCatalogoDoRender(id: "loop:test/ignorado-\(seed)", audio: loop, compassos: 2, semitons: 0, ganho: 0.8, papel: usarHarm == 1 ? .harmonico : .percussao)
                    ]),
                    opcoes: OpcoesDeRender(flags: [])
                )
                let a = base.master.copiarCanal(0).map(\.bitPattern)
                let b = comLoopSemFlag.master.copiarCanal(0).map(\.bitPattern)
                #expect(a == b, "bits divergiram sem F-SONS-DO-CATALOGO")
                let aR = base.master.copiarCanal(1).map(\.bitPattern)
                let bR = comLoopSemFlag.master.copiarCanal(1).map(\.bitPattern)
                #expect(aR == bR, "bits do canal R divergiram sem F-SONS-DO-CATALOGO")
            } catch {
                Issue.record("Falha na verificação de paridade de bits: \(error)")
            }
        }
    }
}
