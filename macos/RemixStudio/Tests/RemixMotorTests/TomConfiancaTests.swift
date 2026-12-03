import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.13 (Componente 12, Requisitos 36.3 e 49.3): com a F-TOM-CONFIANCA e a margem do tom dos detalhes abaixo de `L-TOM-MARGEM`, os graus
// do baixo, dos sintes e dos chops usam as classes presentes na voz e na harmonia: um grau fora delas vira o mesmo grau do candidato rival, a
// um semitom, quando ele está entre as presentes. O sintoma é o 2 da triagem (choque harmônico): "Guess" empata Dó maior e Dó menor (margem de
// 0,006), com Dó# e Si fortes na harmonia, e o plano pôs Dó menor. Buses `chops`, `sintes`, `baixo`, MIDI e master, com o mesmo contrato de
// MIDI da 36.11 (ABI 6). Que a flag sozinha não muda os outros buses é a Propriedade 28 (`IsolamentoDasFlagsTests`); aqui também se confere.

private let flag: Set<FlagDoMotor.ID> = ["F-TOM-CONFIANCA"]

/// Os detalhes de "Guess" na linha de base: Dó maior 0,607 contra Dó menor 0,601, Dó, Dó# e Si fortes na harmonia, Sol, Sol# e Fá# na voz.
private func detalhesDeGuess(_ analise: Analise, margem: Double = 0.0058) throws -> DetalhesDaAnalise {
    var d = DetalhesDeTeste()
    d.margem = margem
    d.candidatos = [(0, "maior", 0.607), (0, "menor", 0.601), (9, "menor", 0.287)]
    d.fortesDaHarmonia = [0, 1, 11]
    d.fortesDaVoz = [7, 8, 6]
    return try d.detalhes(para: analise)
}

/// Uma análise de 4 compassos de 2 s em Dó maior e um plano com o tom dado: chops nos graus 1 a 8, uma melodia nos graus 1 a 7 e um 808 no
/// grau 7, sem seguir o original.
private func analiseEPlano(tom modo: Modo) throws -> (Analise, Plano) {
    let analise = try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": [0.0, 2.0, 4.0, 6.0, 8.0],
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 0.5]],
        "duracao": 8.0, "notas_baixo": [0, 0, 0, 0], "acordes": [[0, "maior"], [0, "maior"], [0, "maior"], [0, "maior"]],
    ])
    var secao = SecaoDoPlano(nome: "drop", compassos: 1)
    secao.fonte = "S1"
    secao.baixo.padrao = "x..............."
    secao.baixo.timbre = .b808
    secao.baixo.graus = [7]
    var chops = Chops(padrao: "x.x.x.x.x.x.x.x.")
    chops.graus = [1, 2, 3, 4, 5, 6, 7, 8]
    secao.chops = chops
    var melodia = Sinte(instrumento: .pluck)
    melodia.papel = .melodia
    melodia.padrao = "x.x.x.x.x.x.x..."
    melodia.graus = [1, 2, 3, 4, 5, 6, 7]
    secao.sintes = [melodia]
    var plano = Plano(bpm: 120, secoes: [secao])
    plano.tom = Tonalidade(tonica: 0, modo: modo)
    return (analise, plano)
}

private func midi(_ motor: MotorNativo, _ analise: Analise, _ plano: Plano, flags: Set<FlagDoMotor.ID> = [], detalhes: DetalhesDaAnalise? = nil) async throws -> Data {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("tom-confianca-\(UUID().uuidString)/arranjo.mid")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try await motor.exportarMIDI(analise: analise, plano: plano, destino: url, flags: flags, detalhes: detalhes)
    return try Data(contentsOf: url)
}

/// Uma seção com voz, harmonia original, chops, acordes e melodia pelos graus e um 808 pelos graus: os graus 3, 6 e 7 de Dó maior aparecem.
private func planoDosGraus(kit: Kit) -> Plano {
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.fonte = "S4"
    drop.vocal = .normal
    drop.kick = "x...x...x...x..."
    drop.baixo.padrao = "x.x.x.x.x.x.x.x."
    drop.baixo.timbre = .b808
    drop.baixo.graus = [1, 3, 6, 7]
    drop.harmoniaOriginal = true
    var acordes = Sinte(instrumento: .supersaw)
    acordes.padrao = "x...x...x...x..."
    acordes.seguirOriginal = false
    acordes.graus = [1, 6, 3, 7]
    var melodia = Sinte(instrumento: .pluck)
    melodia.papel = .melodia
    melodia.padrao = "x.x.x.x.x.x.x.x."
    melodia.graus = [3, 6, 7, 5]
    drop.sintes = [acordes, melodia]
    var chops = Chops(padrao: "x...x...x...x...")
    chops.graus = [1, 3, 6, 7]
    drop.chops = chops
    var plano = Plano(bpm: 120, secoes: [drop])
    plano.kit = kit
    return plano
}

