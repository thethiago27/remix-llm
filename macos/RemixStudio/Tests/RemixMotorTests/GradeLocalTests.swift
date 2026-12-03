import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.9 (Componente 12, Requisitos 36.6, 49.3 e 49.4): a F-GRADE-LOCAL põe a fase da grade da análise por bloco de 8 compassos, a partir
// dos detalhes: num bloco travado (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`), o atraso medido; onde a trava cai, o da reta dos
// atrasos dos blocos travados. O sintoma é o 1 da triagem (vocal fora do tempo): a grade deriva cerca de 18 ms em "Hot & Sexy" e perde a trava
// nos compassos 80–97, onde está S6, a fonte do drop_3. `alteraAnalise` é verdadeiro, então a flag fica fora da Propriedade 28; sem os
// detalhes, ela é desligada com o aviso.

private let flag: Set<FlagDoMotor.ID> = ["F-GRADE-LOCAL"]

/// A primitiva `grade_local`: a análise e os detalhes entram, e saem os inícios dos compassos refinados e a fase de cada bloco.
private func gradeLocal(_ analise: Analise, _ detalhes: DetalhesDaAnalise) throws -> (inicios: [Double], fases: [[String: Any]]) {
    let parametros = EscritorJSON.escrever(.objeto(ObjetoJSON([("analise", analise.paraDict()), ("detalhes", .objeto(detalhes.objeto))])), indentacao: nil)
    let saida = try diagnosticar("grade_local", parametros)
    return (valores(saida, "inicios_compasso"), try #require(saida["fases"] as? [[String: Any]]))
}

/// Uma análise de `n` compassos de 2 s que começa em 0,5 s.
private func analise(compassos n: Int) throws -> Analise {
    try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...n).map { .real(0.5 + Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(1 + Double(n) * 2), "notas_baixo": .lista((0..<n).map { _ in 0 }), "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
}

/// Uma seção que usa a grade da fonte: voz, bateria original, harmonia original e chops.
private func planoDaFonte() -> Plano {
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.fonte = "S4"
    drop.vocal = .normal
    drop.bateriaOriginal = true
    drop.harmoniaOriginal = true
    drop.kick = "x...x...x...x..."
    drop.baixo.padrao = "x.x.x.x.x.x.x.x."
    var chops = Chops(padrao: "x...x...x...x...")
    chops.graus = [1, 3, 5]
    drop.chops = chops
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    drop.sintes = [saw]
    return Plano(bpm: 120, secoes: [drop])
}

@Suite("F-GRADE-LOCAL (tarefa 36.9)", .serialized)
struct GradeLocalTests {
    @Test("a F-GRADE-LOCAL está no catálogo do motor: sintoma 1, altera a análise, buses da grade da fonte e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GRADE-LOCAL" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-GRADE-LOCAL", sintomas: [1], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"],
                                       alteraAnalise: true))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a fase por bloco: o bloco travado anda o atraso medido, o bloco sem trava anda o da reta dos travados (não o medido nele), e cada início de compasso anda a fase do bloco dele")
    func fasePorBloco() throws {
        let a = try analise(compassos: 24)
        var d = DetalhesDeTeste()
        d.bloco = { primeiro in primeiro == 0 ? (8.0, -6.0) : (primeiro == 8 ? (1.2, 30.0) : (6.0, 4.0)) }
        let (inicios, fases) = try gradeLocal(a, try d.detalhes(para: a))
        // a reta pelos blocos travados: (3,5; -6) e (19,5; 4), 0,625 ms por compasso; no meio do bloco sem trava (11,5), -1 ms
        let esperadas: [(Double, String)] = [(-6, "medida"), (-1, "reta"), (4, "medida")]
        #expect(fases.count == 3)
        for (fase, (atraso, origem)) in zip(fases, esperadas) {
            #expect(abs(numero(fase["atraso_ms"] as Any) - atraso) < 1e-9 && fase["origem"] as? String == origem, "\(fase)")
        }
        #expect(inicios.count == 25)
        for k in 0...24 {
            let fase = esperadas[min(k, 23) / 8].0
            #expect(abs(inicios[k] - (a.iniciosCompasso[k] + fase / 1000)) < 1e-12, "compasso \(k): \(inicios[k])")
        }
    }

    @Test("sem bloco travado a grade fica, com um só travado todos andam o atraso dele, e blocos que não cobrem a análise são erro de entrada")
    func casosDeBorda() throws {
        let a = try analise(compassos: 16)
        var semTrava = DetalhesDeTeste()
        semTrava.bloco = { _ in (1.1, 25.0) }
        let (inicios, fases) = try gradeLocal(a, try semTrava.detalhes(para: a))
        #expect(inicios == a.iniciosCompasso && fases.allSatisfy { $0["origem"] as? String == "sem trava" }, "\(fases)")
        var umTravado = DetalhesDeTeste()
        umTravado.bloco = { primeiro in primeiro == 0 ? (1.1, 25.0) : (5.0, 7.0) }
        let (todos, _) = try gradeLocal(a, try umTravado.detalhes(para: a))
        #expect(zip(todos, a.iniciosCompasso).allSatisfy { abs($0 - $1 - 0.007) < 1e-12 }, "\(todos)")
        let outra = try analise(compassos: 24)
        #expect(throws: ErroDeDiagnostico.self) { _ = try gradeLocal(outra, try umTravado.detalhes(para: a)) }
    }

    @Test("no render: com a flag e os detalhes, a voz, a bateria, a harmonia e os chops mudam e o baixo não; sem os detalhes, a flag fica de fora com o aviso; o render com a flag não suja o cache de compassos dos renders sem ela")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        var d = DetalhesDeTeste()
        d.bloco = { _ in (8.0, 20.0) }  // a grade toda 20 ms adiantada
        let detalhes = try d.detalhes(para: musica.analise)
        let plano = planoDaFonte()
        let semFlag = try await musica.impressao(plano)
        let comFlag = try await musica.impressao(plano, flags: flag, detalhes: detalhes)
        #expect(comFlag.flagsEfetivas == ["F-GRADE-LOCAL"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        for bus in ["vocal", "bateria", "harmonia", "chops", "master"] {
            #expect(semFlag.audio[bus] != nil && semFlag.audio[bus] != comFlag.audio[bus], "a flag não mudou o bus \(bus)")
        }
        #expect(semFlag.audio["baixo"] == comFlag.audio["baixo"], "o baixo não usa a grade da fonte e mudou")
        #expect(try await musica.impressao(plano, flags: flag, detalhes: detalhes).audio == comFlag.audio, "o render com a flag não é determinístico")
        #expect(try await musica.impressao(plano).audio == semFlag.audio, "o render com a flag sujou o cache dos renders sem ela")
        let semDetalhes = try await musica.impressao(plano, flags: flag)
        #expect(semDetalhes.flagsEfetivas.isEmpty && semDetalhes.avisos == ["Flag F-GRADE-LOCAL ignorada: a análise não tem os detalhes."], "\(semDetalhes.avisos)")
        #expect(semDetalhes.audio == semFlag.audio, "a flag desligada mudou o áudio")
    }
}

