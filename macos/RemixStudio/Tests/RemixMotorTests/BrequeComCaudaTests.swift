import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.12 (Componente 12, Modelo 9, Requisitos 36.3, 37.3 e 49.3): a F-BREQUE-COM-CAUDA deixa, no breque, a cauda de um reverb do último
// tempo antes do corte soando em médios e agudos (acima de `L-BREQUE-CAUDA-CORTE-HZ`), no bus `fx`, ou segue `secoes[].breque`. O sintoma é o 5
// da triagem, o drop que não bate; a base é a dos manuais: o corte atua antes do fader, e a cauda do efeito depois dele sobrevive. Que a flag
// sozinha só muda o fx, a voz e o master é a Propriedade 28 (`IsolamentoDasFlagsTests`); que sem ela o campo é ignorado, com o aviso, é a 27.

private let flag: Set<FlagDoMotor.ID> = ["F-BREQUE-COM-CAUDA"]
private let taxa = 44100.0
private let bpm = 118.0

/// Um build de 4 compassos (bateria, 808 e supersaw; a voz, se pedida) e um drop de 4. `pausa` põe `pausa_antes_do_drop` no build, e `breque`,
/// o campo.
private func planoDoBreque(pausa: Bool, breque: JSONValor? = nil, voz: Bool = true) -> Plano {
    var build = SecaoDoPlano(nome: "build", compassos: 4)
    build.fonte = "S2"
    build.vocal = voz ? .normal : .nenhum
    build.kick = "x...x...x...x..."
    build.clap = "....x.......x..."
    build.hat = "..x...x...x...x."
    build.baixo.padrao = "x...x...x...x..."
    build.baixo.timbre = .b808
    var saw = Sinte(instrumento: .supersaw)
    saw.padrao = "x...x...x...x..."
    build.sintes = [saw]
    if pausa { build.fx = [.pausaAntesDoDrop] }
    if let breque { build.camposDoFormato2["breque"] = breque }
    var drop = SecaoDoPlano(nome: "drop", compassos: 4)
    drop.kick = "x...x...x...x..."
    drop.baixo.padrao = "x...x...x...x..."
    drop.baixo.timbre = .b808
    var plano = Plano(bpm: bpm, secoes: [build, drop])
    plano.kit = .house
    return plano
}

private func brequeJSON(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

/// A amostra do começo do compasso (fracionário) `c`, pela grade do motor: `round(c · 240 / bpm · taxa)`, meio-para-par.
private func amostra(_ c: Double) -> Int { Int((c * 240 / bpm * taxa).rounded(.toNearestOrEven)) }

private func renderizar(_ musica: MusicaSinteticaDeRender, _ plano: Plano, flags: Set<FlagDoMotor.ID> = []) async throws -> ResultadoDoRender {
    try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                      opcoes: OpcoesDeRender(buses: todosOsBusesDoRender, flags: flags))
}

/// O mono da soma dos buses dados (os que existem), com `n` amostras.
private func mono(_ r: ResultadoDoRender, _ nomes: [String], _ n: Int) -> [Double] {
    var soma = [Double](repeating: 0, count: n)
    for audio in nomes.compactMap({ r.buses[$0] }) {
        for c in 0..<audio.canais { audio.comCanal(c) { b in for i in 0..<min(n, b.count) { soma[i] += Double(b[i]) / Double(audio.canais) } } }
    }
    return soma
}

/// Butterworth de 4ª ordem (dois biquads pela bilinear), passa-baixa ou passa-alta em `hz`.
private func butterworth4(_ x: [Double], hz: Double, passaAlta: Bool) -> [Double] {
    let k = tan(Double.pi * hz / taxa)
    var y = x
    for q in [1 / (2 * cos(Double.pi / 8)), 1 / (2 * cos(3 * Double.pi / 8))] {
        let norma = 1 / (1 + k / q + k * k)
        let b0 = passaAlta ? norma : k * k * norma
        let b1 = passaAlta ? -2 * b0 : 2 * b0
        let a1 = 2 * (k * k - 1) * norma, a2 = (1 - k / q + k * k) * norma
        var z1 = 0.0, z2 = 0.0
        for i in y.indices {
            let entrada = y[i]
            let saida = b0 * entrada + z1
            z1 = b1 * entrada - a1 * saida + z2
            z2 = b0 * entrada - a2 * saida
            y[i] = saida
        }
    }
    return y
}

