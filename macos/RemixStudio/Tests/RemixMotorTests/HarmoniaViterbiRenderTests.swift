import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.4 (design de 09/12/2026, Frente C1, decisões do usuário): a F-HARMONIA-VITERBI toca os acordes de meio compasso dos detalhes nas
// camadas de sinte com `seguir_original` (a segunda metade a partir do passo 8) e preenche com eles só as lacunas do baixo da análise. O tom
// do render não muda. Sem os detalhes, ou sem a harmonia deles, a flag é desligada com o aviso.

private let flag: Set<FlagDoMotor.ID> = ["F-HARMONIA-VITERBI"]

private let analiseSintetica: String = {
    (try? String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)) ?? "{}"
}()

/// Os acordes de meio compasso da análise sintética (53 compassos): todos sem harmonia, menos os pedidos.
private func meioCompasso(_ pedidos: [Int: (Int, String)]) -> String {
    let pares = (0..<106).map { w -> String in
        let (t, q) = pedidos[w] ?? (-1, "")
        return #"[\#(t), "\#(q)"]"#
    }
    return "[" + pares.joined(separator: ", ") + "]"
}

private func camada(_ instrumento: Instrumento = .supersaw, papel: Papel = .acordes, seguirOriginal: Bool = true) -> Sinte {
    var c = Sinte(instrumento: instrumento)
    c.papel = papel
    c.padrao = "x.......x......."
    c.graus = [1, 5]
    c.seguirOriginal = seguirOriginal
    return c
}

private func secao(fonte: String, sintes: [Sinte], compassos: Int = 8) -> SecaoDoPlano {
    var s = SecaoDoPlano(nome: "drop", compassos: compassos)
    s.fonte = fonte
    s.vocal = .normal
    s.kick = "x...x...x...x..."
    s.baixo.padrao = "x...x...x...x..."
    s.baixo.seguirOriginal = true
    s.sintes = sintes
    return s
}

private func plano(_ secoes: [SecaoDoPlano]) -> Plano {
    var p = Plano(bpm: 124, secoes: secoes)
    p.kit = .house
    return p
}

private func json(_ p: Plano) -> String { EscritorJSON.escrever(p.paraDict(), indentacao: nil) }

