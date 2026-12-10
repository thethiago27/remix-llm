import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Frente 3C: `F-BATERIA-PECAS` (ABI 7) — seleção de peças isoladas da bateria original (`kick`, `snare`, `toms`, `cymbals`) via DrumSep.

private func tomEstereo(freqHz: Double, amostras: Int, taxa: Double = 44100.0, amp: Float = 0.25) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: amostras, taxa: taxa) { _, buf in
        for i in 0..<amostras {
            buf[i] = amp * Float(sin(2.0 * .pi * freqHz * Double(i) / taxa))
        }
    }
}

/// Energia espectral (DFT pontual normalizada) em uma frequência alvo.
private func energiaEm(_ amostras: [Float], freqHz: Double, taxa: Double = 44100.0) -> Double {
    guard !amostras.isEmpty else { return 0 }
    var re = 0.0, im = 0.0
    let w = 2.0 * .pi * freqHz / taxa
    for i in 0..<amostras.count {
        let x = Double(amostras[i])
        re += x * cos(w * Double(i))
        im -= x * sin(w * Double(i))
    }
    let n = Double(amostras.count)
    return (re * re + im * im) / (n * n)
}

@Suite("F-BATERIA-PECAS (sub-stems isolados da bateria, ABI 7)")
struct BateriaPecasTests {
    @Test("a flag F-BATERIA-PECAS está no catálogo (sintomas [3, 5], buses bateria e master, campo bateria_pecas) e a ABI subiu para 7")
    func catalogoEABI() throws {
        #expect(rm_versao_abi() == 7)
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BATERIA-PECAS" })
        #expect(flag == FlagDoMotor(id: "F-BATERIA-PECAS", sintomas: [3, 5], busesAlterados: ["bateria", "master"]))
    }

    @Test("bateria_pecas: [\"cymbals\"] inclui exclusivamente energia de 8 kHz (zero vazamento de 60 Hz) e prevalece sem dobrar drums.wav")
    func isolamentoEspectralDasPecas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let n = musica.stems.vocal.amostras
        let pecaKick = try tomEstereo(freqHz: 60.0, amostras: n)
        let pecaSnare = try tomEstereo(freqHz: 400.0, amostras: n)
        let pecaToms = try tomEstereo(freqHz: 180.0, amostras: n)
        let pecaCymbals = try tomEstereo(freqHz: 8000.0, amostras: n)

        // drums.wav cheio com 60 Hz forte para provar que `bateria_pecas` não dobra `drums.wav`
        let stemsComPecas = StemsDoRender(
            vocal: musica.stems.vocal,
            bateria: pecaKick,
            harmonia: musica.stems.harmonia,
            samples: musica.stems.samples,
            bateriaPecas: [pecaKick, pecaSnare, pecaToms, pecaCymbals]
        )

        let fonte = try #require(musica.analise.secoes.first?.id)
        let planoBase = try Plano(json: [
            "bpm": .real(musica.analise.bpm),
            "kit": "house",
            "secoes": [[
                "nome": "drop_cymbals",
                "compassos": 2,
                "fonte": .texto(fonte),
                "vocal": "nenhum",
                "bateria_original": false,
                "harmonia_original": false,
                "kick": "",
                "clap": "",
                "hat": "",
                "perc": "",
                "baixo": ["padrao": "", "graus": [1]],
                "sintes": [],
                "fx": [],
                "bateria_pecas": ["cymbals"],
            ]],
        ])

        let resCymbals = try await musica.motor.renderizar(
            analise: musica.analise,
            plano: planoBase,
            stems: stemsComPecas,
            opcoes: OpcoesDeRender(buses: ["bateria"], flags: ["F-BATERIA-PECAS"])
        )
        #expect(resCymbals.flagsEfetivas == ["F-BATERIA-PECAS"])
        #expect(resCymbals.avisos.isEmpty)
        let busBat = try #require(resCymbals.buses["bateria"])
        let canal0 = busBat.copiarCanal(0)
        let e60 = energiaEm(canal0, freqHz: 60.0)
        let e400 = energiaEm(canal0, freqHz: 400.0)
        let e8k = energiaEm(canal0, freqHz: 8000.0)
        #expect(e8k > 1e-4, "energia de cymbals em 8 kHz muito baixa: \(e8k)")
        #expect(e8k / max(e60, 1e-12) > 100.0, "vazamento de 60 Hz no sub: e60=\(e60), e8k=\(e8k)")
        #expect(e8k / max(e400, 1e-12) > 100.0, "vazamento de 400 Hz: e400=\(e400), e8k=\(e8k)")

