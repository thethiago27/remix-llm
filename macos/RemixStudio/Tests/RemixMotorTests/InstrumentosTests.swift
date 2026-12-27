import Foundation
import Testing
@testable import RemixCore

/// Uma parte de baixo com as notas dadas, em pulsos.
private func parte(_ timbre: String, tipo: TipoDeInstrumento = .baixo, _ notas: [NotaMusical], macros: [String: Double] = [:], compassos: Int = 2,
                   envelopes: [EnvelopeDaParte] = [], semente: UInt64 = 7) -> ParteGerada {
    ParteGerada(secao: 0, tipo: tipo, timbre: timbre, estilo: "house", volume: 1, notas: notas, envelopes: envelopes, macros: macros,
                sementeDoToque: semente, fimMusical: compassos * Pulso.compasso)
}

private func nota(_ altura: Int, em inicio: Int = 0, dura duracao: Int = 1920, forca: Double = 0.8, _ articulacao: Articulacao = .normal) -> NotaMusical {
    NotaMusical(inicio: inicio, duracao: duracao, altura: altura, forca: forca, articulacao: articulacao)
}

/// A fundamental perto de `esperada`: o pico da soma de 5 harmônicos por Goertzel, com passo de 0,5 cent.
private func desvioEmCents(_ x: [Float], taxa: Double, esperada: Double, faixa: Double = 40) -> Double {
    func energia(_ hz: Double) -> Double {
        (1...5).reduce(0.0) { soma, h in
            let w = 2 * Double.pi * hz * Double(h) / taxa
            var re = 0.0, im = 0.0
            for (i, v) in x.enumerated() {
                let janela = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(x.count - 1))
                re += Double(v) * janela * cos(w * Double(i))
                im += Double(v) * janela * sin(w * Double(i))
            }
            return soma + (re * re + im * im).squareRoot()
        }
    }
    func melhor(_ centro: Double, _ alcance: Double, _ passo: Double) -> Double {
        stride(from: centro - alcance, through: centro + alcance, by: passo).max { energia(esperada * exp2($0 / 1200)) < energia(esperada * exp2($1 / 1200)) }!
    }
    return melhor(melhor(0, faixa, 8), 8, 1)
}

private func rms(_ x: ArraySlice<Float>) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot() }

