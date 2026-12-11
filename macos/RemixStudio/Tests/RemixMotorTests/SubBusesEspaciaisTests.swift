import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 48.1: os sub-buses espaciais do master Atmos (design de 10/12/2026, seção 5.1). Pedidos em `OpcoesDeRender.buses`, saem fora das
// métricas e de `nomesDosBuses`, sem mudar um bit dos buses de sempre, do master nem das métricas v2. `bateria_aereos` e `vocal_ambiencia`
// são acompanhados e `bateria_chao` e `vocal_seco` são o resíduo, então cada par soma o bus de sempre por construção.

private let subBusesEspaciais = ["bateria_chao", "bateria_aereos", "baixo_espacial", "harmonia_espacial", "sintes_espacial", "chops_espacial",
                                 "vocal_seco", "vocal_ambiencia"]

/// Todas as flags do catálogo, menos as três da grade (trocam a grade e têm precedência entre si; os sub-buses não dependem da grade).
private func todasAsFlags() throws -> Set<FlagDoMotor.ID> {
    Set(try MotorNativo.catalogoDeFlags().map(\.id)).subtracting(["F-GRADE-LOCAL", "F-GRADE-NEURAL", "F-SMART-TEMPO"])
}

/// O plano de referência; `comFlags` acrescenta os campos que as flags leem: o `eco_no_vocal` (paleta 2) no verso, as `bateria_pecas` nas
/// seções com bateria original e a `saturacao` da F-SAT-NEURAL na bateria e no baixo. `semVarreduras` tira o `filtro_abrindo` e o
/// `filtro_fechando`, que só a música e os sub-buses espaciais recebem (os buses de sempre não). `ecoNoBreak` põe o `eco_no_vocal` no
/// `break` (pede a F-PALETA-2), cujo eco passa do fim da voz.
private func planoDeReferencia(_ nome: String, comFlags: Bool, semVarreduras: Bool = false, ecoNoBreak: Bool = false) throws -> Plano {
    guard case .objeto(var raiz) = try ResumoDoRenderDePython(nome).plano, case .lista(let secoes)? = raiz["secoes"] else {
        throw ErroDoMotor.interno("plano de referência \(nome) sem seções")
    }
    var novas: [JSONValor] = []
    for (indice, item) in secoes.enumerated() {
        guard case .objeto(var secao) = item else { novas.append(item); continue }
        var fx: [JSONValor] = []
        if case .lista(let lista)? = secao["fx"] { fx = lista }
        if semVarreduras { fx.removeAll { $0 == .texto("filtro_abrindo") || $0 == .texto("filtro_fechando") } }
        if comFlags && indice == 1 && !fx.contains(.texto("eco_no_vocal")) { fx.append(.texto("eco_no_vocal")) }
        if ecoNoBreak, secao["nome"] == .texto("break"), !fx.contains(.texto("eco_no_vocal")) { fx.append(.texto("eco_no_vocal")) }
        secao["fx"] = .lista(fx)
        if comFlags, secao["bateria_original"] == .booleano(true) { secao["bateria_pecas"] = .lista([.texto("snare"), .texto("cymbals")]) }
        novas.append(.objeto(secao))
    }
    raiz["secoes"] = .lista(novas)
    if comFlags { raiz["saturacao"] = .objeto(ObjetoJSON([("perfil", .texto("clube")), ("buses", .lista([.texto("bateria"), .texto("baixo")]))])) }
    return try Plano(json: .objeto(raiz))
}

private struct Caso {
    let rotulo: String
    let plano: Plano
    let flags: Set<FlagDoMotor.ID>
}

private func casos(semVarreduras: Bool) throws -> [Caso] {
    let todas = try todasAsFlags()
    return try ["completo_house", "completo_funk"].flatMap { nome in
        [Caso(rotulo: "\(nome), sem flags", plano: try planoDeReferencia(nome, comFlags: false, semVarreduras: semVarreduras), flags: []),
         Caso(rotulo: "\(nome), todas as flags", plano: try planoDeReferencia(nome, comFlags: true, semVarreduras: semVarreduras), flags: todas)]
    }
}

