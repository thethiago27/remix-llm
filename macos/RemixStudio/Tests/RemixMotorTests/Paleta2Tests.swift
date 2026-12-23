import CryptoKit
import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 46.8 (design de 08/12/2026, seção 5.3, D23) e extensão guitarra: a F-PALETA-2, a segunda paleta do motor. Os sintes `pad`, `stab`, `lead`, `acid`, `sino`
// e o baixo `reese` (46.8a) não têm referência externa: a fixture de cada um é a impressão (SHA-256) da saída de hoje, mais as características do
// timbre que o design pede (o pad lento, o stab curto, o lead e o acid monofônicos, o glide do lead, o acento do acid, o sino que decai). Os
// efeitos (46.8b) mudam os buses deles e nenhum fora do que a flag declara, e cada um é medido no áudio: o downlifter desce, o prato reverso
// cresce, a fita desacelera, o eco soa depois da seção e o gate cala a segunda metade de cada semicolcheia. Ajustar um timbre pelo ouvido (46.9)
// muda a impressão de propósito. A flag não muda nenhum render por si: um plano sem a paleta 2 sai igual, bit a bit, com e sem ela; sem a flag,
// um plano que usa a paleta 2 é ErroDeEntrada, no render e no MIDI.

private let flag: Set<FlagDoMotor.ID> = ["F-PALETA-2"]
private let paleta2 = ["pad", "stab", "lead", "acid", "sino", "guitarra"]