@Suite("Instrumentos do motor (ABI 17)")
struct InstrumentosDoMotorTests {
    @Test("a F-INSTRUMENTOS é fixa, com os campos do plano dela nos dois catálogos")
    func flag() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-INSTRUMENTOS" })
        #expect(flag.estado == .padraoDoV2 && flag.busesAlterados == ["bateria", "baixo", "sintes", "master"])
        #expect(CampoDoFormato2.catalogo.filter { $0.flag == flag.id }.map(\.nome) == ["instrumentos", "memento"])
    }

    @Test("o baixo sai afinado em toda a tessitura", arguments: ["sintetizador", "eletrico"], [28, 33, 38, 43, 47, 52])
    func afinacao(timbre: String, altura: Int) async throws {
        let audio = try await MotorNativo.tocar(parte(timbre, [nota(altura)]), bpm: 120)
        let trecho = Array(audio.copiarCanal(0)[15_000..<48_000].enumerated().filter { $0.offset % 6 == 0 }.map(\.element))
        let cents = desvioEmCents(trecho, taxa: audio.taxa / 6, esperada: 440 * exp2(Double(altura - 69) / 12))
        #expect(abs(cents) <= 4, "\(timbre) na nota \(altura): \(cents) cents")
    }

    @Test("o mesmo pedido dá as mesmas amostras, e outra semente muda só o toque", arguments: ["sintetizador", "eletrico"])
    func determinismo(timbre: String) async throws {
        let notas = (0..<8).map { nota(33 + $0 % 3 * 5, em: $0 * 480, dura: 400) }
        async let a = MotorNativo.tocar(parte(timbre, notas), bpm: 124), b = MotorNativo.tocar(parte(timbre, notas), bpm: 124)
        async let c = MotorNativo.tocar(parte(timbre, notas, semente: 8), bpm: 124)
        let (x, y, z) = try await (a, b, c)
        #expect(x.copiarCanal(0) == y.copiarCanal(0) && x.copiarCanal(0) != z.copiarCanal(0))
        #expect(abs(rms(x.copiarCanal(0)[...]) / rms(z.copiarCanal(0)[...]) - 1) < 0.15)
    }

    @Test("sem estalo, nível parado nem amostra inválida, com macros nos extremos e notas emendadas de todo jeito", arguments: ["sintetizador", "eletrico"])
    func semDefeitos(timbre: String) async throws {
        let jeitos = Articulacao.allCases
        let notas = (0..<32).map { nota(28 + ($0 * 7) % 22, em: $0 * 120, dura: $0 % 3 == 0 ? 60 : 120, forca: 0.3 + 0.7 * Double($0 % 4) / 3, jeitos[$0 % jeitos.count]) }
        let nomes = ["corte", "ressonancia", "envelope", "queda", "sub", "sujeira", "forma", "sustento", "mergulho", "largura", "brilho", "tom", "palheta", "ruidos"]
        for extremo in [0.0, 1.0] {
            let brilho = EnvelopeDaParte(alvo: .brilho, pontos: [.init(pulso: 0, valor: 0), .init(pulso: 3840, valor: 1)])
            let audio = try await MotorNativo.tocar(parte(timbre, notas, macros: Dictionary(uniqueKeysWithValues: nomes.map { ($0, extremo) }), envelopes: [brilho]), bpm: 124)
            let x = audio.copiarCanal(0)
            #expect(x.allSatisfy(\.isFinite) && x.allSatisfy { abs($0) < 1 })
            #expect(abs(x.reduce(0.0) { $0 + Double($1) } / Double(x.count)) < 0.002, "nível parado")
            #expect(rms(x[...]) > 0.01)
            #expect(x.last! == 0 || abs(x.last!) < 1e-4)
        }
    }

    @Test("repetir a nota, ligar e trocar no meio da cauda não estala: o agudo do ataque não passa do que o timbre escuro tem", arguments: ["sintetizador", "eletrico"])
    func semEstalo(timbre: String) async throws {
        let macros = ["corte": 0.0, "envelope": 0, "ressonancia": 0, "sujeira": 0, "brilho": 0, "tom": 0, "ruidos": 0, "sub": 1]
        let notas = (0..<16).map { nota([36, 36, 43, 31][$0 % 4], em: $0 * 240, dura: [240, 200, 240, 260][$0 % 4], $0 % 4 == 2 ? .ligada : .normal) }
        let x = try await MotorNativo.tocar(parte(timbre, notas, macros: macros), bpm: 130).copiarCanal(0)
        // a terceira diferença deixa passar só o que muda depressa demais para um baixo escuro
        let agudo = (3..<x.count).map { abs(Double(x[$0]) - 3 * Double(x[$0 - 1]) + 3 * Double(x[$0 - 2]) - Double(x[$0 - 3])) }.max()!
        #expect(agudo < 0.004, "\(agudo)")
    }

    @Test("a nota para no fim dela, e nada soa depois da cauda")
    func soltura() async throws {
        for timbre in ["sintetizador", "eletrico"] {
            let x = try await MotorNativo.tocar(parte(timbre, [nota(36, dura: 480)]), bpm: 120).copiarCanal(0)
            let tocando = rms(x[4_410..<20_000]), depois = rms(x[33_000..<60_000])
            #expect(depois < tocando * 0.03, "\(timbre): \(depois / tocando)")
        }
    }

    @Test("a serra não dobra para dentro do audível: o que não é harmônico fica 50 dB abaixo")
    func semAliasing() async throws {
        let macros = ["corte": 1.0, "envelope": 1, "ressonancia": 0, "sujeira": 0, "largura": 0, "sub": 0, "sustento": 1]
        let audio = try await MotorNativo.tocar(parte("sintetizador", [nota(50)], macros: macros), bpm: 120)
        let x = Array(audio.copiarCanal(0)[20_000..<52_768]), hz = 440 * exp2(Double(50 - 69) / 12)
        func nivel(_ f: Double) -> Double {
            var re = 0.0, im = 0.0
            for (i, v) in x.enumerated() {
                let t = Double(i) / Double(x.count - 1), janela = 0.36 - 0.49 * cos(2 * .pi * t) + 0.14 * cos(4 * .pi * t) - 0.01 * cos(6 * .pi * t)
                re += Double(v) * janela * cos(2 * .pi * f * Double(i) / audio.taxa)
                im += Double(v) * janela * sin(2 * .pi * f * Double(i) / audio.taxa)
            }
            return (re * re + im * im).squareRoot()
        }
        let fundamental = nivel(hz)
        // entre os harmônicos, de 1 a 12 kHz
        for h in stride(from: 7.5, to: 80, by: 6) { #expect(20 * log10(nivel(hz * h) / fundamental) < -50, "a \(Int(hz * h)) Hz") }
    }

    @Test("pedido ruim é erro de entrada, e o cancelamento para no meio")
    func erros() async throws {
        await #expect(throws: ErroDoMotor.self) { try await MotorNativo.tocar(parte("tuba", [nota(36)]), bpm: 120) }
        await #expect(throws: ErroDoMotor.self) { try await MotorNativo.tocar(parte("eletrico", [nota(36, em: 960), nota(38, em: 0)]), bpm: 120) }
        let longa = Task { try await MotorNativo.tocar(parte("eletrico", (0..<400).map { nota(36, em: $0 * 1920, dura: 1920) }, compassos: 400), bpm: 120) }
        try await Task.sleep(for: .milliseconds(30))
        longa.cancel()
        await #expect(throws: CancellationError.self) { _ = try await longa.value }
    }

    @Test("no render, a parte soa no bus dela, na seção dela; sem a flag ou sem partes, os bits são os de sempre")
    func noRender() async throws {
        let voz = try AudioNativo.construir(canais: 2, amostras: 16 * 44_100, taxa: 44_100) { _, x in
            for i in x.indices { x[i] = 0.2 * sin(Float(i) * 0.04) }
        }
        let analise = try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 9, "modo": "menor"], "inicios_compasso": [0.0, 2.0, 4.0, 6.0, 8.0],
            "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 1.0]],
            "duracao": 8.0, "notas_baixo": [9, 9, 5, 5], "acordes": [[9, "menor"], [9, "menor"], [5, "maior"], [5, "maior"]],
        ])
        var plano = Plano(bpm: 120, secoes: [SecaoDoPlano(nome: "intro", compassos: 2), SecaoDoPlano(nome: "drop", compassos: 4)])
        for i in 0...1 { plano.secoes[i].fonte = "S1"; plano.secoes[i].vocal = .normal }
        let motor = MotorNativo(threads: 2, cacheDeCompassosMB: 32), stems = StemsDoRender(vocal: voz)
        func render(_ plano: Plano, _ stems: StemsDoRender, flags: Set<FlagDoMotor.ID>) async throws -> ResultadoDoRender {
            try await motor.renderizar(analise: analise, plano: plano, stems: stems, opcoes: OpcoesDeRender(buses: ["baixo"], flags: flags))
        }
        let limpo = try await render(plano, stems, flags: [])
        #expect(try await render(plano, stems, flags: ["F-INSTRUMENTOS"]).master.copiarCanal(0) == limpo.master.copiarCanal(0))

        var comBaixo = plano
        comBaixo.secoes[1].instrumentos = [InstrumentoDoPlano(tipo: .baixo)]
        let sessao = SessaoDeInstrumentos(stems: stems, analise: analise, detalhes: nil)
        let comPartes = try await sessao.aplicar(em: stems, plano: comBaixo)
        #expect(comPartes.partes.map(\.secao) == [1])
        let tocado = try await render(comBaixo, comPartes, flags: ["F-INSTRUMENTOS"])
        let bus = try #require(tocado.buses["baixo"]).copiarCanal(0)
        #expect(rms(bus[0..<170_000]) == 0 && rms(bus[180_000..<520_000]) > 0.01)
        #expect(try await render(comBaixo, comPartes, flags: []).master.copiarCanal(0) == limpo.master.copiarCanal(0))
    }
}