private func renderizar(_ musica: MusicaSinteticaDeRender, _ caso: Caso, buses: [String]) async throws -> ResultadoDoRender {
    let detalhes = try DetalhesDeTeste.quePedemCorrecao.detalhes(para: musica.analise)
    return try await musica.motor.renderizar(analise: musica.analise, plano: caso.plano, stems: musica.stems.comBateriaPecas(),
                                             opcoes: OpcoesDeRender(buses: buses, metricasV2: true, flags: caso.flags, detalhes: detalhes,
                                                                    pesosDeSaturacao: Referencias.pesosDeSaturacaoSinteticos))
}

private func canais(_ audio: AudioNativo) -> [[Float]] { (0..<audio.canais).map { audio.copiarCanal($0) } }

/// O maior |a + b − alvo| em todas as amostras e canais; um bus ausente vale silêncio.
private func erroDaSoma(_ a: AudioNativo?, _ b: AudioNativo?, alvo: AudioNativo) -> Double {
    let t = canais(alvo)
    let ca = a.map(canais), cb = b.map(canais)
    var maior = 0.0
    for c in t.indices {
        for i in t[c].indices {
            let va = ca.map { Double($0[c][i]) } ?? 0, vb = cb.map { Double($0[c][i]) } ?? 0
            maior = max(maior, abs(va + vb - Double(t[c][i])))
        }
    }
    return maior
}

private func energia(_ audio: AudioNativo?) -> Double {
    guard let audio else { return 0 }
    return (0..<audio.canais).reduce(0) { soma, c in soma + audio.comCanal(c) { $0.reduce(0) { $0 + Double($1) * Double($1) } } }
}

/// A energia abaixo de `corteHz`: um passa-baixa Butterworth de 4ª ordem (duas seções RBJ), numa passada.
private func energiaAbaixo(_ audio: AudioNativo?, corteHz: Double, taxa: Double = 44100) -> Double {
    guard let audio else { return 0 }
    var total = 0.0
    for c in 0..<audio.canais {
        var x = audio.copiarCanal(c).map(Double.init)
        for q in [0.541_196_100_146_197, 1.306_562_964_876_376_6] {
            let w0 = 2 * Double.pi * corteHz / taxa, alfa = sin(w0) / (2 * q), cosw = cos(w0)
            let a0 = 1 + alfa
            let b0 = (1 - cosw) / 2 / a0, b1 = (1 - cosw) / a0, b2 = (1 - cosw) / 2 / a0, a1 = -2 * cosw / a0, a2 = (1 - alfa) / a0
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            for i in x.indices {
                let y = b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
                x2 = x1; x1 = x[i]; y2 = y1; y1 = y
                x[i] = y
            }
        }
        total += x.reduce(0) { $0 + $1 * $1 }
    }
    return total
}

/// A correlação de atraso zero entre os dois sinais (o primeiro canal).
private func correlacaoDeAtrasoZero(_ a: AudioNativo, _ b: AudioNativo) -> Double {
    let x = a.copiarCanal(0), y = b.copiarCanal(0)
    var xy = 0.0, xx = 0.0, yy = 0.0
    for i in 0..<min(x.count, y.count) {
        xy += Double(x[i]) * Double(y[i])
        xx += Double(x[i]) * Double(x[i])
        yy += Double(y[i]) * Double(y[i])
    }
    return xx > 0 && yy > 0 ? xy / (xx * yy).squareRoot() : 0
}