private func rmsDb(_ x: [Double], _ faixa: Range<Int>) -> Double {
    var soma = 0.0
    for i in faixa where i < x.count { soma += x[i] * x[i] }
    return 10 * log10(soma / Double(max(faixa.count, 1)) + 1e-30)
}

@Suite("F-BREQUE-COM-CAUDA e o campo secoes[].breque (tarefa 34.12)", .serialized)
struct BrequeComCaudaTests {
    @Test("a F-BREQUE-COM-CAUDA está no catálogo do motor (sintoma 5, buses fx, vocal e master, experimental) e honra o campo breque")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-BREQUE-COM-CAUDA" }, "a flag não está no catálogo")
        #expect(doMotor["campos"] as? [String] == ["breque"])
        #expect(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BREQUE-COM-CAUDA" }
                == FlagDoMotor(id: "F-BREQUE-COM-CAUDA", sintomas: [5], busesAlterados: ["fx", "vocal", "master"]))
    }

    @Test("no breque de pausa_antes_do_drop, com a flag, a cauda soa no fx do corte ao drop, sem o grave; sem a flag, o fx fica em silêncio; a base não muda")
    func caudaNaPausa() async throws {
        let corteDaCauda = try Limiares.doBundle().valor("L-BREQUE-CAUDA-CORTE-HZ")
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDoBreque(pausa: true)
        let semFlag = try await renderizar(musica, plano)
        let comFlag = try await renderizar(musica, plano, flags: flag)
        #expect(comFlag.flagsEfetivas == ["F-BREQUE-COM-CAUDA"] && comFlag.avisos.isEmpty, "\(comFlag.flagsEfetivas) \(comFlag.avisos)")
        let n = semFlag.master.amostras
        let corte = amostra(3.75), drop = amostra(4), tempo = amostra(1) / 4
        let breque = (corte + Int(0.01 * taxa))..<drop
        let fxSem = mono(semFlag, ["fx"], n), fxCom = mono(comFlag, ["fx"], n)
        let antesDoCorte = mono(semFlag, ["bateria", "baixo", "sintes"], n)
        let nivelDaMusica = rmsDb(antesDoCorte, (corte - tempo)..<corte)
        let cauda = rmsDb(fxCom, breque)
        print("F-BREQUE-COM-CAUDA: no breque, o fx tem \(rmsDb(fxSem, breque)) dB sem a flag e \(cauda) dB com ela; a música antes do corte, \(nivelDaMusica) dB")
        #expect(rmsDb(fxSem, breque) < -200, "sem a flag, o fx devia ficar em silêncio no breque")
        #expect(cauda > nivelDaMusica - 30 && cauda < nivelDaMusica, "a cauda tem \(cauda) dB, e a música antes do corte, \(nivelDaMusica) dB")
        // a cauda é de médios e agudos: o grave dela, contra os agudos, fica bem abaixo do da música de antes do corte
        let balanco = { (x: [Double], faixa: Range<Int>) -> Double in
            rmsDb(butterworth4(x, hz: corteDaCauda / 2, passaAlta: false), faixa) - rmsDb(butterworth4(x, hz: 1000, passaAlta: true), faixa)
        }
        let daMusica = balanco(antesDoCorte, (corte - tempo)..<corte), daCauda = balanco(fxCom, breque)
        print("F-BREQUE-COM-CAUDA: grave menos agudo, \(daMusica) dB na música antes do corte e \(daCauda) dB na cauda")
        #expect(daCauda <= daMusica - 20, "o grave da cauda não caiu: \(daMusica) contra \(daCauda) dB")
        let a = ImpressaoDoRender(semFlag), b = ImpressaoDoRender(comFlag)
        for bus in ["bateria", "baixo", "sintes", "vocal"] { #expect(a.audio[bus] == b.audio[bus], "a flag mudou o bus \(bus)") }
    }

    @Test("com a flag, o breque {\"tempos\": 1, \"cauda\": false} dá o master, a voz e o fx do plano com pausa_antes_do_drop, e os buses da base ficam como sem a flag")
    func equivalenteAPausa() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let comPausa = ImpressaoDoRender(try await renderizar(musica, planoDoBreque(pausa: true)))
        let plano = planoDoBreque(pausa: false, breque: brequeJSON(("tempos", .inteiro(1)), ("cauda", .booleano(false))))
        let comBreque = ImpressaoDoRender(try await renderizar(musica, plano, flags: flag))
        let semFlag = ImpressaoDoRender(try await renderizar(musica, plano))
        #expect(comBreque.flagsEfetivas == ["F-BREQUE-COM-CAUDA"] && comBreque.avisos.isEmpty, "\(comBreque.avisos)")
        for bus in ["master", "vocal", "fx"] { #expect(comBreque.audio[bus] == comPausa.audio[bus], "\(bus) diferente do plano com a pausa") }
        for bus in ["bateria", "baixo", "sintes"] { #expect(comBreque.audio[bus] == semFlag.audio[bus], "a flag mudou o bus \(bus)") }
    }

    @Test("com a flag, o breque de 4 tempos sem cauda cala o master no último compasso do build; sem a flag, o campo é ignorado e a música toca")
    func brequeDeQuatroTempos() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let plano = planoDoBreque(pausa: false, breque: brequeJSON(("tempos", .inteiro(4)), ("cauda", .booleano(false))), voz: false)
        let comFlag = try await renderizar(musica, plano, flags: flag)
        let semFlag = try await renderizar(musica, plano)
        // do corte + 70 ms até 20 ms antes do drop: nos primeiros 59 ms depois do corte o master ainda soa (o compressor e o limiter dele; no
        // render com pausa_antes_do_drop é igual), e o limiter olha à frente e deixa o ataque do drop vazar nas últimas amostras
        let ultimoCompasso = (amostra(3) + Int(0.07 * taxa))..<(amostra(4) - Int(0.02 * taxa))
        func maior(_ r: ResultadoDoRender) -> Float {
            (0..<r.master.canais).map { c in r.master.comCanal(c) { b in ultimoCompasso.map { abs(b[$0]) }.max() ?? 0 } }.max() ?? 0
        }

        print("F-BREQUE-COM-CAUDA, 4 tempos: maior amostra do master no último compasso do build, \(maior(semFlag)) sem a flag e \(maior(comFlag)) com ela")
        #expect(maior(comFlag) <= 1e-6, "com a flag, o master soou no breque: \(maior(comFlag))")
        #expect(maior(semFlag) > 1e-3, "sem a flag, a música devia tocar")
        #expect(semFlag.avisos == ["Campos do formato 2 ignorados sem a flag F-BREQUE-COM-CAUDA: secoes[0].breque."], "\(semFlag.avisos)")
    }

    @Test("com a flag, um breque mal formado, ou com pausa_antes_do_drop na seção, é RM_ERRO_ENTRADA com a mensagem e o caminho; sem a flag, o motor ignora o campo e avisa")
    func brequeMalFormado() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 2)
        let casos: [(JSONValor, Bool, String)] = [
            (.texto("sim"), false, "Plano: secoes[0].breque precisa ser um objeto com 'tempos' e 'cauda'."),
            (brequeJSON(("tempos", .inteiro(3))), false, "Plano: secoes[0].breque.tempos aceita 1, 2 ou 4."),
            (brequeJSON(("tempos", .real(2))), false, "Plano: secoes[0].breque.tempos aceita 1, 2 ou 4."),
            (brequeJSON(("cauda", .inteiro(1))), false, "Plano: secoes[0].breque.cauda precisa ser true ou false."),
            (brequeJSON(("tempos", .inteiro(1)), ("eco", .booleano(true))), false, "Plano: secoes[0].breque só aceita 'tempos' e 'cauda' (recebi 'eco')."),
            (brequeJSON(("tempos", .inteiro(1))), true, "Plano: secoes[0].breque e pausa_antes_do_drop na mesma seção; use um só."),
        ]
        for (valor, pausa, mensagem) in casos {
            let texto = EscritorJSON.escrever(planoDoBreque(pausa: pausa, breque: valor).paraDict(), indentacao: nil)
            let comFlag = try renderizarCru(musica, planoJSON: texto, opcoes: #"{"flags": ["F-BREQUE-COM-CAUDA"]}"#)
            #expect(comFlag.status == RM_ERRO_ENTRADA, "\(valor) passou com a flag")
            #expect(comFlag.erro == mensagem, Comment(rawValue: comFlag.erro))
            let semFlag = try renderizarCru(musica, planoJSON: texto, opcoes: "{}")
            #expect(semFlag.status == RM_OK, Comment(rawValue: semFlag.erro))
            #expect(semFlag.json["avisos"] as? [String] == ["Campos do formato 2 ignorados sem a flag F-BREQUE-COM-CAUDA: secoes[0].breque."], "\(valor)")
        }
    }
}