@Suite("Instrumentos no MIDI do job")
struct InstrumentosNoMIDITests {
    @Test("o arranjo.mid do motor ganha a faixa do músico ou, sem músicos, as de sugestão", arguments: [true, false])
    func arranjo(comMusico: Bool) async throws {
        let acordes = [Acorde(tonica: 9, qualidade: .menor), Acorde(tonica: 5, qualidade: .maior)]
        let analise = Analise(bpm: 120, tonalidade: Tonalidade(tonica: 9, modo: .menor), iniciosCompasso: (0...4).map { Double($0) * 2 },
                              secoes: [Secao(id: "S1", rotulo: "a", compassoInicio: 0, compassos: 4, energia: 0.6, vocal: 0.8)], duracao: 8,
                              notasBaixo: [9, 5, 9, 5], acordes: (0..<4).map { acordes[$0 % 2] })
        var plano = Plano(bpm: 124, secoes: [SecaoDoPlano(nome: "drop", compassos: 4)])
        plano.secoes[0].fonte = "S1"
        if comMusico { plano.secoes[0].instrumentos = [InstrumentoDoPlano(tipo: .baixo)] }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("instrumentos-\(UUID().uuidString).mid")
        defer { try? FileManager.default.removeItem(at: url) }
        try await MotorNativo(threads: 1, cacheDeCompassosMB: 32).exportarMIDI(analise: analise, plano: plano, destino: url)
        func faixas() throws -> Int { let d = try Data(contentsOf: url); return Int(d[10]) << 8 | Int(d[11]) }
        let antes = try faixas()
        let voz = try AudioNativo.construir(canais: 2, amostras: 8 * 44_100, taxa: 44_100) { _, x in for i in x.indices { x[i] = 0.1 * sin(Float(i) * 0.05) } }
        try Pipeline.acrescentarInstrumentos(SessaoDeInstrumentos(voz: voz, bateria: nil, analise: analise, detalhes: nil), plano: plano, aoMIDI: url)
        #expect(try faixas() == antes + (comMusico ? 1 : 2))
    }
}