private func notas(_ p: Plano, camada: Int = 0, compasso: Int, passo: Int, meio: String? = nil) throws -> [Double] {
    let extra = meio.map { #", "meio_compasso": \#($0), "passo": \#(passo)"# } ?? ""
    let r = try diagnosticar("resolver_notas_camada", #"{"analise": \#(analiseSintetica), "plano": \#(json(p)), "secao": 0, "camada": \#(camada), "compasso": \#(compasso), "batida": 0\#(extra)}"#)
    return (r["notas"] as? [Any] ?? []).map { ($0 as? Double) ?? Double($0 as? Int ?? .min) }
}

private func notaDoBaixo(_ p: Plano, compasso: Int, meio: String? = nil) throws -> Int {
    let extra = meio.map { #", "meio_compasso": \#($0)"# } ?? ""
    let r = try diagnosticar("resolver_nota_baixo", #"{"analise": \#(analiseSintetica), "plano": \#(json(p)), "secao": 0, "compasso": \#(compasso)\#(extra)}"#)
    return r["midi"] as? Int ?? -1
}

@Suite("F-HARMONIA-VITERBI no render, no MIDI e na inspeção (tarefa 47.4)", .serialized)
struct HarmoniaViterbiRenderTests {
    @Test("a flag está no catálogo: sintoma 2, o baixo, os sintes, o midi e o master, experimental, sem alteraAnalise e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-HARMONIA-VITERBI" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-HARMONIA-VITERBI", sintomas: [2], busesAlterados: ["baixo", "sintes", "midi", "master"]))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("os acordes da camada com seguir_original: a primeira metade até o passo 7, a segunda a partir do 8; sem harmonia na metade, a anterior; sem seguir_original, os graus")
    func acordesDaCamada() throws {
        // a seção usa S2 (compassos 9 a 24 da análise, índices 8 a 23): o compasso 0 da seção é o 8 da análise, metades 16 e 17
        let p = plano([secao(fonte: "S2", sintes: [camada(), camada(.pluck, seguirOriginal: false)])])
        let meio = meioCompasso([16: (0, "maior"), 17: (7, "maior"), 18: (2, "menor")])
        let doMaior = try notas(p, compasso: 0, passo: 0, meio: meio), sol = try notas(p, compasso: 0, passo: 8, meio: meio)
        #expect(Set(doMaior.map { Int($0) % 12 }) == [0, 4, 7], "\(doMaior)")
        #expect(Set(sol.map { Int($0) % 12 }) == [7, 11, 2], "\(sol)")
        // o compasso 1 da seção (9 da análise): Ré menor na primeira metade; a segunda, sem harmonia, herda a primeira
        #expect(Set(try notas(p, compasso: 1, passo: 0, meio: meio).map { Int($0) % 12 }) == [2, 5, 9])
        #expect(try notas(p, compasso: 1, passo: 12, meio: meio) == notas(p, compasso: 1, passo: 0, meio: meio))
        // sem os acordes, o acorde do compasso da análise (Lá menor no compasso 8), em qualquer passo
        #expect(Set(try notas(p, compasso: 0, passo: 8).map { Int($0) % 12 }) == [9, 0, 4])
        // a camada sem seguir_original não muda
        #expect(try notas(p, camada: 1, compasso: 0, passo: 8, meio: meio) == notas(p, camada: 1, compasso: 0, passo: 8))
    }

    @Test("o baixo: a nota da análise manda; só a lacuna toca a tônica do acorde de meio compasso, antes de herdar a do compasso anterior")
    func lacunasDoBaixo() throws {
        // S1 (compassos 1 a 8, índices 0 a 7) não tem baixo na análise; S2 tem em todo compasso
        let introducao = plano([secao(fonte: "S1", sintes: [])])
        let meio = meioCompasso([0: (2, "menor"), 3: (4, "maior"), 4: (-1, ""), 5: (-1, ""), 16: (11, "maior")])
        #expect(try notaDoBaixo(introducao, compasso: 0, meio: meio) == 38, "Ré: a tônica da primeira metade")
        #expect(try notaDoBaixo(introducao, compasso: 1, meio: meio) == 28, "Mi: a da segunda metade, quando a primeira não tem harmonia")
        #expect(try notaDoBaixo(introducao, compasso: 2, meio: meio) == 28, "sem harmonia no compasso, herda o anterior")
        let semMeio = try notaDoBaixo(introducao, compasso: 0)
        #expect(semMeio == 28 + ((9 - 4 + 12) % 12), "sem os acordes, a tônica do acorde da análise (Lá menor)")
        let drop = plano([secao(fonte: "S2", sintes: [])])
        #expect(try notaDoBaixo(drop, compasso: 0, meio: meio) == notaDoBaixo(drop, compasso: 0), "com a nota da análise, o acorde não entra")
    }

    @Test("sem os detalhes, sem a harmonia neles ou com ela de outra análise, a flag é desligada com o aviso e o render é o sem flags; mal formada, é recusada")
    func ignoradaOuRecusada() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let p = plano([secao(fonte: "S2", sintes: [camada()])])
        let semFlags = try await musica.impressao(p)
        let semHarmonia = try DetalhesDeTeste().detalhes(para: musica.analise)
        var outra = DetalhesDeTeste.quePedemCorrecao
        let curta = try outra.detalhes(para: Analise(bpm: 124, tonalidade: musica.analise.tonalidade, iniciosCompasso: Array(musica.analise.iniciosCompasso.prefix(9)),
                                                    secoes: [], duracao: 10))
        let casos: [(DetalhesDaAnalise?, String)] = [
            (nil, "a análise não tem os detalhes"), (semHarmonia, "os detalhes não têm a harmonia de Viterbi"),
        ]
        for (detalhes, motivo) in casos {
            let r = try await musica.impressao(p, flags: flag, detalhes: detalhes)
            #expect(r.flagsEfetivas.isEmpty && r.avisos == ["Flag F-HARMONIA-VITERBI ignorada: \(motivo)."], "\(r.avisos)")
            #expect(r.audio == semFlags.audio)
        }
        // os acordes de uma análise de 8 compassos não servem para a de 53: o motivo é o da outra análise
        var comOsDaCurta = try LeitorJSON.ler(try DetalhesDeTeste().detalhes(para: musica.analise).texto)
        if case .objeto(var o) = comOsDaCurta, case .objeto(let c) = try LeitorJSON.ler(curta.texto) { o["harmonia_viterbi"] = c["harmonia_viterbi"]; comOsDaCurta = .objeto(o) }
        let deOutra = try await musica.impressao(p, flags: flag, detalhes: try DetalhesDaAnalise(texto: EscritorJSON.escrever(comOsDaCurta, indentacao: nil)))
        #expect(deOutra.avisos == ["Flag F-HARMONIA-VITERBI ignorada: os detalhes são de outra análise."], "\(deOutra.avisos)")
        // um acorde mal formado é recusado no render e no MIDI
        outra.meioCompasso = { w in w == 3 ? (12, "maior") : (0, "maior") }
        let malFormada = try outra.detalhes(para: musica.analise)
        let mensagem = "detalhes.harmonia_viterbi.acordes_meio_compasso[3] precisa de 'tonica' de 0 a 11 com 'qualidade' maior ou menor, ou de tônica -1 com qualidade \"\" (sem harmonia)."
        await #expect(throws: ErroDoMotor.entrada(mensagem)) { _ = try await musica.impressao(p, flags: flag, detalhes: malFormada) }
        let destino = FileManager.default.temporaryDirectory.appendingPathComponent("viterbi-\(UUID().uuidString).mid")
        defer { try? FileManager.default.removeItem(at: destino) }
        await #expect(throws: ErroDoMotor.entrada(mensagem)) {
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: p, destino: destino, flags: flag, detalhes: malFormada)
        }
    }

    @Test("o render e o MIDI: com os acordes, os sintes que seguem a original e o baixo das lacunas mudam, e só eles; a camada pelos graus e a melodia não mudam")
    func renderEMidi() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
        let segue = plano([secao(fonte: "S1", sintes: [camada()]), secao(fonte: "S2", sintes: [camada()])])
        let sem = try await musica.impressao(segue), com = try await musica.impressao(segue, flags: flag, detalhes: detalhes)
        #expect(com.flagsEfetivas == ["F-HARMONIA-VITERBI"] && com.avisos.isEmpty, "\(com.avisos)")
        let mudados = Set(com.audio.keys.filter { com.audio[$0] != sem.audio[$0] })
        #expect(mudados.contains("sintes") && mudados.contains("baixo") && mudados.isSubset(of: ["sintes", "baixo", "master"]), "\(mudados.sorted())")
        // sem camada que siga a original e sem lacuna no baixo, nada muda
        var naoSegue = plano([secao(fonte: "S2", sintes: [camada(seguirOriginal: false), camada(.piano, papel: .melodia, seguirOriginal: false)])])
        naoSegue.secoes[0].baixo.seguirOriginal = true
        let r = try await musica.impressao(naoSegue, flags: flag, detalhes: detalhes)
        let naoSegueSemFlag = try await musica.impressao(naoSegue)
        #expect(r.flagsEfetivas == ["F-HARMONIA-VITERBI"] && r.audio == naoSegueSemFlag.audio)

        func exportar(_ p: Plano, _ flags: Set<FlagDoMotor.ID>) async throws -> Data {
            let destino = FileManager.default.temporaryDirectory.appendingPathComponent("viterbi-\(UUID().uuidString).mid")
            defer { try? FileManager.default.removeItem(at: destino) }
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: p, destino: destino, flags: flags, detalhes: flags.isEmpty ? nil : detalhes)
            return try Data(contentsOf: destino)
        }
        let midiSem = try await exportar(segue, []), midiCom = try await exportar(segue, flag)
        #expect(notasDaFaixa(midiCom, "Supersaw").map(\.nota) != notasDaFaixa(midiSem, "Supersaw").map(\.nota))
        #expect(notasDaFaixa(midiCom, "Supersaw").map(\.tick) == notasDaFaixa(midiSem, "Supersaw").map(\.tick), "os acordes trocam, os toques não")
        #expect(notasDaFaixa(midiCom, "Baixo").map(\.nota) != notasDaFaixa(midiSem, "Baixo").map(\.nota), "as lacunas de S1")
        #expect(notasDaFaixa(midiCom, "Bateria").map(\.nota) == notasDaFaixa(midiSem, "Bateria").map(\.nota))
        let naoSegueComFlag = try await exportar(naoSegue, flag), naoSegueSemFlagNoMidi = try await exportar(naoSegue, [])
        #expect(naoSegueComFlag == naoSegueSemFlagNoMidi)
    }
}
