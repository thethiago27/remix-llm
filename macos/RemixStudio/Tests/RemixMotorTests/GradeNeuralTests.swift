import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.8 (design de 09/12/2026, Frente C2, decisão do usuário): a F-GRADE-NEURAL põe no render os inícios dos compassos do modelo de beat
// e downbeat, que o núcleo grava nos detalhes em `grade_neural`, sem mudar a contagem dos compassos. Ela tem precedência sobre a
// F-GRADE-LOCAL; sem o campo, com a confiança baixa ou com os inícios de outra análise, é desligada com o aviso, e a local vale se ligada.

private let flag: Set<FlagDoMotor.ID> = ["F-GRADE-NEURAL"]

private func gradeNeural(_ analise: Analise, _ detalhes: DetalhesDaAnalise) throws -> (inicios: [Double], deslocamento: Int, confianca: Double) {
    let parametros = EscritorJSON.escrever(.objeto(ObjetoJSON([("analise", analise.paraDict()), ("detalhes", .objeto(detalhes.objeto))])), indentacao: nil)
    let saida = try diagnosticar("grade_neural", parametros)
    return (valores(saida, "inicios_compasso"), saida["deslocamento_tempos"] as? Int ?? -1, numero(saida["confianca"] as Any))
}

/// Cada início anda `tempos` tempos do compasso dele (um quarto do compasso por tempo); o último anda o do último compasso, até o fim.
private func andar(_ inicios: [Double], tempos: Int, fim: Double) -> [Double] {
    inicios.indices.map { k in
        let compasso = k + 1 < inicios.count ? inicios[k + 1] - inicios[k] : inicios[k] - inicios[k - 1]
        return min(inicios[k] + Double(tempos) * compasso / 4, fim)
    }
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

@Suite("F-GRADE-NEURAL (tarefa 47.8)", .serialized)
struct GradeNeuralTests {
    @Test("a F-GRADE-NEURAL está no catálogo do motor: sintoma 1, altera a análise, os buses da grade da fonte e o master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GRADE-NEURAL" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-GRADE-NEURAL", sintomas: [1], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"],
                                       alteraAnalise: true))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("os inícios da grade neural entram no lugar dos da análise, com a mesma contagem; inícios fora de ordem, fora da música ou em outra quantidade, deslocamento fora de 0 a 3 e confiança fora de 0 a 1 são erro de entrada")
    func inicios() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let a = musica.analise
        var d = DetalhesDeTeste()
        d.gradeNeural = { andar($0, tempos: 1, fim: a.duracao) }
        d.deslocamentoNeural = 1
        let (inicios, deslocamento, confianca) = try gradeNeural(a, try d.detalhes(para: a))
        #expect(inicios == andar(a.iniciosCompasso, tempos: 1, fim: a.duracao) && inicios.count == a.iniciosCompasso.count)
        #expect(deslocamento == 1 && confianca == 0.9)
        let ruins: [(String, (inout DetalhesDeTeste) -> Void)] = [
            ("fora de ordem", { $0.gradeNeural = { var i = $0; i.swapAt(3, 4); return i } }),
            ("fora da música", { $0.gradeNeural = { var i = $0; i[i.count - 1] = a.duracao + 1; return i } }),
            ("negativo", { $0.gradeNeural = { var i = $0; i[0] = -0.5; return i } }),
            ("outra quantidade", { $0.gradeNeural = { Array($0.dropLast()) } }),
            ("deslocamento 4", { $0.gradeNeural = { $0 }; $0.deslocamentoNeural = 4 }),
            ("confiança 1,5", { $0.gradeNeural = { $0 }; $0.confiancaNeural = 1.5 }),
        ]
        for (rotulo, estragar) in ruins {
            var ruim = DetalhesDeTeste()
            estragar(&ruim)
            #expect(throws: ErroDeDiagnostico.self, "\(rotulo)") { _ = try gradeNeural(a, try ruim.detalhes(para: a)) }
        }
    }

    @Test("no render: a voz, a bateria, a harmonia e os chops mudam e o baixo não; o render é determinístico e não suja o cache dos renders sem ela; sem os detalhes, sem o campo, com a confiança baixa ou com outra análise, a flag fica de fora com o aviso e o render é o sem flags")
    func noRender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let a = musica.analise
        var d = DetalhesDeTeste()
        d.gradeNeural = { andar($0, tempos: 1, fim: a.duracao) }
        let detalhes = try d.detalhes(para: a)
        let plano = planoDaFonte()
        let semFlag = try await musica.impressao(plano)
        let comFlag = try await musica.impressao(plano, flags: flag, detalhes: detalhes)
        #expect(comFlag.flagsEfetivas == ["F-GRADE-NEURAL"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        for bus in ["vocal", "bateria", "harmonia", "chops", "master"] {
            #expect(semFlag.audio[bus] != nil && semFlag.audio[bus] != comFlag.audio[bus], "a flag não mudou o bus \(bus)")
        }
        #expect(semFlag.audio["baixo"] == comFlag.audio["baixo"], "o baixo não usa a grade da fonte e mudou")
        let deNovo = try await musica.impressao(plano, flags: flag, detalhes: detalhes)
        #expect(deNovo.audio == comFlag.audio, "o render com a flag não é determinístico")
        let semFlagDepois = try await musica.impressao(plano)
        #expect(semFlagDepois.audio == semFlag.audio, "o render com a flag sujou o cache dos renders sem ela")

        var baixa = d
        baixa.confiancaNeural = 0.45
        var outra = d
        outra.gradeNeural = { Array(andar($0, tempos: 1, fim: a.duracao).dropLast()) }
        let casos: [(DetalhesDaAnalise?, String)] = [
            (nil, "a análise não tem os detalhes"),
            (try DetalhesDeTeste().detalhes(para: a), "pesos do modelo de grade não instalados"),
            (try baixa.detalhes(para: a), "a confiança do tempo 1 da grade neural (0,45) fica abaixo de 0,60"),
            (try outra.detalhes(para: a), "os detalhes são de outra análise"),
        ]
        for (detalhesDoCaso, motivo) in casos {
            let r = try await musica.impressao(plano, flags: flag, detalhes: detalhesDoCaso)
            #expect(r.flagsEfetivas.isEmpty && r.avisos == ["Flag F-GRADE-NEURAL ignorada: \(motivo)."], "\(r.avisos)")
            #expect(r.audio == semFlag.audio, "a flag desligada mudou o áudio (\(motivo))")
        }
    }

    @Test("precedência: com as duas grades efetivas, a F-GRADE-LOCAL sai com o aviso e o render é o da neural sozinha; com a neural desligada pela confiança, a local vale; a F-SMART-TEMPO também sai")
    func precedencia() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let a = musica.analise
        var d = DetalhesDeTeste()
        d.bloco = { _ in (8.0, 20.0) }  // a grade local: tudo 20 ms adiantado
        d.gradeNeural = { andar($0, tempos: 1, fim: a.duracao) }
        let plano = planoDaFonte()
        let duas: Set<FlagDoMotor.ID> = ["F-GRADE-LOCAL", "F-GRADE-NEURAL"]
        let juntas = try await musica.impressao(plano, flags: duas, detalhes: try d.detalhes(para: a))
        #expect(juntas.flagsEfetivas == ["F-GRADE-NEURAL"], "\(juntas.flagsEfetivas)")
        #expect(juntas.avisos == ["Flag F-GRADE-LOCAL ignorada: a F-GRADE-NEURAL tem precedência sobre ela."], "\(juntas.avisos)")
        let soNeural = try await musica.impressao(plano, flags: flag, detalhes: try d.detalhes(para: a))
        #expect(juntas.audio == soNeural.audio)

        var baixa = d
        baixa.confiancaNeural = 0.3
        let comBaixa = try await musica.impressao(plano, flags: duas, detalhes: try baixa.detalhes(para: a))
        #expect(comBaixa.flagsEfetivas == ["F-GRADE-LOCAL"], "\(comBaixa.flagsEfetivas)")
        #expect(comBaixa.avisos == ["Flag F-GRADE-NEURAL ignorada: a confiança do tempo 1 da grade neural (0,30) fica abaixo de 0,60."], "\(comBaixa.avisos)")
        let soLocal = try await musica.impressao(plano, flags: ["F-GRADE-LOCAL"], detalhes: try baixa.detalhes(para: a))
        #expect(comBaixa.audio == soLocal.audio && soLocal.audio != soNeural.audio)

        // as três grades: a F-SMART-TEMPO (que troca também o BPM) sai do mesmo jeito, depois da local
        var comSmart = d
        comSmart.incluirSmartTempo = true
        let tres = try await musica.impressao(plano, flags: duas.union(["F-SMART-TEMPO"]), detalhes: try comSmart.detalhes(para: a))
        #expect(tres.flagsEfetivas == ["F-GRADE-NEURAL"], "\(tres.flagsEfetivas)")
        #expect(tres.avisos == ["Flag F-GRADE-LOCAL ignorada: a F-GRADE-NEURAL tem precedência sobre ela.",
                                "Flag F-SMART-TEMPO ignorada: a F-GRADE-NEURAL tem precedência sobre ela."], "\(tres.avisos)")
        #expect(tres.audio == soNeural.audio)
    }
}