@Suite("F-TOM-CONFIANCA (tarefa 36.13)", .serialized)
struct TomConfiancaTests {
    @Test("a F-TOM-CONFIANCA está no catálogo do motor: sintoma 2, buses chops, sintes, baixo, MIDI e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-TOM-CONFIANCA" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-TOM-CONFIANCA", sintomas: [2], busesAlterados: ["chops", "sintes", "baixo", "midi", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("o tom empatado de Guess no MIDI: em Dó menor, o grau 7 (Si bemol, fora das classes presentes) vira o Si de Dó maior nos chops, na melodia e no baixo; em Dó maior, o grau 6 (Lá) vira Lá bemol; o resto fica")
    func tomEmpatadoNoMIDI() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        for (modo, esperada) in [(Modo.menor, [0, 2, 3, 5, 7, 8, 11]), (.maior, [0, 2, 4, 5, 7, 8, 11])] {
            let (analise, plano) = try analiseEPlano(tom: modo)
            let detalhes = try detalhesDeGuess(analise)
            let sem = try await midi(motor, analise, plano)
            let com = try await midi(motor, analise, plano, flags: flag, detalhes: detalhes)
            let escala = modo == .maior ? [0, 2, 4, 5, 7, 9, 11] : [0, 2, 3, 5, 7, 8, 10]
            #expect(notasDaFaixa(sem, "Vocal Chops").map(\.nota) == (escala + [12]).map { 60 + $0 }, "\(modo), sem a flag: chops")
            #expect(notasDaFaixa(com, "Vocal Chops").map(\.nota) == (esperada + [12]).map { 60 + $0 }, "\(modo), com a flag: chops")
            #expect(notasDaFaixa(sem, "Pluck").map(\.nota) == escala.map { 60 + $0 }, "\(modo), sem a flag: melodia")
            #expect(notasDaFaixa(com, "Pluck").map(\.nota) == esperada.map { 60 + $0 }, "\(modo), com a flag: melodia")
            // o 808 no grau 7: entre Mi1 e Ré#2
            let baixo = { (classe: Int) in 28 + ((classe - 4) % 12 + 12) % 12 }
            #expect(notasDaFaixa(sem, "Baixo").map(\.nota) == [baixo(escala[6])] && notasDaFaixa(com, "Baixo").map(\.nota) == [baixo(esperada[6])],
                    "\(modo): baixo \(notasDaFaixa(sem, "Baixo").map(\.nota)) e \(notasDaFaixa(com, "Baixo").map(\.nota))")
        }
    }

    @Test("com a margem do tom acima de L-TOM-MARGEM, ou sem os detalhes, a flag não muda o MIDI")
    func margemLargaNaoMuda() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlano(tom: .menor)
        let base = try await midi(motor, analise, plano)
        #expect(try await midi(motor, analise, plano, flags: flag, detalhes: try detalhesDeGuess(analise, margem: 0.1)) == base, "margem 0,1")
        #expect(try await midi(motor, analise, plano, flags: flag) == base, "sem os detalhes")
    }

    @Test("no render: com a flag e o tom sem margem, os chops, os sintes, o baixo e o master mudam, e a bateria, a harmonia, a voz e o fx ficam iguais (os ganhos saem da programação sem a flag); sem os detalhes, a flag fica de fora com o aviso")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
        for kit in [Kit.house, .funk] {
            let plano = planoDosGraus(kit: kit)
            let semFlag = try await musica.impressao(plano)
            let comFlag = try await musica.impressao(plano, flags: flag, detalhes: detalhes)
            #expect(comFlag.flagsEfetivas == ["F-TOM-CONFIANCA"] && comFlag.avisos.isEmpty, "\(kit): \(comFlag.flagsEfetivas) \(comFlag.avisos)")
            for bus in ["chops", "sintes", "baixo", "master"] {
                #expect(semFlag.audio[bus] != nil && semFlag.audio[bus] != comFlag.audio[bus], "\(kit): a flag não mudou o bus \(bus)")
            }
            for bus in ["bateria", "harmonia", "vocal", "fx"] where semFlag.audio[bus] != nil {
                #expect(semFlag.audio[bus] == comFlag.audio[bus], "\(kit): a flag mudou o bus \(bus), que ela não declara")
            }
            let semDetalhes = try await musica.impressao(plano, flags: flag)
            #expect(semDetalhes.flagsEfetivas.isEmpty && semDetalhes.avisos == ["Flag F-TOM-CONFIANCA ignorada: a análise não tem os detalhes."],
                    "\(kit): \(semDetalhes.avisos)")
            #expect(semDetalhes.audio == semFlag.audio, "\(kit): a flag desligada mudou o áudio")
        }
    }

    @Test("as duas flags harmônicas juntas: o baixo segue as duas, e os buses que nenhuma das duas declara ficam iguais")
    func comOBaixoRobusto() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
        var plano = planoDosGraus(kit: .house)
        plano.secoes[0].baixo.seguirOriginal = true
        let semFlag = try await musica.impressao(plano)
        let juntas = try await musica.impressao(plano, flags: flag.union(["F-BAIXO-ROBUSTO"]), detalhes: detalhes)
        #expect(juntas.flagsEfetivas == ["F-BAIXO-ROBUSTO", "F-TOM-CONFIANCA"], "\(juntas.flagsEfetivas)")
        for bus in ["bateria", "harmonia", "vocal", "fx"] where semFlag.audio[bus] != nil {
            #expect(semFlag.audio[bus] == juntas.audio[bus], "as duas mudaram o bus \(bus)")
        }
        #expect(semFlag.audio["baixo"] != juntas.audio["baixo"])
    }
}