/// Uma seção de 4 compassos só com a bateria pedida, sem voz, baixo, harmonia, chops nem sintes.
private func planoSoDaBateria(kit: Kit, kick: String = "", clap: String = "", hat: String = "", perc: String = "",
                              bateriaOriginal: Bool = false, fonte: String) -> Plano {
    var secao = SecaoDoPlano(nome: "bateria", compassos: 4)
    secao.fonte = fonte
    secao.vocal = .nenhum
    secao.kick = kick
    secao.clap = clap
    secao.hat = hat
    secao.perc = perc
    secao.bateriaOriginal = bateriaOriginal
    secao.harmoniaOriginal = false
    secao.baixo.padrao = ""
    var p = Plano(bpm: 124, secoes: [secao])
    p.kit = kit
    return p
}

@Suite("Sub-buses espaciais do master Atmos (tarefa 48.1)", .serialized)
struct SubBusesEspaciaisTests {
    @Test("pedir os sub-buses espaciais não muda um bit dos 7 buses de sempre, do master, do render.json nem das métricas v2, em house e funk, sem flags e com todas as flags; eles saem só quando pedidos, fora de nomesDosBuses")
    func isolamentoBitABit() async throws {
        #expect(rm_versao_abi() == 7)
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        for caso in try casos(semVarreduras: false) {
            let sem = try await renderizar(musica, caso, buses: todosOsBusesDoRender)
            let com = try await renderizar(musica, caso, buses: todosOsBusesDoRender + subBusesEspaciais)
            let a = ImpressaoDoRender(sem), b = ImpressaoDoRender(com)
            for (bus, impressao) in a.audio {
                #expect(b.audio[bus] == impressao, "\(caso.rotulo): o bus \(bus) mudou com os sub-buses espaciais pedidos")
            }
            #expect(a.json == b.json, "\(caso.rotulo): o render.json mudou")
            #expect(a.metricasV2 == b.metricasV2, "\(caso.rotulo): as métricas v2 mudaram")
            #expect(com.nomesDosBuses == sem.nomesDosBuses, "\(caso.rotulo): \(com.nomesDosBuses)")
            #expect(com.flagsEfetivas == sem.flagsEfetivas && com.avisos == sem.avisos)
            #expect(Set(sem.buses.keys).isDisjoint(with: subBusesEspaciais))
            for nome in ["bateria_chao", "bateria_aereos", "baixo_espacial", "vocal_seco", "vocal_ambiencia"] {
                #expect(com.buses[nome] != nil, "\(caso.rotulo): faltou o sub-bus \(nome)")
            }
            for (nome, bus) in com.buses where subBusesEspaciais.contains(nome) {
                #expect(bus.amostras == com.master.amostras && bus.canais == 2, "\(caso.rotulo): \(nome) com \(bus.canais)×\(bus.amostras)")
            }
        }
    }

