import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.2 (design de 09/12/2026, Frente B, seção 5.2, `refinarConducaoDeVozes` e o micro-timing dos arpejos): com a F-GROOVE-SIMBOLICO,
// a condução de vozes cobra 6 semitons a mais de uma nota abaixo de Fá3 quando o baixo toca na seção; as camadas de acordes ganham a dobra
// na oitava de cima da voz mais aguda na segunda metade das seções de 16 compassos com variacao de 0,6 ou mais; os arpejos saem da grade em
// até 6 ms. A primitiva `groove_sinte` é a mesma conta do render e do MIDI.

private let flag: Set<FlagDoMotor.ID> = ["F-GROOVE-SIMBOLICO"]

private let analiseJSON: String = {
    (try? String(contentsOf: Referencias.versionada("analise/sintetica-completa/analise.json"), encoding: .utf8)) ?? "{}"
}()

private func camada(_ instrumento: Instrumento = .supersaw, papel: Papel = .acordes, graus: [Int] = [1, 6, 4, 5], oitava: Int = 0,
                    voicing: Voicing = .triade) -> Sinte {
    var c = Sinte(instrumento: instrumento)
    c.papel = papel
    c.padrao = papel == .arpejo ? "x.x.x.x.x.x.x.x." : "x.......x......."
    c.graus = graus
    c.oitava = oitava
    c.voicing = voicing
    c.seguirOriginal = false
    return c
}

private func secao(compassos: Int = 16, sintes: [Sinte], baixo: Bool = true, groove: JSONValor? = nil) -> SecaoDoPlano {
    var s = SecaoDoPlano(nome: "drop", compassos: compassos)
    s.vocal = .nenhum
    s.kick = "x...x...x...x..."
    s.baixo.padrao = baixo ? "x...x...x...x..." : ""
    s.sintes = sintes
    if let groove { s.camposDoFormato2["groove"] = groove }
    return s
}

private func plano(_ s: SecaoDoPlano) -> Plano {
    var p = Plano(bpm: 124, secoes: [s])
    p.kit = .house
    p.tom = Tonalidade(tonica: 0, modo: .maior)
    return p
}

private func json(_ p: Plano) -> String { EscritorJSON.escrever(p.paraDict(), indentacao: nil) }

private struct Toque {
    let notas: [Double]
    let conduzidas: [Double]
    let piso: Int
    let atraso: Double
}

private func numeros(_ valor: Any?) -> [Double] { (valor as? [Any] ?? []).map { ($0 as? Double) ?? Double($0 as? Int ?? .min) } }