        // Mesmo com bateria_original: true, bateria_pecas: ["snare", "cymbals"] prevalece sem somar o kick de 60 Hz de drums.wav
        let planoPrevalece = try Plano(json: [
            "bpm": .real(musica.analise.bpm),
            "kit": "house",
            "secoes": [[
                "nome": "drop_snare_cymbals",
                "compassos": 2,
                "fonte": .texto(fonte),
                "vocal": "nenhum",
                "bateria_original": true,
                "harmonia_original": false,
                "kick": "",
                "clap": "",
                "hat": "",
                "perc": "",
                "baixo": ["padrao": "", "graus": [1]],
                "sintes": [],
                "fx": [],
                "bateria_pecas": ["snare", "cymbals"],
            ]],
        ])
        let resPrev = try await musica.motor.renderizar(
            analise: musica.analise,
            plano: planoPrevalece,
            stems: stemsComPecas,
            opcoes: OpcoesDeRender(buses: ["bateria"], flags: ["F-BATERIA-PECAS"])
        )
        let prevCanal = try #require(resPrev.buses["bateria"]).copiarCanal(0)
        let p60 = energiaEm(prevCanal, freqHz: 60.0)
        let p400 = energiaEm(prevCanal, freqHz: 400.0)
        let p8k = energiaEm(prevCanal, freqHz: 8000.0)
        #expect(p400 > 1e-4 && p8k > 1e-4, "faltou snare ou cymbals: p400=\(p400) p8k=\(p8k)")
        #expect(min(p400, p8k) / max(p60, 1e-12) > 100.0, "bateria_original dobrou o kick de 60 Hz: p60=\(p60)")
    }

    @Test("degradação limpa sem sub-stems, render bit-a-bit idêntico sem a flag, e isolamento dos demais buses (Propriedade 28)")
    func degradacaoEPropriedade28() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        var baseJSON = try ResumoDoRenderDePython("completo_house").plano
        let planoSemCampo = try Plano(json: baseJSON)
        // Injeta bateria_pecas na segunda seção do plano house
        if case .objeto(var o) = baseJSON, case .lista(var secoes)? = o["secoes"], secoes.count > 1,
           case .objeto(var s1) = secoes[1] {
            s1["bateria_pecas"] = .lista([.texto("snare"), .texto("cymbals")])
            secoes[1] = .objeto(s1)
            o["secoes"] = .lista(secoes)
            baseJSON = .objeto(o)
        }
        let planoComCampo = try Plano(json: baseJSON)

        let todosBuses = ["bateria", "baixo", "harmonia", "chops", "sintes", "vocal", "fx"]
        // 1. Sem a flag: render bit-a-bit idêntico ao plano sem campo + aviso de campo ignorado
        let semFlag = try await musica.motor.renderizar(
            analise: musica.analise, plano: planoSemCampo, stems: musica.stems,
            opcoes: OpcoesDeRender(buses: todosBuses)
        )
        let campoSemFlag = try await musica.motor.renderizar(
            analise: musica.analise, plano: planoComCampo, stems: musica.stems,
            opcoes: OpcoesDeRender(buses: todosBuses)
        )
        #expect(campoSemFlag.master.copiarCanal(0).map(\.bitPattern) == semFlag.master.copiarCanal(0).map(\.bitPattern))
        #expect(campoSemFlag.avisos.contains { $0.contains("F-BATERIA-PECAS") && $0.contains("bateria_pecas") }, "\(campoSemFlag.avisos)")

        // 2. Com a flag mas sem sub-stems entregues: degrada com aviso
        let semSubStems = try await musica.motor.renderizar(
            analise: musica.analise, plano: planoComCampo, stems: musica.stems,
            opcoes: OpcoesDeRender(buses: todosBuses, flags: ["F-BATERIA-PECAS"])
        )
        #expect(semSubStems.flagsEfetivas.isEmpty)
        #expect(semSubStems.avisos.contains("Flag F-BATERIA-PECAS ignorada: sub-stems da bateria (Drum Splitter) não instalados."), "\(semSubStems.avisos)")

        // 3. Com sub-stems e a flag: só bateria e master mudam; demais buses ficam bit-a-bit idênticos
        let n = musica.stems.vocal.amostras
        let stemsComPecas = StemsDoRender(
            vocal: musica.stems.vocal,
            bateria: musica.stems.bateria,
            harmonia: musica.stems.harmonia,
            samples: musica.stems.samples,
            bateriaPecas: [
                try tomEstereo(freqHz: 60.0, amostras: n),
                try tomEstereo(freqHz: 400.0, amostras: n),
                try tomEstereo(freqHz: 180.0, amostras: n),
                try tomEstereo(freqHz: 8000.0, amostras: n),
            ]
        )
        let comFlag = try await musica.motor.renderizar(
            analise: musica.analise, plano: planoComCampo, stems: stemsComPecas,
            opcoes: OpcoesDeRender(buses: todosBuses, flags: ["F-BATERIA-PECAS"])
        )
        #expect(comFlag.flagsEfetivas == ["F-BATERIA-PECAS"])
        #expect(comFlag.buses["bateria"]?.copiarCanal(0) != semFlag.buses["bateria"]?.copiarCanal(0))
        #expect(comFlag.master.copiarCanal(0) != semFlag.master.copiarCanal(0))
        for bus in ["baixo", "harmonia", "chops", "sintes", "vocal", "fx"] {
            #expect(comFlag.buses[bus]?.copiarCanal(0).map(\.bitPattern) == semFlag.buses[bus]?.copiarCanal(0).map(\.bitPattern),
                    "bus \(bus) mudou fora da declaração da F-BATERIA-PECAS")
        }
    }
}