    @Test("o espacial do plano (tarefa 48.2), na raiz e nas seções, não muda um bit do master, dos buses, do render.json nem das métricas v2")
    func espacialDoPlanoNaoMudaORender() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let todos = try casos(semVarreduras: false)
        for caso in [todos[0], todos[3]] {  // completo_house sem flags e completo_funk com todas
            var comEspacial = caso.plano
            comEspacial.espacial = EspacialDoPlano(abertura: 0.9, movimento: 0.1, altura: 1.0)
            for i in comEspacial.secoes.indices where i % 2 == 0 { comEspacial.secoes[i].espacial = EspacialDoPlano(abertura: 0.0, altura: 0.3) }
            let sem = try await renderizar(musica, caso, buses: todosOsBusesDoRender)
            let com = try await renderizar(musica, Caso(rotulo: caso.rotulo, plano: comEspacial, flags: caso.flags), buses: todosOsBusesDoRender)
            let a = ImpressaoDoRender(sem), b = ImpressaoDoRender(com)
            #expect(a.audio == b.audio, "\(caso.rotulo): o espacial do plano mudou o áudio")
            #expect(a.json == b.json && a.metricasV2 == b.metricasV2, "\(caso.rotulo): o espacial do plano mudou o render.json ou as métricas v2")
            #expect(com.avisos == sem.avisos && com.flagsEfetivas == sem.flagsEfetivas)
        }
    }

    @Test("pedir um sub-bus só devolve só ele, e o render sem nenhum não cria nenhum")
    func soOsPedidos() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let caso = try casos(semVarreduras: false)[0]
        let so = try await renderizar(musica, caso, buses: ["vocal_seco"])
        #expect(Set(so.buses.keys) == ["vocal_seco"])
        let nenhum = try await renderizar(musica, caso, buses: [])
        #expect(nenhum.buses.isEmpty)
    }

    @Test("os pares reconstroem os buses de sempre (a 1e-6) e as cópias de instrumento são iguais aos buses, sem as varreduras de filtro, em house e funk, sem flags e com todas as flags")
    func reconstrucao() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        for caso in try casos(semVarreduras: true) {
            let r = try await renderizar(musica, caso, buses: todosOsBusesDoRender + subBusesEspaciais)
            let bateria = try #require(r.buses["bateria"], "\(caso.rotulo): sem bateria")
            let vocal = try #require(r.buses["vocal"], "\(caso.rotulo): sem voz")
            let erroBateria = erroDaSoma(r.buses["bateria_chao"], r.buses["bateria_aereos"], alvo: bateria)
            let erroVoz = erroDaSoma(r.buses["vocal_seco"], r.buses["vocal_ambiencia"], alvo: vocal)
            print("SUB-BUSES, \(caso.rotulo): erro da bateria \(erroBateria), da voz \(erroVoz)")
            #expect(erroBateria <= 1e-6, "\(caso.rotulo): chão + aéreos ≠ bateria (\(erroBateria))")
            #expect(erroVoz <= 1e-6, "\(caso.rotulo): seco + ambiência ≠ voz (\(erroVoz))")
            for nome in ["baixo", "harmonia", "sintes", "chops"] {
                guard let bus = r.buses[nome] else {
                    #expect(r.buses["\(nome)_espacial"] == nil, "\(caso.rotulo): \(nome)_espacial sem o bus \(nome)")
                    continue
                }
                let copia = try #require(r.buses["\(nome)_espacial"], "\(caso.rotulo): faltou \(nome)_espacial")
                #expect(canais(copia) == canais(bus), "\(caso.rotulo): \(nome)_espacial ≠ \(nome)")
            }
            // a ambiência é uma parte pequena da voz, e não a voz inteira
            let parte = energia(r.buses["vocal_ambiencia"]) / max(energia(vocal), 1e-12)
            #expect(parte > 1e-4 && parte < 0.5, "\(caso.rotulo): a ambiência tem \(parte) da energia da voz")
        }
    }

    @Test("as varreduras de filtro chegam às cópias espaciais e não aos buses de sempre")
    func varredurasNasCopias() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let caso = try casos(semVarreduras: false)[0]  // completo_house: filtro_abrindo na intro e no break, filtro_fechando no build e no outro
        let r = try await renderizar(musica, caso, buses: todosOsBusesDoRender + subBusesEspaciais)
        let baixo = try #require(r.buses["baixo"]), copia = try #require(r.buses["baixo_espacial"])
        #expect(canais(copia) != canais(baixo), "o baixo_espacial não recebeu as varreduras")
    }

    @Test("a separação da bateria: só hat dá chão quase mudo, só kick dá aéreos mudos, e os aéreos nunca têm grave (abaixo de 120 Hz), em house e funk")
    func separacaoDaBateria() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let fonte = try #require(musica.analise.secoes.first?.id)
        for kit in [Kit.house, .funk] {
            for flags in [Set<FlagDoMotor.ID>(), ["F-GROOVE-SIMBOLICO"]] {  // a programação de sempre e a do groove
                let soHat = try await musica.motor.renderizar(
                    analise: musica.analise, plano: planoSoDaBateria(kit: kit, hat: "..x...x...x...x.", perc: "...x.......x....", fonte: fonte),
                    stems: musica.stems, opcoes: OpcoesDeRender(buses: ["bateria"] + subBusesEspaciais, flags: flags))
                let bateriaHat = try #require(soHat.buses["bateria"])
                let razaoChao = energia(soHat.buses["bateria_chao"]) / max(energia(bateriaHat), 1e-12)
                let aereosHat = try #require(soHat.buses["bateria_aereos"])
                let graveHat = energiaAbaixo(aereosHat, corteHz: 60) / max(energia(aereosHat), 1e-12)
                print("SUB-BUSES, \(kit) \(flags.sorted()): só hat e perc, o chão tem \(razaoChao) da energia da bateria; aéreos abaixo de 60 Hz: \(graveHat)")
                #expect(razaoChao < 0.02, "\(kit) \(flags.sorted()): só hat e perc, o chão ficou com \(razaoChao) da energia")
            }

            let soKick = try await musica.motor.renderizar(
                analise: musica.analise, plano: planoSoDaBateria(kit: kit, kick: "x...x...x...x...", clap: "....x.......x...", fonte: fonte),
                stems: musica.stems, opcoes: OpcoesDeRender(buses: ["bateria"] + subBusesEspaciais))
            #expect(energia(soKick.buses["bateria_aereos"]) == 0, "\(kit): só kick e clap, os aéreos não ficaram mudos")
            #expect(energia(soKick.buses["bateria"]) > 0)

            let original = try await musica.motor.renderizar(
                analise: musica.analise, plano: planoSoDaBateria(kit: kit, bateriaOriginal: true, fonte: fonte),
                stems: musica.stems, opcoes: OpcoesDeRender(buses: ["bateria"] + subBusesEspaciais))
            let aereos = try #require(original.buses["bateria_aereos"]), bateria = try #require(original.buses["bateria"])
            let graveDosAereos = energiaAbaixo(aereos, corteHz: 80) / max(energia(aereos), 1e-12)
            let graveDaBateria = energiaAbaixo(bateria, corteHz: 80) / max(energia(bateria), 1e-12)
            print("SUB-BUSES, \(kit): bateria original, grave abaixo de 80 Hz: aéreos \(graveDosAereos), bateria \(graveDaBateria)")
            #expect(energia(aereos) > 0)
            #expect(graveDosAereos < 1e-3, "\(kit): os aéreos têm \(graveDosAereos) da energia abaixo de 80 Hz")
        }
    }

    @Test("com a F-BATERIA-PECAS, os aéreos da bateria original saem só dos toms e dos pratos da passada que vai à saída: só o kick dá aéreos mudos")
    func separacaoDasPecas() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        let fonte = try #require(musica.analise.secoes.first?.id)
        for (pecas, mudos) in [(["kick"], true), (["snare"], true), (["cymbals"], false), (["toms"], false)] {
            var plano = planoSoDaBateria(kit: .house, bateriaOriginal: true, fonte: fonte)
            plano.secoes[0].camposDoFormato2["bateria_pecas"] = .lista(pecas.map { .texto($0) })
            let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems.comBateriaPecas(),
                                                      opcoes: OpcoesDeRender(buses: ["bateria"] + subBusesEspaciais, flags: ["F-BATERIA-PECAS"]))
            #expect(r.flagsEfetivas == ["F-BATERIA-PECAS"], "\(pecas): \(r.avisos)")
            #expect(energia(r.buses["bateria"]) > 0)
            if mudos {
                #expect(energia(r.buses["bateria_aereos"]) == 0, "\(pecas): os aéreos não ficaram mudos")
            } else {
                #expect(energia(r.buses["bateria_aereos"]) > 0.1 * energia(r.buses["bateria"]), "\(pecas): os aéreos ficaram sem a peça")
                // as peças vão inteiras aos aéreos, e só o passa-alta final de 120 Hz tira delas o grave
                let graveDosAereos = energiaAbaixo(r.buses["bateria_aereos"], corteHz: 80) / max(energia(r.buses["bateria_aereos"]), 1e-12)
                let graveDaBateria = energiaAbaixo(r.buses["bateria"], corteHz: 80) / max(energia(r.buses["bateria"]), 1e-12)
                print("SUB-BUSES, peças \(pecas): grave abaixo de 80 Hz: aéreos \(graveDosAereos), bateria \(graveDaBateria)")
                #expect(graveDaBateria > 0)
                #expect(graveDosAereos < 0.1 * graveDaBateria, "\(pecas): os aéreos têm \(graveDosAereos) da energia abaixo de 80 Hz")
            }
        }
    }

    @Test("a separação da voz: a ambiência quase não se correlaciona com o seco, e depois que a voz para (no outro) a cauda inteira, com o eco, está na ambiência e o seco fica mudo, com e sem a F-VOZ-ESTUDIO")
    func separacaoDaVoz() async throws {
        let musica = try await MusicaSinteticaDeRender.criar(threads: 4)
        // reverb_no_vocal no break, que vem antes do outro sem voz; com o eco, o eco pontuado do último tempo do break também
        let semEco = try planoDeReferencia("completo_house", comFlags: false)
        let comEco = try planoDeReferencia("completo_house", comFlags: false, ecoNoBreak: true)
        let casos: [(Plano, Set<FlagDoMotor.ID>)] = [(semEco, []), (semEco, ["F-VOZ-ESTUDIO"]), (semEco, ["F-VOZ-ESTUDIO", "F-VOZ-POR-SECAO", "F-SWING-VOCAL"]),
                                                     (comEco, ["F-PALETA-2"]), (comEco, ["F-PALETA-2", "F-VOZ-ESTUDIO"])]
        for (plano, flags) in casos {
            let r = try await musica.motor.renderizar(analise: musica.analise, plano: plano, stems: musica.stems,
                                                      opcoes: OpcoesDeRender(buses: ["vocal"] + subBusesEspaciais, flags: flags))
            let seco = try #require(r.buses["vocal_seco"]), ambiencia = try #require(r.buses["vocal_ambiencia"])
            let vocal = try #require(r.buses["vocal"])
            let outro = try #require(r.marcos.first { $0.nome == "outro" }), quebra = try #require(r.marcos.first { $0.nome == "break" })
            // o último trecho de voz pode passar até um compasso do fim do break (o corte procura uma pausa da voz); 0,3 s de folga depois dele
            let compasso = (outro.inicioS - quebra.inicioS) / Double(quebra.compassos)
            let depois = Int((outro.inicioS + compasso + 0.3) * 44100)
            func energiaDepois(_ a: AudioNativo) -> Double {
                (0..<a.canais).reduce(0) { soma, c in soma + a.copiarCanal(c)[depois...].reduce(0) { $0 + Double($1) * Double($1) } }
            }
            let caudaNoSeco = energiaDepois(seco) / max(energiaDepois(vocal), 1e-12)
            print("SUB-BUSES, \(flags.sorted()): depois da voz, o seco tem \(caudaNoSeco) da energia; a voz tem \(energiaDepois(vocal))")
            #expect(energiaDepois(vocal) > 1e-6, "\(flags.sorted()): a voz não tem cauda depois do break")
            #expect(caudaNoSeco < 1e-3, "\(flags.sorted()): depois que a voz para, o seco ainda tem \(caudaNoSeco) da energia da cauda")
            let rho = correlacaoDeAtrasoZero(seco, ambiencia)
            print("SUB-BUSES, \(flags.sorted()): correlação seco × ambiência \(rho)")
            #expect(abs(rho) < 0.2, "\(flags.sorted()): a ambiência se correlaciona \(rho) com o seco")
        }
    }
}