private func toque(_ p: Plano, camada: Int = 0, compasso: Int, batida: Int = 0, passo: Int = 0, anterior: [Double] = []) throws -> Toque {
    let r = try diagnosticar("groove_sinte", #"{"analise": \#(analiseJSON), "plano": \#(json(p)), "secao": 0, "camada": \#(camada), "compasso": \#(compasso), "batida": \#(batida), "passo": \#(passo), "anterior": \#(anterior)}"#)
    let atraso = (r["atraso_s"] as? Double) ?? Double(r["atraso_s"] as? Int ?? .min)
    return Toque(notas: numeros(r["notas"]), conduzidas: numeros(r["conduzidas"]), piso: r["piso"] as? Int ?? -1, atraso: atraso)
}

private func semConducao(_ p: Plano, compasso: Int) throws -> [Double] {
    numeros(try diagnosticar("resolver_notas_camada", #"{"analise": \#(analiseJSON), "plano": \#(json(p)), "secao": 0, "camada": 0, "compasso": \#(compasso), "batida": 0}"#)["notas"])
}

private func conduzidas(_ p: Plano, compasso: Int, anterior: [Double], piso: Int) throws -> [Double] {
    numeros(try diagnosticar("resolver_notas_camada", #"{"analise": \#(analiseJSON), "plano": \#(json(p)), "secao": 0, "camada": 0, "compasso": \#(compasso), "batida": 0, "anterior": \#(anterior), "piso": \#(piso)}"#)["notas"])
}

/// A condução de vozes com o piso, escrita de novo aqui: cada nota vai para a oitava mais perto da média do acorde anterior, dentro do centro
/// da camada, e a candidata abaixo do piso custa 6 semitons a mais; o empate fica com a de baixo.
private func conducaoEsperada(_ notas: [Double], anterior: [Double], oitava: Int, piso: Int) -> [Double] {
    let alvo = anterior.reduce(0, +) / Double(anterior.count)
    let centro = Double(48 + 12 * oitava)...Double(76 + 12 * oitava)
    return notas.map { nota in
        var candidatas = [-12.0, 0, 12].map { nota + $0 }.filter { centro.contains($0) }
        if candidatas.isEmpty { candidatas = [nota] }
        let custo = { (c: Double) in abs(c - alvo) + (piso > 0 && c < Double(piso) ? 6 : 0) }
        return candidatas.dropFirst().reduce(candidatas[0]) { custo($1) < custo($0) ? $1 : $0 }
    }.sorted()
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

@Suite("F-GROOVE-SIMBOLICO nos sintes (tarefa 47.2)", .serialized)
struct GrooveDosSintesTests {
    @Test("o piso: Fá3 com o baixo tocando na seção, nenhum sem ele; com piso 0, a condução de sempre")
    func piso() throws {
        #expect(try toque(plano(secao(sintes: [camada()])), compasso: 0).piso == 53)
        #expect(try toque(plano(secao(sintes: [camada()], baixo: false)), compasso: 0).piso == 0)
        var soPausas = secao(sintes: [camada()])
        soPausas.baixo.padrao = "................"
        #expect(try toque(plano(soPausas), compasso: 0).piso == 0, "padrão sem batida é baixo calado")
        let p = plano(secao(sintes: [camada(oitava: -1)]))
        let anterior: [Double] = [40, 44, 47]
        #expect(try conduzidas(p, compasso: 1, anterior: anterior, piso: 0) == conducaoEsperada(try semConducao(p, compasso: 1), anterior: anterior,
                                                                                                    oitava: -1, piso: 0))
    }

    @Test("propriedade: em 300 acordes sorteados, a condução com o piso é a nota mais perto do acorde anterior com 6 semitons a mais abaixo de Fá3")
    func conducaoComOPiso() throws {
        var g = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let oitava = Int.random(in: -1...1, using: &g)
            let voicing = Bool.random(using: &g) ? Voicing.triade : .setima
            let grau = Int.random(in: 1...7, using: &g)
            let p = plano(secao(sintes: [camada(graus: [grau], oitava: oitava, voicing: voicing)]))
            let anterior = (0..<3).map { _ in Double(Int.random(in: (36 + 12 * oitava)...(72 + 12 * oitava), using: &g)) }
            let crus = try semConducao(p, compasso: 0)
            let com = try conduzidas(p, compasso: 0, anterior: anterior, piso: 53)
            #expect(com == conducaoEsperada(crus, anterior: anterior, oitava: oitava, piso: 53), "grau \(grau), oitava \(oitava), \(anterior)")
            #expect(try conduzidas(p, compasso: 0, anterior: anterior, piso: 0) == conducaoEsperada(crus, anterior: anterior, oitava: oitava, piso: 0))
        }
        // um caso que o piso muda: a média do anterior em Fá3 e o acorde de Dó maior; sem piso, o Dó vai a Dó3 (5 semitons abaixo, contra 7
        // acima); com ele, Dó3 custa 11 e o Dó sobe a Dó4. O Mi fica em Mi3 (1 + 6 = 7, contra 11 em Mi4)
        let p = plano(secao(sintes: [camada(graus: [1])]))
        let anterior: [Double] = [51, 53, 55]
        #expect(try conduzidas(p, compasso: 0, anterior: anterior, piso: 0) == [48, 52, 55])
        #expect(try conduzidas(p, compasso: 0, anterior: anterior, piso: 53) == [52, 55, 60])
    }

    @Test("a dobra: só nos acordes, na segunda metade das seções de 16 compassos ou mais, com variacao de 0,6 ou mais, a mais aguda uma oitava acima")
    func dobra() throws {
        let comVariacao: JSONValor = ["variacao": 0.7]
        let p = plano(secao(sintes: [camada(), camada(.pluck, papel: .arpejo), camada(.piano, papel: .melodia)], groove: comVariacao))
        for k in 0..<16 {
            let t = try toque(p, compasso: k)
            if k >= 8 {
                let maisAguda = try #require(t.conduzidas.max())
                #expect(t.notas == t.conduzidas + [maisAguda + 12], "compasso \(k + 1): \(t.notas)")
            } else {
                #expect(t.notas == t.conduzidas, "compasso \(k + 1)")
            }
            #expect(try toque(p, camada: 1, compasso: k).notas.count == 1, "o arpejo não dobra")
            #expect(try toque(p, camada: 2, compasso: k).notas.count == 1, "a melodia não dobra")
        }
        for s in [secao(sintes: [camada()], groove: ["variacao": 0.59]), secao(sintes: [camada()]),
                  secao(compassos: 8, sintes: [camada()], groove: comVariacao)] {
            for k in 0..<s.compassos {
                let t = try toque(plano(s), compasso: k)
                #expect(t.notas == t.conduzidas, "\(s.compassos) compassos, compasso \(k + 1)")
            }
        }
        // a dobra nunca passa de Mi6: na oitava de cima, só os acordes com a mais aguda até Mi5 dobram
        let alta = plano(secao(sintes: [camada(oitava: 1)], groove: ["variacao": 1.0]))
        for k in 8..<16 {
            let t = try toque(alta, compasso: k)
            let maisAguda = try #require(t.conduzidas.max())
            #expect(t.notas == (maisAguda + 12 <= 88 ? t.conduzidas + [maisAguda + 12] : t.conduzidas), "compasso \(k + 1): \(t.notas)")
        }
    }

    @Test("o micro-timing: o arpejo sai da grade em até humanizar × 6 ms, de toque em toque; os acordes e a melodia ficam nela; humanizar 0 não mexe")
    func microTiming() throws {
        let p = plano(secao(sintes: [camada(), camada(.pluck, papel: .arpejo), camada(.piano, papel: .melodia)], groove: ["humanizar": 1.0]))
        var atrasos: [Double] = []
        for k in 0..<4 {
            for passo in stride(from: 0, to: 16, by: 2) {
                let t = try toque(p, camada: 1, compasso: k, passo: passo)
                #expect(abs(t.atraso) <= 0.006 + 1e-12)
                atrasos.append(t.atraso)
                #expect(try toque(p, camada: 1, compasso: k, passo: passo).atraso == t.atraso, "o mesmo sorteio")
                #expect(try toque(p, camada: 0, compasso: k, passo: passo).atraso == 0)
                #expect(try toque(p, camada: 2, compasso: k, passo: passo).atraso == 0)
            }
        }
        #expect(Set(atrasos).count > atrasos.count / 2 && atrasos.contains { $0 < 0 } && atrasos.contains { $0 > 0 })
        let reto = plano(secao(sintes: [camada(.pluck, papel: .arpejo)], groove: ["humanizar": 0.0]))
        for passo in [0, 2, 6] { #expect(try toque(reto, compasso: 1, passo: passo).atraso == 0) }
        let metade = plano(secao(sintes: [camada(), camada(.pluck, papel: .arpejo)], groove: ["humanizar": 0.5]))
        for passo in [0, 2, 6] {
            #expect(abs(try toque(metade, camada: 1, compasso: 2, passo: passo).atraso - 0.5 * (try toque(p, camada: 1, compasso: 2, passo: passo).atraso)) < 1e-15)
        }
    }

    @Test("o render e o MIDI: com a flag, os sintes mudam e dois renders são iguais; no MIDI, a dobra nos acordes da segunda metade e os arpejos a até 6 ms da grade")
    func renderEMidi() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let p = plano(secao(sintes: [camada(), camada(.pluck, papel: .arpejo)], groove: ["variacao": 0.7, "humanizar": 1.0]))
        let sem = try await musica.impressao(p), com = try await musica.impressao(p, flags: flag)
        #expect(com.flagsEfetivas == ["F-GROOVE-SIMBOLICO"] && com.avisos.isEmpty, "\(com.avisos)")
        #expect(com.audio["sintes"] != sem.audio["sintes"])
        #expect(try await musica.impressao(p, flags: flag).audio == com.audio)

        func exportar(_ flags: Set<FlagDoMotor.ID>) async throws -> Data {
            let destino = FileManager.default.temporaryDirectory.appendingPathComponent("groove-sintes-\(UUID().uuidString).mid")
            defer { try? FileManager.default.removeItem(at: destino) }
            try await musica.motor.exportarMIDI(analise: musica.analise, plano: p, destino: destino, flags: flags)
            return try Data(contentsOf: destino)
        }
        let midiSem = try await exportar([]), midiCom = try await exportar(flag)
        let ticksPorCompasso = 1920
        func porToque(_ notas: [(tick: Int, nota: Int)]) -> [Int: [Int]] { Dictionary(grouping: notas, by: \.tick).mapValues { $0.map(\.nota).sorted() } }
        let acordesSem = porToque(notasDoMIDI(midiSem, faixa: "Supersaw")), acordesCom = porToque(notasDoMIDI(midiCom, faixa: "Supersaw"))
        #expect(Set(acordesCom.keys) == Set(acordesSem.keys), "os acordes ficam na grade")
        for (tick, notas) in acordesCom {
            let dobrado = tick / ticksPorCompasso >= 8
            let semADobra = dobrado ? Array(notas.dropLast()) : notas
            #expect(semADobra.count == 3, "tick \(tick): \(notas)")
            if dobrado { #expect(notas.last == (semADobra.last ?? 0) + 12, "tick \(tick): \(notas)") }
        }
        let arpejoSem = notasDoMIDI(midiSem, faixa: "Pluck"), arpejoCom = notasDoMIDI(midiCom, faixa: "Pluck")
        #expect(arpejoSem.count == arpejoCom.count && arpejoSem.map(\.nota) == arpejoCom.map(\.nota))
        let desvios = zip(arpejoSem, arpejoCom).map { $1.tick - $0.tick }
        #expect(desvios.allSatisfy { abs($0) <= 6 }, "6 ms a 124 BPM são 5,95 ticks: \(desvios.filter { abs($0) > 6 })")
        #expect(desvios.contains { $0 != 0 })
    }
}
