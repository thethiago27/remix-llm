import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Correção: com a F-ESTICAR-OPCOES ou a F-ESTICAR-CONTINUO, a voz que vai à saída é a da segunda passada do esticamento, e ela recebia só o
// ganho único da voz. A F-VOZ-POR-SECAO e a F-SWING-VOCAL sumiam do bus vocal e dos sub-buses espaciais da voz (o Atmos), embora o render.json
// as desse como efetivas. Com cada flag de esticar: a voz com o swing é a voz sem ele passada pela primitiva `swing_vocal`, bit a bit; e a voz
// com os ganhos por seção tem, no miolo de cada seção, a mesma razão contra a voz sem eles que tem no render sem esticar (os ganhos saem da
// passada sem a flag, como o ganho único).

private let esticamentos: [FlagDoMotor.ID] = ["F-ESTICAR-OPCOES", "F-ESTICAR-CONTINUO"]
private let busesDaVoz = ["vocal", "vocal_ambiencia"]
private let buses = todosOsBusesDoRender + ["vocal_seco", "vocal_ambiencia"]
private let taxa = 44100.0

/// `round(compasso · 240 / bpm · taxa)`, meio-para-par, como a grade do motor.
private func amostra(_ compasso: Int, bpm: Double) -> Int { Int((Double(compasso) * 240 / bpm * taxa).rounded(.toNearestOrEven)) }

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID>) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: buses, flags: flags))
}

/// A voz dada passada pela primitiva `swing_vocal`, com a grade do plano e a fração calibrável: os canais da saída.
private func passarPeloSwing(_ voz: AudioNativo, _ plano: Plano) throws -> [[Float]] {
    let params = "{\"bpm\": \(plano.bpm), \"swing\": \(plano.swing), \"compassos\": \(plano.totalCompassos)}"
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, "swing_vocal", params, voz.handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    let n = Int(rm_audio_amostras(audio))
    return (0..<rm_audio_canais(audio)).map { Array(UnsafeBufferPointer(start: rm_audio_canal(audio, $0), count: n)) }
}

/// A razão de mínimos quadrados de `a` contra `b`, em dB, nas amostras [de, ate) dos dois canais.
private func razaoDb(_ a: AudioNativo, _ b: AudioNativo, de: Int, ate: Int) throws -> Double {
    var ab = 0.0, bb = 0.0
    for c in 0..<min(a.canais, b.canais) {
        let x = a.copiarCanal(c), y = b.copiarCanal(c)
        for i in de..<min(ate, x.count, y.count) {
            ab += Double(x[i]) * Double(y[i])
            bb += Double(y[i]) * Double(y[i])
        }
    }
    try #require(bb > 1e-9, "sem voz nas amostras [\(de), \(ate))")
    return 20 * log10(ab / bb)
}

/// Uma seção de build com voz e swing.
private func planoDoSwing() -> Plano {
    var build = SecaoDoPlano(nome: "build", compassos: 4)
    build.fonte = "S4"
    build.vocal = .normal
    build.kick = "x...x...x...x..."
    build.baixo.padrao = "x.x.x.x.x.x.x.x."
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    build.sintes = [saw]
    var plano = Plano(bpm: 120, secoes: [build])
    plano.kit = .house
    plano.swing = 0.5
    return plano
}

/// As três seções de `VozPorSecaoTests`: "rala", "leve" e "cheia", com ganhos por seção bem diferentes do ganho único.
private func planoPorSecao() -> Plano {
    var rala = SecaoDoPlano(nome: "rala", compassos: 4)
    rala.fonte = "S2"
    rala.vocal = .normal
    rala.hat = "..o...o...o...o."
    var leve = SecaoDoPlano(nome: "leve", compassos: 4)
    leve.fonte = "S3"
    leve.vocal = .normal
    leve.kick = "x...x...x...x..."
    leve.baixo.padrao = "x...x...x...x..."
    leve.baixo.timbre = .b808
    var cheia = SecaoDoPlano(nome: "cheia", compassos: 4)
    cheia.fonte = "S4"
    cheia.vocal = .normal
    cheia.kick = "x...x...x...x..."
    cheia.baixo.padrao = "x...x...x...x..."
    cheia.baixo.timbre = .b808
    cheia.harmoniaOriginal = true
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    var pluck = Sinte(instrumento: .pluck)
    pluck.papel = .arpejo
    pluck.padrao = "x.x.x.x.x.x.x.x."
    cheia.sintes = [saw, pluck]
    var chops = Chops(padrao: "..x...x...x...x.")
    chops.graus = [1, 3, 5]
    cheia.chops = chops
    var plano = Plano(bpm: 118, secoes: [rala, leve, cheia])
    plano.kit = .house
    return plano
}