@Suite("Instrumentos no plano")
struct InstrumentosNoPlanoTests {
    private func erros(_ instrumentos: JSONValor) -> [String] { CampoDoFormato2.instrumentos.validar(instrumentos, ObjetoJSON(), "Seção 1") }

    @Test("o validador aceita o campo certo e explica cada erro")
    func validador() {
        #expect(erros([["tipo": "baixo", "timbre": "eletrico", "estilo": "funk", "complexidade": 0, "intensidade": 100, "viradas": 50, "segue": "voz",
                        "volume": 0.8, "memento": ["baixo": 2, "toque": 1]]]).isEmpty)
        // só entra no plano o que o motor já toca
        for tipo in TipoDeInstrumento.allCases { #expect(erros([["tipo": .texto(tipo.rawValue)]]).isEmpty == TipoDeInstrumento.disponiveis.contains(tipo)) }
        #expect(erros("baixo").count == 1 && erros([["tipo": "tuba"]]).count == 1)
        #expect(erros([["tipo": "baixo"], ["tipo": "baixo"]]).count == 1)
        #expect(erros([["tipo": "baixo", "timbre": "clavinete"]]).count == 1 && erros([["tipo": "baixo", "notas": [36]]]).count == 1)
        #expect(erros([["tipo": "baixo", "complexidade": 101, "intensidade": 1.5, "volume": 3, "segue": "eu", "memento": ["teclas": 1]]]).count == 5)
        #expect(CampoDoFormato2.memento.validar(["baixo": 1, "viradas": 0], ObjetoJSON(), "").isEmpty)
        #expect(CampoDoFormato2.memento.validar(["tuba": 1, "baixo": -1], ObjetoJSON(), "").count == 2)
    }

    @Test("o instrumento e o memento vão ao JSON e voltam iguais, e o plano sem eles não muda")
    func idaEVolta() throws {
        var plano = Plano(bpm: 124, secoes: [SecaoDoPlano(nome: "drop", compassos: 8)])
        let antes = plano.paraDict()
        var baixo = InstrumentoDoPlano(tipo: .baixo)
        baixo.timbre = "eletrico"
        baixo.complexidade = 70
        baixo.segue = .voz
        baixo.volume = 0.9
        baixo.memento = MementoDeSementes([.baixo: 4])
        plano.secoes[0].instrumentos = [baixo, InstrumentoDoPlano(tipo: .pad)]
        plano.memento = MementoDeSementes([.viradas: 1])
        let lido = try Plano(json: plano.paraDict())
        #expect(lido == plano && lido.secoes[0].instrumentos == [baixo, InstrumentoDoPlano(tipo: .pad)] && lido.memento[.viradas] == 1)
        plano.secoes[0].instrumentos = []
        plano.memento = MementoDeSementes()
        #expect(plano.paraDict() == antes)
    }
}