@Suite("F-GRADE-LOCAL nos compassos 80–97 de Hot & Sexy (tarefa 36.9)", .serialized,
       .enabled(if: MetricasDaTriagem.disponivel && FileManager.default.fileExists(atPath: Referencias.local("qualidade/linha-de-base-v1-2026-11-30/hot-sexy/detalhes.json").path)))
struct GradeLocalHotSexyTests {
    @Test("Hot & Sexy: onde a trava cai (compassos 80–97), a grade anda a fase da reta dos blocos travados; nos travados, o atraso medido, e medida de novo na grade refinada a bateria fica a até 1 ms dela")
    func compassos80a97() async throws {
        let motor = MotorNativo(threads: 4, cacheDeCompassosMB: 64)
        let job = try #require(MetricasDaTriagem.jobs.first { $0.chave == "hot-sexy" })
        let analise = try job.analise()
        let url = try EntradasDaTriagem.conferido("hot-sexy/detalhes.json", raiz: Referencias.local("qualidade/linha-de-base-v1-2026-11-30"))
        let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: url, encoding: .utf8))
        #expect(detalhes.baixo.map(\.analise) == analise.notasBaixo, "os detalhes da linha de base não são da análise da triagem")
        let (inicios, fases) = try gradeLocal(analise, detalhes)

        // a reta dos blocos travados, calculada aqui à parte
        let travados = detalhes.blocos.filter { $0.contraste >= 2 }
        let xs = travados.map { Double($0.compassos.lowerBound + $0.compassos.upperBound) / 2 }, ys = travados.map(\.atrasoMs)
        let n = Double(travados.count), sx = xs.reduce(0, +), sy = ys.reduce(0, +)
        let sxx = xs.map { $0 * $0 }.reduce(0, +), sxy = zip(xs, ys).map { $0 * $1 }.reduce(0, +)
        let b = (n * sxy - sx * sy) / (n * sxx - sx * sx), a = (sy - b * sx) / n
        for (bloco, fase) in zip(detalhes.blocos, fases) {
            let atraso = numero(fase["atraso_ms"] as Any)
            print("GRADE-LOCAL Hot & Sexy \(bloco.compassos): contraste \(bloco.contraste), atraso medido \(bloco.atrasoMs) ms; fase \(atraso) ms (\(fase["origem"] as? String ?? "?"))")
            if bloco.contraste >= 2 {
                #expect(fase["origem"] as? String == "medida" && atraso == bloco.atrasoMs, "\(bloco.compassos): \(fase)")
            } else {
                #expect(fase["origem"] as? String == "reta" && abs(atraso - (a + b * Double(bloco.compassos.lowerBound + bloco.compassos.upperBound) / 2)) < 1e-9,
                        "\(bloco.compassos): \(fase)")
            }
        }
        let perdeATrava = detalhes.blocos.filter { $0.contraste < 2 }.map(\.compassos)
        #expect(perdeATrava == [80...87, 88...95, 96...97], "blocos sem trava: \(perdeATrava)")
        for k in 80...97 {
            let andou = (inicios[k] - analise.iniciosCompasso[k]) * 1000
            #expect(andou > 10 && andou < 20, "compasso \(k): a grade andou \(andou) ms")
        }

        // a bateria medida de novo na grade refinada: o atraso dos blocos travados cai para perto de zero
        let bateria = try await motor.decodificar(try job.pastaDosStems.appendingPathComponent("drums.wav"))
        var refinada = analise
        refinada.iniciosCompasso = inicios
        let depois = try await motor.detalharAnalise(EntradaDaAnalise(mix: bateria, bateria: bateria), analise: refinada)
        #expect(depois.blocos.count == detalhes.blocos.count)
        for (antes, novo) in zip(detalhes.blocos, depois.blocos) {
            print("GRADE-LOCAL Hot & Sexy \(antes.compassos): atraso \(antes.atrasoMs) → \(novo.atrasoMs) ms, contraste \(antes.contraste) → \(novo.contraste)")
            if antes.contraste >= 2 { #expect(abs(novo.atrasoMs) <= 1, "\(antes.compassos): atraso \(novo.atrasoMs) ms na grade refinada") }
        }
    }
}