@Suite("As flags da voz com as flags de esticar", .serialized)
struct FlagsDaVozComEsticarTests {
    @Test("F-SWING-VOCAL com cada flag de esticar: a voz e a cauda dela (vocal_ambiencia) com o swing são, bit a bit, as sem o swing passadas pela primitiva swing_vocal")
    func swingComEsticar() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDoSwing()
        for esticar in esticamentos {
            let semSwing = try await renderizar(musica, plano, flags: [esticar])
            let comSwing = try await renderizar(musica, plano, flags: [esticar, "F-SWING-VOCAL"])
            #expect(Set(comSwing.flagsEfetivas) == [esticar, "F-SWING-VOCAL"] && comSwing.avisos.isEmpty,
                    "\(esticar): \(comSwing.flagsEfetivas) \(comSwing.avisos)")
            for bus in busesDaVoz {
                let antes = try #require(semSwing.buses[bus], "\(esticar): sem o bus \(bus)")
                let depois = try #require(comSwing.buses[bus], "\(esticar): com o swing, sem o bus \(bus)")
                let esperado = try passarPeloSwing(antes, plano)
                #expect(esperado.count == depois.canais, "\(esticar) \(bus): canais")
                for c in 0..<min(esperado.count, depois.canais) {
                    #expect(esperado[c] != antes.copiarCanal(c), "\(esticar) \(bus): a primitiva não mudou o canal \(c), o teste não discrimina")
                    #expect(depois.copiarCanal(c) == esperado[c], "\(esticar) \(bus): o canal \(c) não recebeu o swing da voz")
                }
            }
        }
    }

    @Test("F-VOZ-POR-SECAO com cada flag de esticar: no miolo de cada seção, a voz e a cauda dela (vocal_ambiencia) com a flag estão para as sem ela na mesma razão do render sem esticar")
    func vozPorSecaoComEsticar() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoPorSecao()
        let base = try await renderizar(musica, plano, flags: [])
        let basePorSecao = try await renderizar(musica, plano, flags: ["F-VOZ-POR-SECAO"])
        // o miolo de cada seção: do 2º ao 4º compasso, longe das trocas de ganho (no começo de cada trecho de voz, que pode vir antes da seção)
        var miolos: [(nome: String, de: Int, ate: Int)] = []
        var inicio = 0
        for secao in plano.secoes {
            miolos.append((secao.nome, amostra(inicio + 1, bpm: plano.bpm), amostra(inicio + 3, bpm: plano.bpm)))
            inicio += secao.compassos
        }
        var esperado: [String: [String: Double]] = [:]
        for bus in busesDaVoz {
            let com = try #require(basePorSecao.buses[bus], "sem esticar, com a flag, sem o bus \(bus)")
            let sem = try #require(base.buses[bus], "sem esticar, sem o bus \(bus)")
            for m in miolos { esperado[bus, default: [:]][m.nome] = try razaoDb(com, sem, de: m.de, ate: m.ate) }
        }
        let razoes = try #require(esperado["vocal"]).values
        print("F-VOZ-POR-SECAO sem esticar: a voz com a flag contra a sem ela, por seção (dB): \(esperado)")
        #expect((razoes.max() ?? 0) - (razoes.min() ?? 0) >= 1, "os ganhos por seção quase não variam, o teste não discrimina: \(esperado)")
        for esticar in esticamentos {
            let semFlag = try await renderizar(musica, plano, flags: [esticar])
            let comFlag = try await renderizar(musica, plano, flags: [esticar, "F-VOZ-POR-SECAO"])
            #expect(Set(comFlag.flagsEfetivas) == [esticar, "F-VOZ-POR-SECAO"] && comFlag.avisos.isEmpty,
                    "\(esticar): \(comFlag.flagsEfetivas) \(comFlag.avisos)")
            for bus in busesDaVoz {
                let com = try #require(comFlag.buses[bus], "\(esticar): com a flag, sem o bus \(bus)")
                let sem = try #require(semFlag.buses[bus], "\(esticar): sem o bus \(bus)")
                var medido: [String: Double] = [:]
                for m in miolos { medido[m.nome] = try razaoDb(com, sem, de: m.de, ate: m.ate) }
                print("F-VOZ-POR-SECAO com \(esticar), \(bus): \(medido)")
                for m in miolos {
                    let e = try #require(esperado[bus]?[m.nome]), r = try #require(medido[m.nome])
                    #expect(abs(r - e) <= 0.01, "\(esticar) \(bus) \(m.nome): a razão é \(r) dB, e sem esticar é \(e) dB")
                }
            }
        }
    }
}