private func tocar(_ instrumento: String, _ notas: [Double], n: Int = 44100, anterior: Double? = nil, acento: Bool? = nil) throws -> [[Float]] {
    var parametros = #"{"instrumento": "\#(instrumento)", "notas": \#(listaJSON(notas)), "n": \#(n)"#
    if let anterior { parametros += #", "anterior": \#(anterior)"# }
    if let acento { parametros += #", "acento": \#(acento)"# }
    return try diagnosticarAudio("sintese_tocar_paleta_2", parametros + "}")
}

private func reese(_ midi: Int, n: Int = 44100, desvio: Double = 0) throws -> [Float] {
    try diagnosticarAudio("sintese_reese", #"{"midi": \#(midi), "n": \#(n), "desvio_semitons": \#(desvio)}"#)[0]
}

private func baixoEletrico(_ midi: Int, n: Int = 44100, desvio: Double = 0) throws -> [Float] {
    try diagnosticarAudio("sintese_baixo_eletrico", #"{"midi": \#(midi), "n": \#(n), "desvio_semitons": \#(desvio)}"#)[0]
}

private func rms(_ x: [Float], _ faixa: Range<Int>) -> Double {
    let trecho = x[faixa.clamped(to: x.indices)]
    return (trecho.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(trecho.count, 1))).squareRoot()
}

/// A razão entre a energia da diferença de amostras vizinhas e a do sinal: cresce com o agudo (o filtro mais aberto).
private func brilho(_ x: [Float], _ faixa: Range<Int>) -> Double {
    var diferenca = 0.0, sinal = 0.0
    for i in faixa.dropFirst() {
        let d = Double(x[i]) - Double(x[i - 1])
        diferenca += d * d
        sinal += Double(x[i]) * Double(x[i])
    }
    return diferenca / max(sinal, 1e-30)
}

private func cruzamentosPorZero(_ x: [Float], _ faixa: Range<Int>) -> Int {
    faixa.dropFirst().filter { (x[$0 - 1] < 0) != (x[$0] < 0) }.count
}

private func sha256(_ canais: [[Float]]) -> String {
    var hash = SHA256()
    hash.update(data: Data("\(canais.count)x\(canais.first?.count ?? 0)".utf8))
    for canal in canais { canal.withUnsafeBytes { hash.update(bufferPointer: $0) } }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

/// Um drop de 4 compassos com a voz, a bateria, o baixo (`timbre`) e uma camada de acordes (`instrumento`).
private func plano(_ instrumento: Instrumento = .supersaw, baixo timbre: TimbreDoBaixo = .sintetizado, kit: Kit = .house) -> Plano {
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.fonte = "S2"
    drop.vocal = .normal
    drop.kick = "x...x...x...x..."
    drop.hat = "..x...x...x...x."
    drop.baixo.padrao = "x.x.x.x.x.x.x.x."
    drop.baixo.timbre = timbre
    var camada = Sinte(instrumento: instrumento)
    camada.padrao = "x..x..x.x..x..o."
    drop.sintes = [camada]
    var plano = Plano(bpm: 124, secoes: [drop])
    plano.kit = kit
    return plano
}

@Suite("F-PALETA-2 (tarefa 46.8)", .serialized)
struct Paleta2Tests {
    @Test("a F-PALETA-2 está no catálogo do motor: sintoma 5, os buses onde os valores novos agem (todos os do render, o midi e o master), fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-PALETA-2" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-PALETA-2", sintomas: [5],
                                       busesAlterados: ["sintes", "baixo", "harmonia", "fx", "vocal", "bateria", "chops", "midi", "master"], estado: .padraoDoV2))
        #expect(Efeito.allCases.filter(\.daPaleta2).map(\.rawValue) == ["downlifter", "prato_reverso", "parada_de_fita", "eco_no_vocal", "gate_ritmico"])
        #expect(Efeito.paleta1.map(\.rawValue) == LimitesDoPlano.efeitos)
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
        #expect(Instrumento.allCases.filter(\.daPaleta2).map(\.rawValue) == paleta2, "os sintes novos ficam no fim do enum, na ordem do design")
        #expect(Instrumento.paleta1.map(\.rawValue) == LimitesDoPlano.instrumentos && TimbreDoBaixo.paleta1.map(\.rawValue) == LimitesDoPlano.timbresDoBaixo)
        #expect(TimbreDoBaixo.allCases.filter(\.daPaleta2) == [.reese, .baixoEletrico])
    }

    @Test("cada sinte da paleta 2: estéreo, n amostras, finito, com som e sem estourar, e os mesmos bits em duas chamadas",
          arguments: paleta2, [[60.0], [60, 64, 67], [36], [84, 88]])
    func formaDoSom(instrumento: String, notas: [Double]) throws {
        let n = 30000
        let som = try tocar(instrumento, notas, n: n)
        let onde = "\(instrumento) \(notas)"
        #expect(som.count == 2 && som.allSatisfy { $0.count == n }, "\(onde): estéreo de \(n) amostras")
        let pico = som.flatMap { $0 }.reduce(Float(0)) { max($0, abs($1)) }
        #expect(som.allSatisfy { $0.allSatisfy(\.isFinite) }, "\(onde): amostra não finita")
        #expect(pico > 0.05 && pico <= 1.5, "\(onde): pico \(pico)")
        #expect(try tocar(instrumento, notas, n: n) == som, "\(onde): não é determinístico")
        #expect(try tocar(instrumento, [], n: n) == [[Float]](repeating: [Float](repeating: 0, count: n), count: 2), "\(onde): sem notas, silêncio")
    }

    @Test("o timbre: o pad entra devagar, o stab e o sino somem, o lead e o acid tocam só a nota mais aguda, o lead desliza da nota anterior e o acento abre o acid")
    func timbre() throws {
        let pad = try tocar("pad", [60, 64, 67])[0]
        #expect(rms(pad, 0..<2205) < 0.3 * rms(pad, 17640..<22050), "pad: \(rms(pad, 0..<2205)) no começo, \(rms(pad, 17640..<22050)) em 0,4 s")
        let stab = try tocar("stab", [60, 64, 67])[0]
        #expect(rms(stab, 17640..<22050) < 0.15 * rms(stab, 0..<2205), "stab: \(rms(stab, 0..<2205)) no começo, \(rms(stab, 17640..<22050)) em 0,4 s")
        let sino = try tocar("sino", [72])[0]
        #expect(rms(sino, 35280..<44100) < 0.2 * rms(sino, 0..<8820), "sino: \(rms(sino, 0..<8820)) no começo, \(rms(sino, 35280..<44100)) no fim")
        for mono in ["lead", "acid"] {
            #expect(try tocar(mono, [60, 64, 67]) == tocar(mono, [67]), "\(mono): o acorde não é a nota mais aguda")
        }
        let semGlide = try tocar("lead", [72])[0], comGlide = try tocar("lead", [72], anterior: 60)[0]
        #expect(try tocar("lead", [72], anterior: -1)[0] == semGlide, "lead: anterior negativa não é sem glide")
        let antes = cruzamentosPorZero(semGlide, 0..<1323), deslizando = cruzamentosPorZero(comGlide, 0..<1323)
        #expect(deslizando < antes, "lead: \(deslizando) cruzamentos nos 30 ms do glide de 60 para 72, \(antes) sem glide")
        let forte = try tocar("acid", [48], acento: true)[0], fraco = try tocar("acid", [48], acento: false)[0]
        #expect(brilho(forte, 0..<4410) > brilho(fraco, 0..<4410), "acid: brilho \(brilho(forte, 0..<4410)) com acento, \(brilho(fraco, 0..<4410)) sem")
        print("PALETA-2 timbre: pad \(rms(pad, 0..<2205)) → \(rms(pad, 17640..<22050)); stab \(rms(stab, 0..<2205)) → \(rms(stab, 17640..<22050)); lead \(antes) → \(deslizando) cruzamentos; acid \(brilho(fraco, 0..<4410)) → \(brilho(forte, 0..<4410))")
    }

    @Test("guitarra punk: ataque rápido, som estéreo saturado, acorde reproduzível e cauda controlada")
    func guitarraPunk() throws {
        let n = 30000
        let acorde = try tocar("guitarra", [40, 47, 52], n: n)
        #expect(acorde.count == 2 && acorde.allSatisfy { $0.count == n })
        #expect(acorde.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(try tocar("guitarra", [40, 47, 52], n: n) == acorde, "o timbre precisa ser determinístico")
        let pico = acorde.flatMap { $0 }.reduce(Float(0)) { max($0, abs($1)) }
        #expect(pico > 0.1 && pico < 1.5, "pico do power chord: \(pico)")
        let single = try tocar("guitarra", [52], n: n)[0]
        #expect(rms(single, 0..<2205) > 0.15 * rms(single, 17640..<22050), "ataque não pode sumir antes da sustentação")
        #expect(rms(single, 26460..<n) < rms(single, 17640..<22050), "a soltura deve reduzir a cauda")
    }

    @Test("o reese: mono, n amostras, finito, pico até 0,8, determinístico, e sobe com o desvio da afinação")
    func baixoReese() throws {
        let n = 30000
        let som = try reese(36, n: n)
        let pico = som.reduce(Float(0)) { max($0, abs($1)) }
        #expect(som.count == n && som.allSatisfy(\.isFinite) && pico > 0.1 && pico <= 0.8, "pico \(pico)")
        #expect(try reese(36, n: n) == som)
        #expect(try reese(36, n: n, desvio: 0.5) != som)
        #expect(try diagnosticarAudio("sintese_reese", #"{"midi": 36, "n": 0}"#) == [[]])
    }

    @Test("o kit rock: kick, caixa, chimbal e crash sintéticos, determinísticos e com durações próprias")
    func kitRock() throws {
        func tocar(_ peca: String) throws -> [Float] {
            try diagnosticarAudio("sintese_kit", #"{"estilo":"rock","som":"\#(peca)"}"#)[0]
        }
        let kick = try tocar("kick"), caixa = try tocar("clap"), chimbal = try tocar("hat"), crash = try tocar("perc")
        let amostras = [kick, caixa, chimbal, crash]
        #expect(amostras.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isFinite) })
        #expect(amostras.allSatisfy { $0.contains(where: { abs($0) > 0.01 }) }, "kit sem som")
        #expect([kick.count, caixa.count, chimbal.count, crash.count] == [Int]([13230, 10584, 3307, 24255]))
        let kickRepetido = try tocar("kick"), caixaRepetida = try tocar("clap"), chimbalRepetido = try tocar("hat"), crashRepetido = try tocar("perc")
        #expect(kickRepetido == kick && caixaRepetida == caixa && chimbalRepetido == chimbal && crashRepetido == crash,
                "as sementes do kit rock têm que ser fixas")
    }

    @Test("o baixo elétrico: nota mono com ataque definido, sustain, soltura e determinismo")
    func baixoEletricoSintese() throws {
        let n = 30000
        let nota = try baixoEletrico(36, n: n)
        #expect(nota.count == n && nota.allSatisfy(\.isFinite))
        #expect(try baixoEletrico(36, n: n) == nota)
        #expect(try baixoEletrico(36, n: n, desvio: 0.5) != nota)
        let ataque = rms(nota, 0..<2205), corpo = rms(nota, 8820..<17640), cauda = rms(nota, 26460..<n)
        #expect(ataque > 0.15 * corpo && corpo > 0.02 && cauda < corpo, "ataque \(ataque), corpo \(corpo), cauda \(cauda)")
    }

    @Test("as fixtures: a impressão de cada sinte num acorde, do reese e do baixo elétrico numa nota e das peças do kit rock, com os bits de hoje")
    func fixtures() throws {
        let esperadas = ImpressoesDaPaleta2.sintes
        var obtidas: [String: String] = [:]
        for instrumento in paleta2 { obtidas[instrumento] = sha256(try tocar(instrumento, [57, 60, 64], n: 22050, anterior: 52, acento: true)) }
        obtidas["reese"] = sha256([try reese(33, n: 22050)])
        obtidas["baixo_eletrico"] = sha256([try baixoEletrico(33, n: 22050)])
        for peca in ["kick", "clap", "hat", "perc"] {
            obtidas["rock_\(peca)"] = sha256(try diagnosticarAudio("sintese_kit", #"{"estilo": "rock", "som": "\#(peca)"}"#))
        }
        #expect(Set(obtidas.keys) == Set(esperadas.keys), "toda impressão tem fixture e toda fixture é conferida")
        for (nome, sha) in obtidas.sorted(by: { $0.key < $1.key }) {
            print("PALETA-2 fixture \(nome): \(sha)")
            #expect(esperadas[nome] == sha, "\(nome): a impressão mudou (\(sha))")
        }
    }

    @Test("fora da paleta: tocar recusa o pad com a mensagem de sempre, e tocar_paleta_2 recusa o supersaw")
    func foraDaPaleta() throws {
        #expect(throws: (any Error).self) { try diagnosticarAudio("sintese_tocar", #"{"instrumento": "pad", "notas": [60], "n": 100}"#) }
        do {
            _ = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "pad", "notas": [60], "n": 100}"#)
        } catch let erro as ErroDeDiagnostico {
            #expect(erro.mensagem.contains("tocar: instrumento 'pad' desconhecido (use supersaw, pluck, piano ou orgao)."), "\(erro.mensagem)")
        }
        do {
            _ = try tocar("supersaw", [60], n: 100)
            Issue.record("tocar_paleta_2 aceitou o supersaw")
        } catch let erro as ErroDeDiagnostico {
            #expect(erro.mensagem.contains("tocar_paleta_2: instrumento 'supersaw' desconhecido (use pad, stab, lead, acid, sino ou guitarra)."), "\(erro.mensagem)")
        }
    }
}

private func mono(_ audio: AudioNativo?) -> [Double] {
    guard let audio else { return [] }
    var soma = [Double](repeating: 0, count: audio.amostras)
    for c in 0..<audio.canais { audio.comCanal(c) { b in for i in soma.indices { soma[i] += Double(b[i]) } } }
    return soma.map { $0 / Double(audio.canais) }
}

/// As impressões da 46.8 (SHA-256 dos canais e dos floats): cada sinte em lá, dó e mi (57, 60, 64), 22.050 amostras, com o anterior 52 e o
/// acento; o reese em lá 1 (33), 22.050 amostras. Mudam só quando o timbre muda de propósito (o ajuste pelo ouvido da 46.9).
private enum ImpressoesDaPaleta2 {
    static let sintes = [
        "pad": "2ca42dac502ab09fc0740b2ce30280df3c3515c50255999ad75297411ee3a14a",
        "stab": "a00621c091b70c23b19183efa90f78ea82171eea101c7a45fb371d48cd23a07f",
        "lead": "54706a556af9d80b661aeb1578b5a7c481ade51dd6212d6384925be67a8d0482",
        "acid": "d76ad4a9b7c84561b926bf705213540bb7508ed7a16a9ba114f201596fa90f69",
        "sino": "81aa03aed81495607e93c0a57ca8bb92b57a1b5c06dafc8723000efe7d1671dc",
        "reese": "feb5186f660ec7889628330947e265a21748406d5e80721ab362ad2df4fd8db3",
        "guitarra": "b00e0008d50867d4b5e507fd48daee7876f9638e481d11602baf236f48f19349",
        "baixo_eletrico": "88bb646edb032238fa489f9962536dd1267b68d2107580fdcaa79d19a860ae4c",
        "rock_kick": "9d3e26216e2f61eba2358bf5199e50ad386338d15051b6521bb7d183802aedc0",
        "rock_clap": "6fb658982c7607433f5215e18a20a801dee442fabb5d796b14cdf3d12a93b8b4",
        "rock_hat": "94bb5269565730a1426c172f2d3641785f0895f1190b1ef0458c7d354c0bfc65",
        "rock_perc": "00aa40e136bed5d47f2573c64ce30f2bdc4907dcdfc0cf4f1098b98f6c0dd3da",
    ]
}