@Suite("F-TOM-CONFIANCA no tom empatado de Guess (tarefa 36.13)", .serialized,
       .enabled(if: MetricasDaTriagem.disponivel && FileManager.default.fileExists(atPath: Referencias.local("qualidade/linha-de-base-v1-2026-11-30/guess/detalhes.json").path)))
struct TomConfiancaGuessTests {
    @Test("no plano de Guess (Dó menor, margem de 0,006): os chops no grau 7 tocam Si em vez de Si bemol, e as outras notas do MIDI ficam")
    func tomDeGuess() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let job = try #require(MetricasDaTriagem.jobs.first { $0.chave == "guess" })
        let analise = try job.analise()
        let plano = try job.plano()
        #expect(plano.tom == Tonalidade(tonica: 0, modo: .menor), "o plano de Guess não está em Dó menor: \(String(describing: plano.tom))")
        let url = try EntradasDaTriagem.conferido("guess/detalhes.json", raiz: Referencias.local("qualidade/linha-de-base-v1-2026-11-30"))
        let detalhes = try DetalhesDaAnalise(texto: String(contentsOf: url, encoding: .utf8))
        #expect(detalhes.margemDoTom < 0.05, "margem do tom de Guess: \(detalhes.margemDoTom)")
        let sem = try await midi(motor, analise, plano)
        let com = try await midi(motor, analise, plano, flags: flag, detalhes: detalhes)
        let chopsSem = notasDaFaixa(sem, "Vocal Chops"), chopsCom = notasDaFaixa(com, "Vocal Chops")
        #expect(chopsSem.count == chopsCom.count && !chopsSem.isEmpty)
        var trocadas = 0
        for (a, b) in zip(chopsSem, chopsCom) {
            #expect(a.tick == b.tick)
            if a.nota == 70 { trocadas += 1; #expect(b.nota == 71, "tick \(a.tick): \(b.nota)") } else { #expect(b.nota == a.nota, "tick \(a.tick): \(a.nota) virou \(b.nota)") }
        }
        print("TOM-CONFIANCA Guess: \(trocadas) de \(chopsSem.count) chops no grau 7 trocaram Si bemol (70) por Si (71)")
        #expect(trocadas > 0)
        for faixa in ["Bateria", "Baixo", "Pluck", "Supersaw", "Piano"] {
            #expect(notasDaFaixa(sem, faixa).map(\.nota) == notasDaFaixa(com, faixa).map(\.nota), "a faixa \(faixa) mudou")
        }
    }
}
