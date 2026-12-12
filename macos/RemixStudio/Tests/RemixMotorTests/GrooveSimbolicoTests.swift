import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.1 (design de 09/12/2026, Frente B, seção 5.2): a F-GROOVE-SIMBOLICO. As funções puras da bateria e do baixo pelas primitivas
// `groove_bateria` e `groove_baixo` (as mesmas que o render e o MIDI chamam), e o render e o MIDI com e sem a flag.

private let flag: Set<FlagDoMotor.ID> = ["F-GROOVE-SIMBOLICO"]
private let todosOsBuses: Set<String> = ["bateria", "baixo", "sintes", "harmonia", "chops", "fx", "vocal", "midi", "master"]

private enum Peca: Int { case kick = 0, clap, hat, perc, caixa }

private struct Golpe: Equatable {
    let peca: Peca
    let passo: Int
    let simbolo: String
    let ganho: Double
    let atraso: Double
}

private func numeroDoGroove(_ valor: Any?) -> Double { (valor as? Double) ?? Double(valor as? Int ?? .min) }

private func secao(_ nome: String = "drop", compassos: Int = 16, fx: [Efeito] = [], groove: JSONValor? = nil, hat: String = "..x...x...x...x.",
                   perc: String = "...x.......x....") -> SecaoDoPlano {
    var s = SecaoDoPlano(nome: nome, compassos: compassos)
    s.vocal = .nenhum
    s.kick = "x...x...x...x..."
    s.clap = "....x.......x..."
    s.hat = hat
    s.perc = perc
    s.baixo.padrao = "x...x...x...x.x."
    s.baixo.graus = [1, 6, 4, 5]  // uma nota por compasso, que troca: as aproximações têm onde entrar
    s.fx = fx
    if let groove { s.camposDoFormato2["groove"] = groove }
    return s
}

private func plano(_ secoes: [SecaoDoPlano], kit: Kit = .house) -> Plano {
    var p = Plano(bpm: 124, secoes: secoes)
    p.kit = kit
    return p
}

private func json(_ p: Plano) -> String { EscritorJSON.escrever(p.paraDict(), indentacao: nil) }

