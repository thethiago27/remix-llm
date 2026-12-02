import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.4 (Componente 12, Requisitos 36.3 e 49.3): a F-GRAVE-SAT-MULTIBANDA troca, no funk, a saturação da pegada (o Distortion da bateria e
// o do 808, em toda a banda) por uma que só satura acima do crossover de `L-GRAVE-SAT-CROSSOVER-HZ`, em paralelo, com o sub limpo. O sintoma é o
// 3 da triagem: a saturação em cascata no sub, com intermodulação que a triagem não mediu. Que a flag sozinha só muda a bateria, o baixo e o
// master é a Propriedade 28 (`IsolamentoDasFlagsTests`).

private let taxa = 44100.0

/// 2 s estéreo: dois tons no sub (45 e 65 Hz, abaixo do crossover) e um acima dele (400 Hz).
private func sinalDeTeste() -> [[Float]] {
    let canal = (0..<Int(2 * taxa)).map { n -> Float in
        let t = Double(n) / taxa
        return Float(0.4 * sin(2 * .pi * 45 * t) + 0.4 * sin(2 * .pi * 65 * t) + 0.3 * sin(2 * .pi * 400 * t))
    }
    return [canal, canal]
}

/// Roda uma primitiva de diagnóstico com o áudio de entrada e devolve o áudio de saída.
private func processar(_ primitiva: String, _ parametros: String, _ entrada: [[Float]]) throws -> [[Float]] {
    let n = entrada[0].count
    let handle = try #require(rm_audio_criar(Int32(entrada.count), Int64(n), taxa))
    defer { rm_audio_destruir(handle) }
    for c in entrada.indices {
        let destino = try #require(rm_audio_canal_mutavel(handle, Int32(c)))
        entrada[c].withUnsafeBufferPointer { destino.update(from: $0.baseAddress!, count: n) }
    }
    rm_audio_selar(handle)
    var json: OpaquePointer?, audio: OpaquePointer?, erro: OpaquePointer?
    let status = rm_diagnostico(nil, primitiva, parametros, handle, &json, &audio, &erro)
    _ = consumir(json)
    let mensagem = consumir(erro)
    guard status == RM_OK, let audio else { throw ErroDeDiagnostico(status: status, mensagem: mensagem) }
    defer { rm_audio_destruir(audio) }
    let m = Int(rm_audio_amostras(audio))
    return (0..<Int(rm_audio_canais(audio))).map { Array(UnsafeBufferPointer(start: rm_audio_canal(audio, Int32($0)), count: m)) }
}

/// A amplitude do componente de `hz` Hz no trecho de 1 s que começa em 0,5 s (um número inteiro de ciclos: sem vazamento entre os bins).
private func amplitude(_ x: [Float], _ hz: Double) -> Double {
    let inicio = Int(0.5 * taxa), n = Int(taxa)
    var re = 0.0, im = 0.0
    for k in 0..<n {
        let fase = 2 * Double.pi * hz * Double(k) / taxa
        re += Double(x[inicio + k]) * cos(fase)
        im -= Double(x[inicio + k]) * sin(fase)
    }
    return 2 * sqrt(re * re + im * im) / Double(n)
}

private func db(_ x: Double) -> Double { 20 * log10(x + 1e-30) }

/// Os produtos de intermodulação de ordem ímpar dos dois tons do sub que caem abaixo do crossover (o tanh é ímpar: não há os de ordem par).
private let produtosNoSub = [5.0, 25, 85, 105]

@Suite("F-GRAVE-SAT-MULTIBANDA (tarefa 34.4)", .serialized)
struct GraveSatMultibandaTests {
    @Test("a F-GRAVE-SAT-MULTIBANDA está no catálogo do motor: sintoma 3, buses bateria, baixo e master, experimental e sem campo do plano")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GRAVE-SAT-MULTIBANDA" }, "a flag não está no catálogo")
        #expect(flag == FlagDoMotor(id: "F-GRAVE-SAT-MULTIBANDA", sintomas: [3], busesAlterados: ["bateria", "baixo", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != flag.id })
    }

    @Test("intermodulação com sinais de teste no grave: a saturação da flag deixa os tons do sub limpos e sem produtos abaixo do crossover, e segue saturando acima dele")
    func intermodulacao() throws {
        let entrada = sinalDeTeste()
        let deSempre = try processar("efeito_distortion", #"{"drive_db": 6}"#, entrada)[0]
        let daFlag = try processar("grave_sat_multibanda", #"{"drive_db": 6}"#, entrada)[0]
        let x = entrada[0]
        func relatorio(_ y: [Float]) -> (ganho45: Double, ganho65: Double, imd: Double, harmonico: Double) {
            let imd = produtosNoSub.map { db(amplitude(y, $0)) - db(amplitude(y, 45)) }.max() ?? 0
            return (db(amplitude(y, 45)) - db(amplitude(x, 45)), db(amplitude(y, 65)) - db(amplitude(x, 65)), imd,
                    db(amplitude(y, 1200)) - db(amplitude(y, 400)))
        }
        let antes = relatorio(deSempre), depois = relatorio(daFlag)
        print("F-GRAVE-SAT-MULTIBANDA, drive 6 dB: ganho dos tons de 45 e 65 Hz \(antes.ganho45) e \(antes.ganho65) dB sem a flag, \(depois.ganho45) e \(depois.ganho65) dB com ela; maior produto no sub \(antes.imd) e \(depois.imd) dB do tom de 45 Hz; 3º harmônico do tom de 400 Hz \(antes.harmonico) e \(depois.harmonico) dB")
        // o sub limpo: os tons abaixo do crossover saem com o ganho do drive (6 dB), sem a compressão da saturação
        #expect(abs(depois.ganho45 - 6) <= 0.5 && abs(depois.ganho65 - 6) <= 0.5, "\(depois)")
        #expect(antes.ganho45 < 4, "sem a flag os tons do sub deviam sair comprimidos: \(antes)")
        // a intermodulação no sub some: pelo menos 50 dB abaixo do tom e 20 dB abaixo da saturação de sempre
        #expect(depois.imd <= -50 && depois.imd <= antes.imd - 20, "\(antes.imd) contra \(depois.imd)")
        // acima do crossover a saturação continua: o 3º harmônico do tom de 400 Hz aparece com a flag
        #expect(depois.harmonico >= -45, "\(depois.harmonico)")
    }

    @Test("no funk, a flag muda a bateria e o baixo e mantém a energia de cada um; no house, o render é o sem flags, bit a bit; com a F-GRAVE-DUCK, as duas valem")
    func renderNoFunkENoHouse() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        func plano(_ kit: Kit) -> Plano {
            var secao = SecaoDoPlano(nome: "drop", compassos: 4)
            secao.kick = "x...x...x...x..."
            secao.clap = "....x.......x..."
            secao.hat = "..x...x...x...x."
            secao.baixo.padrao = "x..x..x...x..x.."
            secao.baixo.timbre = .b808
            var p = Plano(bpm: 130, secoes: [secao])
            p.kit = kit
            return p
        }
        func renderizar(_ p: Plano, _ flags: Set<FlagDoMotor.ID>) async throws -> ResultadoDoRender {
            try await musica.motor.renderizar(analise: musica.analise, plano: p, stems: musica.stems, opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flags))
        }
        func energia(_ audio: AudioNativo?) -> Double {
            guard let audio else { return 0 }
            return (0..<audio.canais).reduce(0) { soma, c in soma + audio.comCanal(c) { $0.reduce(0) { $0 + Double($1) * Double($1) } } }
        }
        let semFlag = try await renderizar(plano(.funk), [])
        let comFlag = try await renderizar(plano(.funk), ["F-GRAVE-SAT-MULTIBANDA"])
        #expect(comFlag.flagsEfetivas == ["F-GRAVE-SAT-MULTIBANDA"])
        let antes = ImpressaoDoRender(semFlag), depois = ImpressaoDoRender(comFlag)
        for bus in ["bateria", "baixo"] {
            #expect(depois.audio[bus] != antes.audio[bus], "a flag não mudou o bus \(bus) no funk")
            let razao = energia(comFlag.buses[bus]) / energia(semFlag.buses[bus])
            #expect(abs(razao - 1) <= 1e-4, "\(bus): a energia mudou \(razao)")
        }
        #expect(depois.audio["master"] != antes.audio["master"])

        let house = ImpressaoDoRender(try await renderizar(plano(.house), []))
        let houseComFlag = ImpressaoDoRender(try await renderizar(plano(.house), ["F-GRAVE-SAT-MULTIBANDA"]))
        #expect(houseComFlag.audio == house.audio, "no house a flag mudou \(house.audio.keys.filter { houseComFlag.audio[$0] != house.audio[$0] }.sorted())")

        let juntas = try await renderizar(plano(.funk), ["F-GRAVE-SAT-MULTIBANDA", "F-GRAVE-DUCK"])
        #expect(juntas.flagsEfetivas == ["F-GRAVE-DUCK", "F-GRAVE-SAT-MULTIBANDA"])
        let soDuck = ImpressaoDoRender(try await renderizar(plano(.funk), ["F-GRAVE-DUCK"]))
        let ambas = ImpressaoDoRender(juntas)
        #expect(ambas.audio["bateria"] == depois.audio["bateria"], "com as duas, a bateria devia ser a da saturação")
        #expect(ambas.audio["baixo"] != depois.audio["baixo"] && ambas.audio["baixo"] != soDuck.audio["baixo"], "com as duas, o baixo devia ter as duas")
    }
}