private func golpes(_ p: Plano, secao: Int = 0, compasso: Int, breque: Bool = false) throws -> [Golpe] {
    let r = try diagnosticar("groove_bateria", #"{"plano": \#(json(p)), "secao": \#(secao), "compasso": \#(compasso), "breque": \#(breque)}"#)
    return (r["golpes"] as? [[String: Any]] ?? []).map {
        Golpe(peca: Peca(rawValue: $0["peca"] as? Int ?? -1) ?? .kick, passo: $0["passo"] as? Int ?? -1, simbolo: $0["simbolo"] as? String ?? "",
              ganho: numeroDoGroove($0["ganho"]), atraso: numeroDoGroove($0["atraso_s"]))
    }
}

private func batidasDoBaixo(_ padrao: String, compassos: Int) -> [(Int, Int, String)] {
    (0..<compassos).flatMap { k in padrao.enumerated().compactMap { i, c in c == "." ? nil : (k, i, String(c)) } }
}

private func baixo(_ batidas: [(Int, Int, String)], midis: [Int], groove: String = "null", tonica: Int = 0, modo: String = "maior") throws
    -> [(compasso: Int, passo: Int, simbolo: String, midi: Int)] {
    let lista = batidas.map { #"[\#($0.0), \#($0.1), "\#($0.2)"]"# }.joined(separator: ", ")
    let r = try diagnosticar("groove_baixo", #"{"batidas": [\#(lista)], "midis": \#(midis), "groove": \#(groove), "tonica": \#(tonica), "modo": "\#(modo)"}"#)
    return (r["batidas"] as? [[Any]] ?? []).map { ($0[0] as? Int ?? -1, $0[1] as? Int ?? -1, $0[2] as? String ?? "", $0[3] as? Int ?? -1) }
}

/// As notas ligadas de uma faixa do MIDI pelo nome: (tick, nota).
private func notasDoMIDI(_ dados: Data, faixa: String) -> [(tick: Int, nota: Int)] {
    let b = [UInt8](dados)
    func u32(_ i: Int) -> Int { (Int(b[i]) << 24) | (Int(b[i + 1]) << 16) | (Int(b[i + 2]) << 8) | Int(b[i + 3]) }
    func vlq(_ i: inout Int) -> Int {
        var v = 0
        while true {
            let byte = b[i]
            i += 1
            v = (v << 7) | Int(byte & 0x7F)
            if byte & 0x80 == 0 { return v }
        }
    }
    var posicao = 14
    while posicao + 8 <= b.count {
        let fim = posicao + 8 + u32(posicao + 4)
        var i = posicao + 8, tick = 0, nome = ""
        var notas: [(tick: Int, nota: Int)] = []
        while i < fim {
            tick += vlq(&i)
            let status = b[i]
            i += 1
            if status == 0xFF {
                let tipo = b[i]
                i += 1
                let tamanho = vlq(&i)
                if tipo == 0x03 { nome = String(decoding: b[i..<(i + tamanho)], as: UTF8.self) }
                i += tamanho
            } else if status & 0xF0 == 0xC0 || status & 0xF0 == 0xD0 {
                i += 1
            } else {
                if status & 0xF0 == 0x90 && b[i + 1] > 0 { notas.append((tick, Int(b[i]))) }
                i += 2
            }
        }
        if nome == faixa { return notas }
        posicao = fim
    }
    return []
}

private let ticksPorPasso = 120
private let ticksPorCompasso = 1920

@Suite("F-GROOVE-SIMBOLICO (tarefa 47.1)", .serialized)
struct GrooveSimbolicoTests {
    @Test("a flag está no catálogo: sintoma 5, todos os buses do render, o midi e o master, experimental, com o campo groove")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GROOVE-SIMBOLICO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-GROOVE-SIMBOLICO", sintomas: [5], busesAlterados: todosOsBuses))
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "groove" })
        #expect(campo.flag == "F-GROOVE-SIMBOLICO")
    }

    @Test("o kick e o clap do padrão saem como estão, na grade, em todo compasso, com qualquer groove")
    func kickEClapNaGrade() throws {
        for groove: JSONValor? in [nil, ["humanizar": 1.0, "variacao": 1.0], ["fills": "sutil", "humanizar": 0.0]] {
            for kit in [Kit.house, .funk] {
                let p = plano([secao(groove: groove)], kit: kit)
                for k in 0..<16 {
                    let todos = try golpes(p, compasso: k)
                    #expect(todos.filter { $0.peca == .kick } == [0, 4, 8, 12].map { Golpe(peca: .kick, passo: $0, simbolo: "x", ganho: 1, atraso: 0) })
                    let claps = todos.filter { $0.peca == .clap && $0.simbolo == "x" }
                    #expect(claps == [4, 12].map { Golpe(peca: .clap, passo: $0, simbolo: "x", ganho: 1, atraso: 0) }, "\(kit) compasso \(k + 1)")
                    #expect(todos.filter { $0.peca == .clap }.allSatisfy { $0.atraso == 0 })
                }
            }
        }
    }

    @Test("os fills: no house, a caixa do rolo nos compassos 4, 8, 12 e 16 (um tempo; dois nos de 8), o hat fora do caminho; no funk, o perc e nunca a caixa; no rock, só a caixa do kit")
    func fillsPorKit() throws {
        for kit in [Kit.house, .funk, .rock] {
            let p = plano([secao()], kit: kit)
            for k in 0..<16 {
                let todos = try golpes(p, compasso: k)
                let numeroDoCompasso = k + 1
                let inicio = numeroDoCompasso % 8 == 0 ? 8 : (numeroDoCompasso % 4 == 0 ? 12 : 16)
                let caixas = todos.filter { $0.peca == .caixa }
                // o hat do padrão (o de 2, 6, 10 e 14) some do trecho do fill; só o hat do próprio fill (ganho 1, na grade) fica
                let hatsDoPadraoNoFill = todos.filter { $0.peca == .hat && $0.passo >= inicio && !($0.ganho == 1 && $0.atraso == 0) }
                #expect(hatsDoPadraoNoFill.isEmpty, "\(kit) compasso \(numeroDoCompasso): \(hatsDoPadraoNoFill)")
                if kit == .house {
                    #expect(caixas.isEmpty == (inicio == 16), "\(kit) compasso \(numeroDoCompasso): \(caixas)")
                    #expect(caixas.allSatisfy { $0.passo >= inicio && $0.atraso == 0 && $0.ganho > 0 && $0.ganho <= 1 })
                } else if kit == .rock {
                    // a virada é a caixa do kit (a peça clap) fora do backbeat do padrão; o crash (perc) do padrão fica, e o fill não soma nenhum
                    #expect(caixas.isEmpty, "o rock não usa a caixa do rolo")
                    let clapsDoFill = todos.filter { $0.peca == .clap && $0.passo >= inicio && $0.passo != 12 }
                    #expect(clapsDoFill.isEmpty == (inicio == 16), "compasso \(numeroDoCompasso): \(clapsDoFill)")
                    #expect(clapsDoFill.allSatisfy { $0.atraso == 0 && $0.ganho > 0 && $0.ganho <= 1 })
                    let percsNoFill = todos.filter { $0.peca == .perc && $0.passo >= inicio }.map(\.passo)
                    #expect(percsNoFill == (inicio == 8 ? [11] : []), "compasso \(numeroDoCompasso): \(percsNoFill)")
                } else {
                    #expect(caixas.isEmpty, "o funk não usa a caixa")
                    let percsDoFill = todos.filter { $0.peca == .perc && $0.passo >= inicio }
                    if inicio < 16 {
                        #expect(percsDoFill.count >= 2 && percsDoFill.allSatisfy { $0.atraso == 0 }, "compasso \(numeroDoCompasso): \(percsDoFill)")
                    }
                }
            }
        }
    }

    @Test("sem fill: no último compasso com virada, pausa, parada de fita ou breque; na seção com rolo de caixa; com fills nenhum; e só nos compassos 8 e 16, de um tempo, com sutil")
    func ondeNaoHaFill() throws {
        func caixas(_ s: SecaoDoPlano, _ k: Int, breque: Bool = false) throws -> [Golpe] {
            try golpes(plano([s]), compasso: k, breque: breque).filter { $0.peca == .caixa }
        }
        for fx in [Efeito.virada, .pausaAntesDoDrop] {
            #expect(try caixas(secao(fx: [fx]), 15).isEmpty, "\(fx) no último compasso")
            #expect(try !caixas(secao(fx: [fx]), 7).isEmpty, "\(fx) não tira o fill do meio da seção")
        }
        #expect(try caixas(secao(), 15, breque: true).isEmpty)
        #expect(try !caixas(secao(), 15).isEmpty)
        for k in 0..<16 { #expect(try caixas(secao(fx: [.roloDeCaixa]), k).isEmpty, "rolo de caixa, compasso \(k + 1)") }
        for k in 0..<16 { #expect(try caixas(secao(groove: ["fills": "nenhum"]), k).isEmpty) }
        for k in 0..<16 {
            let sutil = try caixas(secao(groove: ["fills": "sutil"]), k)
            #expect(sutil.isEmpty == !((k + 1) % 8 == 0), "sutil, compasso \(k + 1)")
            #expect(sutil.allSatisfy { $0.passo >= 12 })
        }
        // seções de menos de 8 compassos não têm fill
        for k in 0..<4 { #expect(try caixas(secao(compassos: 4), k).isEmpty) }
    }

    @Test("os acentos e o micro-timing: humanizar 0 deixa o hat e o perc do padrão como estão; humanizar 1 dá o peso do passo e até 6 ms")
    func acentosEMicroTiming() throws {
        let semHumanizar = plano([secao(groove: ["humanizar": 0.0, "variacao": 0.0, "fills": "nenhum"])])
        for k in 0..<16 {
            let doPadrao = try golpes(semHumanizar, compasso: k).filter { $0.peca == .hat || $0.peca == .perc }
            #expect(doPadrao.allSatisfy { $0.ganho == 1 && $0.atraso == 0 }, "compasso \(k + 1)")
        }
        let cheio = plano([secao(groove: ["humanizar": 1.0, "variacao": 0.0, "fills": "nenhum"])])
        var atrasos: [Double] = []
        for k in 0..<16 {
            for g in try golpes(cheio, compasso: k) where g.peca == .hat || g.peca == .perc {
                #expect(abs(g.atraso) <= 0.006 + 1e-12)
                atrasos.append(g.atraso)
                if g.passo % 4 == 0 { #expect(g.ganho == 1) }
                else if g.passo % 2 == 0 { #expect(abs(g.ganho - 0.88) < 1e-12, "passo \(g.passo): \(g.ganho)") }
                else { #expect(g.ganho >= 0.52 - 1e-12 && g.ganho <= 0.68 + 1e-12, "passo \(g.passo): \(g.ganho)") }
            }
        }
        #expect(Set(atrasos).count > atrasos.count / 2, "o desvio muda de golpe a golpe")
        #expect(atrasos.contains { $0 < 0 } && atrasos.contains { $0 > 0 })
    }

    @Test("o sorteio: os mesmos golpes em duas chamadas e em duas seções de mesmo nome; outro nome, outro micro-timing")
    func determinismo() throws {
        let p = plano([secao("drop"), secao("drop"), secao("outro_drop")])
        for k in [0, 3, 9, 15] {
            let primeira = try golpes(p, secao: 0, compasso: k)
            #expect(try golpes(p, secao: 0, compasso: k) == primeira)
            #expect(try golpes(p, secao: 1, compasso: k) == primeira, "mesmo nome, mesmo groove")
            #expect(try golpes(p, secao: 2, compasso: k).map(\.atraso) != primeira.map(\.atraso), "outro nome, outro sorteio")
        }
    }

    @Test("a variação: hats fantasmas só na segunda metade, em semicolcheias ímpares vazias, os mesmos em todo compasso dela; nenhum com variacao 0 ou sem hat")
    func variacao() throws {
        func fantasmas(_ s: SecaoDoPlano, _ k: Int) throws -> [Int] {
            try golpes(plano([s]), compasso: k).filter { $0.peca == .hat && $0.simbolo == "o" }.map(\.passo)
        }
        let s = secao(groove: ["variacao": 1.0, "fills": "nenhum"])
        for k in 0..<8 { #expect(try fantasmas(s, k).isEmpty, "primeira metade, compasso \(k + 1)") }
        let segunda = try (8..<16).map { try fantasmas(s, $0) }
        #expect(!segunda[0].isEmpty && segunda.allSatisfy { $0 == segunda[0] }, "\(segunda)")
        #expect(segunda[0].allSatisfy { $0 % 2 == 1 }, "\(segunda[0])")
        for k in 8..<16 {
            #expect(try fantasmas(secao(groove: ["variacao": 0.0, "fills": "nenhum"]), k).isEmpty)
            #expect(try fantasmas(secao(groove: ["variacao": 1.0], hat: ""), k).isEmpty, "sem hat no padrão, sem fantasma")
        }
    }

    @Test("o baixo: a aproximação na última batida do compasso que antecede uma troca de nota, da escala, a até 2 semitons, entre Mi1 e Ré#2; o tempo 1 não muda")
    func aproximacaoDoBaixo() throws {
        let padrao = batidasDoBaixo("x...x...x...x.x.", compassos: 4)
        let midis = [36, 36, 29, 31]  // Dó, Dó, Fá, Sol (Dó maior)
        let com = try baixo(padrao, midis: midis)
        #expect(com.count == padrao.count)
        for (k, nota) in midis.enumerated() {
            let doCompasso = com.filter { $0.compasso == k }
            #expect(doCompasso.first?.passo == 0 && doCompasso.first?.midi == nota, "o tempo 1 do compasso \(k + 1)")
            #expect(doCompasso.dropLast().allSatisfy { $0.midi == nota })
        }
        #expect(com.last { $0.compasso == 0 }?.midi == 36, "sem troca, sem aproximação")
        #expect(com.last { $0.compasso == 1 }?.midi == 28, "Dó para Fá: Mi, a sensível de baixo")
        #expect(com.last { $0.compasso == 2 }?.midi == 33, "Fá para Sol: Lá, porque Fá# não é da escala e Fá é a nota atual")
        #expect(com.last { $0.compasso == 3 }?.midi == 31, "o último compasso da seção não olha a seguinte")
        // sem batida no último tempo: com variacao 0,5 entra uma fantasma no passo 15; abaixo, nada
        let semUltimoTempo = batidasDoBaixo("x...x...x...x...", compassos: 4)
        let inserida = try baixo(semUltimoTempo, midis: midis)
        #expect(inserida.count == semUltimoTempo.count + 2)
        #expect(inserida.filter { $0.passo == 15 }.map { [$0.compasso, $0.midi] } == [[1, 28], [2, 33]])
        #expect(inserida.filter { $0.passo == 15 }.allSatisfy { $0.simbolo == "o" })
        #expect(try baixo(semUltimoTempo, midis: midis, groove: #"{"variacao": 0.4}"#).map(\.midi) == semUltimoTempo.map { midis[$0.0] })
        #expect(try baixo(padrao, midis: midis, groove: #"{"transicoes_baixo": false}"#).map(\.midi) == padrao.map { midis[$0.0] })
        // a única batida do compasso no passo 14 é o tempo do compasso: fica, e a aproximação entra no 15
        let so14 = try baixo(batidasDoBaixo("..............x.", compassos: 2), midis: [36, 29])
        #expect(so14.map { [$0.compasso, $0.passo, $0.midi] } == [[0, 14, 36], [0, 15, 28], [1, 14, 29]])
    }

    @Test("propriedade: em 300 seções sorteadas, toda aproximação fica entre Mi1 e Ré#2, a até 2 semitons da nota seguinte e diferente da atual")
    func aproximacaoSempreValida() throws {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let compassos = Int.random(in: 2...8, using: &g)
            let midis = (0..<compassos).map { _ in Int.random(in: 28...39, using: &g) }
            let padrao = String((0..<16).map { _ in Bool.random(using: &g) ? "x" : "." })
            let tonica = Int.random(in: 0...11, using: &g), modo = Bool.random(using: &g) ? "maior" : "menor"
            let com = try baixo(batidasDoBaixo(padrao, compassos: compassos), midis: midis, tonica: tonica, modo: modo)
            for b in com where b.midi != midis[b.compasso] {
                let seguinte = midis[b.compasso + 1]
                #expect((28...39).contains(b.midi) && abs(b.midi - seguinte) <= 2 && b.passo >= 14, "\(padrao) \(midis) \(b)")
            }
        }
    }

    @Test("o render: com a flag, a bateria e o baixo mudam e dois renders são iguais; sem ela, o campo groove é ignorado com o aviso; o groove mal formado é recusado no render e no MIDI")
    func render() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let p = plano([secao(compassos: 8)])
        let semFlag = try await musica.impressao(p)
        let comFlag = try await musica.impressao(p, flags: flag)
        #expect(comFlag.flagsEfetivas == ["F-GROOVE-SIMBOLICO"] && comFlag.avisos.isEmpty, "\(comFlag.avisos)")
        #expect(comFlag.audio["bateria"] != semFlag.audio["bateria"] && comFlag.audio["baixo"] != semFlag.audio["baixo"])
        #expect(try await musica.impressao(p, flags: flag).audio == comFlag.audio, "dois renders com a flag, os mesmos bits")
        let mudados = Set(comFlag.audio.keys.filter { comFlag.audio[$0] != semFlag.audio[$0] })
        print("F-GROOVE-SIMBOLICO: buses que mudam no render de 8 compassos: \(mudados.sorted())")
        #expect(mudados.isSubset(of: todosOsBuses), "\(mudados)")

        let comCampo = plano([secao(compassos: 8, groove: ["fills": "sutil"])])
        let ignorado = try await musica.impressao(comCampo)
        #expect(ignorado.audio == semFlag.audio)
        #expect(ignorado.avisos == ["Campos do formato 2 ignorados sem a flag F-GROOVE-SIMBOLICO: secoes[0].groove."], "\(ignorado.avisos)")
        #expect(try await musica.impressao(comCampo, flags: flag).audio != comFlag.audio, "o campo muda o render com a flag")

        let malFormado = plano([secao(compassos: 8, groove: ["fills": "muito"])])
        await #expect(throws: ErroDoMotor.entrada("Plano: secoes[0].groove.fills aceita nenhum, sutil ou frase.")) {
            _ = try await musica.impressao(malFormado, flags: flag)
        }
        let destino = FileManager.default.temporaryDirectory.appendingPathComponent("groove-\(UUID().uuidString).mid")
        defer { try? FileManager.default.removeItem(at: destino) }
        await #expect(throws: ErroDoMotor.entrada("Plano: secoes[0].groove.fills aceita nenhum, sutil ou frase.")) {
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: malFormado, destino: destino, flags: flag)
        }
    }

    @Test("o MIDI: o kick e o clap do padrão nos mesmos ticks; a caixa do rolo só nos fills; o tempo 1 do baixo no lugar; sem a flag, o MIDI de sempre")
    func midi() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let p = plano([secao(compassos: 8)])
        func exportar(_ flags: Set<FlagDoMotor.ID>) async throws -> Data {
            let destino = FileManager.default.temporaryDirectory.appendingPathComponent("groove-\(UUID().uuidString).mid")
            defer { try? FileManager.default.removeItem(at: destino) }
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: p, destino: destino, flags: flags)
            return try Data(contentsOf: destino)
        }
        let sem = try await exportar([]), com = try await exportar(flag)
        #expect(sem != com)
        func ticks(_ dados: Data, _ nota: Int) -> [Int] { notasDoMIDI(dados, faixa: "Bateria").filter { $0.nota == nota }.map(\.tick) }
        #expect(ticks(com, 36) == ticks(sem, 36) && !ticks(sem, 36).isEmpty, "o kick não sai da grade")
        #expect(Set(ticks(sem, 39)).isSubset(of: Set(ticks(com, 39))), "o clap do padrão fica")
        #expect(ticks(sem, 38).isEmpty)
        let caixas = ticks(com, 38)
        #expect(!caixas.isEmpty)
        for t in caixas {
            let compasso = t / ticksPorCompasso, passo = (t % ticksPorCompasso) / ticksPorPasso
            #expect((compasso == 3 && passo >= 12) || (compasso == 7 && passo >= 8), "caixa no compasso \(compasso + 1), passo \(passo)")
        }
        // os hats saem da grade em até 6 ms (992 ticks por segundo a 124 BPM)
        let hatsDaGrade = Set(ticks(sem, 42))
        for t in ticks(com, 42) {
            let maisPerto = hatsDaGrade.map { abs($0 - t) }.min() ?? .max
            let passo = Int((Double(t) / Double(ticksPorPasso)).rounded())
            #expect(maisPerto <= 7 || abs(t - passo * ticksPorPasso) <= 7, "hat no tick \(t)")
        }
        let baixoSem = notasDoMIDI(sem, faixa: "Baixo"), baixoCom = notasDoMIDI(com, faixa: "Baixo")
        let temposUm = { (notas: [(tick: Int, nota: Int)]) in notas.filter { $0.tick % ticksPorCompasso == 0 }.map { [$0.tick, $0.nota] } }
        #expect(!baixoSem.isEmpty && temposUm(baixoCom) == temposUm(baixoSem), "o tempo 1 do baixo, nota e lugar")
        #expect(try await exportar([]) == sem, "sem a flag, o MIDI sai igual")
    }

    @Test("o breque honrado pela F-BREQUE-COM-CAUDA ocupa o último compasso: sem o fill nele no MIDI; sem essa flag, o breque é ignorado e o fill fica")
    func brequeOcupaOUltimoCompasso() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        var s = secao(compassos: 8)
        s.camposDoFormato2["breque"] = ["tempos": 1]
        let p = plano([s])
        func caixas(_ flags: Set<FlagDoMotor.ID>) async throws -> Set<Int> {
            let destino = FileManager.default.temporaryDirectory.appendingPathComponent("groove-\(UUID().uuidString).mid")
            defer { try? FileManager.default.removeItem(at: destino) }
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: p, destino: destino, flags: flags)
            return Set(notasDoMIDI(try Data(contentsOf: destino), faixa: "Bateria").filter { $0.nota == 38 }.map { $0.tick / ticksPorCompasso })
        }
        #expect(try await caixas(flag) == [3, 7])
        #expect(try await caixas(flag.union(["F-BREQUE-COM-CAUDA"])) == [3])
    }
}
