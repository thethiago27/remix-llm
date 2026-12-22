import Foundation

// O planejador determinístico com presets por estilo. Serve para rodar sem chave de API, para testes reproduzíveis e como referência do que o
// LLM deve devolver. O resultado é o JSON cru do plano, com as chaves numa ordem fixa, para que a serialização seja estável byte a byte.

public enum EstiloDeRegras: String, Sendable, CaseIterable {
    case house, brazilianBass = "brazilian_bass", pianoHouse = "piano_house", bigRoom = "big_room", funk, garage, pop, synthPop = "synth_pop"
}

public struct ErroDeEstilo: Error, Equatable, Sendable, LocalizedError {
    public let mensagem: String
    public var errorDescription: String? { mensagem }
}

public struct PlanejadorPorRegras: Planejador {
    public static let estilos = EstiloDeRegras.allCases.map(\.rawValue)

    public let bpmAlvo: Double
    public let estilo: EstiloDeRegras

    public init(bpmAlvo: Double = 124, estilo: EstiloDeRegras = .house) {
        self.bpmAlvo = bpmAlvo
        self.estilo = estilo
    }

    /// Para o estilo vindo de um texto (a CLI e a interface): "Estilo 'x' inválido; escolha um de house, ...".
    public init(bpmAlvo: Double = 124, estilo nome: String) throws {
        guard let estilo = EstiloDeRegras(rawValue: nome) else {
            throw ErroDeEstilo(mensagem: "Estilo '\(nome)' inválido; escolha um de \(Self.estilos.joined(separator: ", ")).")
        }
        self.init(bpmAlvo: bpmAlvo, estilo: estilo)
    }

    /// Conformidade com `Planejador`: delega ao `planejar(_:stems:)` síncrono (`pedido` é ignorado).
    public func planejar(_ analise: Analise, pedido: String, stems: Set<String>?) async throws -> JSONValor {
        planejar(analise, stems: stems)
    }

    /// O plano do estilo para a análise. `stems` diz se há harmonia (`harmonia_original` só entra com `other`, `harmonia` ou `instrumental`).
    /// Com `F-SONS-DO-CATALOGO` e `retrato` (Requisitos 16.4–16.6), cita loops escolhidos pelo mesmo `RanqueadorDeSons`.
    public func planejar(_ analise: Analise, stems: Set<String>?, flags: Set<FlagDoMotor.ID> = [],
                         retrato: RetratoDoCatalogo? = nil, indiceDeCatalogo: IndiceDoCatalogo? = nil,
                         detalhes: DetalhesDaAnalise? = nil) -> JSONValor {
        let refrao = Self.escolherRefrao(analise)
        let verso = Self.escolherVerso(analise, refrao)
        let temBaixoOriginal = analise.notasBaixo.contains { $0 >= 0 }
        let temHarmonia = stems.map { !LimitesDoPlano.stemsDeHarmonia.isDisjoint(with: $0) } ?? false
        let bpm = bpmAjustado(analise.bpm)
        let g = Contexto(analise: analise, refrao: refrao, verso: verso, bpm: bpm)
        let base: JSONValor
        switch estilo {
        case .house: base = g.house(seguir: temBaixoOriginal, harmonia: temHarmonia)
        case .brazilianBass: base = g.brazilianBass(seguir: temBaixoOriginal, harmonia: temHarmonia)
        case .pianoHouse: base = g.pianoHouse(seguir: temBaixoOriginal)
        case .bigRoom: base = g.bigRoom(seguir: temBaixoOriginal)
        case .funk: base = g.funk(seguir: temBaixoOriginal, harmonia: temHarmonia)
        case .garage: base = g.garage(seguir: temBaixoOriginal, harmonia: temHarmonia)
        case .pop: base = g.pop(seguir: temBaixoOriginal, harmonia: temHarmonia)
        case .synthPop: base = g.synthPop(seguir: temBaixoOriginal, harmonia: temHarmonia)
        }
        let variado = VariacaoDeArranjo.aplicarAosPresets(base)
        guard flags.contains(LimitesDoPlano.flagDosSons), let retrato, !retrato.recursos.isEmpty else {
            return variado
        }
        return Self.anexarLoops(ao: variado, analise: analise, bpm: bpm, kit: estilo == .funk ? .funk : .house,
                                flags: flags, retrato: retrato, indiceDeCatalogo: indiceDeCatalogo, detalhes: detalhes)
    }

    /// Requisitos 16.4 e 16.5: cita o primeiro loop `percussao` nas seções com `kick` e o primeiro `harmonico` só onde compatibilidade >= 0,7.
    private static func anexarLoops(
        ao plano: JSONValor, analise: Analise, bpm: Double, kit: Kit,
        flags: Set<FlagDoMotor.ID>, retrato: RetratoDoCatalogo, indiceDeCatalogo: IndiceDoCatalogo?,
        detalhes: DetalhesDaAnalise?
    ) -> JSONValor {
        guard case .objeto(var raiz) = plano, case .lista(var secoes)? = raiz["secoes"] else { return plano }
        let perc = RanqueadorDeSons.buscar(
            ConsultaDeSons(tipo: .loop, papel: .percussao, bpmAlvo: bpm, kit: kit, limite: 1),
            no: retrato, indice: indiceDeCatalogo
        ).first?.recurso
        let acordes = PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: detalhes, flags: flags, transporSemitons: 0)
        let harmonicoCand = RanqueadorDeSons.buscar(
            ConsultaDeSons(tipo: .loop, papel: .harmonico, secoes: analise.secoes, bpmAlvo: bpm,
                           acordesPorSecao: acordes, tomEfetivo: analise.tonalidade, kit: kit, limite: 1),
            no: retrato, indice: indiceDeCatalogo
        ).first

        var alterou = false
        for i in secoes.indices {
            guard case .objeto(var s) = secoes[i] else { continue }
            var loops: [JSONValor] = []
            if case .texto(let kick)? = s["kick"], !kick.isEmpty, let perc {
                loops.append(.objeto(ObjetoJSON([("id", .texto(perc.id)), ("volume", .real(0.8)), ("papel", .texto(PapelDoLoop.percussao.rawValue))])))
            }
            if let harmonicoCand, !harmonicoCand.compatibilidadeIndisponivel,
               case .texto(let fonteID)? = s["fonte"], !fonteID.isEmpty,
               let compat = harmonicoCand.compatibilidadePorSecao[fonteID], compat >= 0.7 {
                loops.append(.objeto(ObjetoJSON([("id", .texto(harmonicoCand.recurso.id)), ("volume", .real(0.6)), ("papel", .texto(PapelDoLoop.harmonico.rawValue))])))
            }
            if !loops.isEmpty {
                s["loops"] = .lista(loops)
                secoes[i] = .objeto(s)
                alterou = true
            }
        }
        guard alterou else { return plano }
        raiz["secoes"] = .lista(secoes)
        return .objeto(raiz)
    }

    /// O BPM do plano: o alvo limitado à faixa confortável (0,9× a 1,12× o original) e arredondado para inteiro sem sair dela.
    func bpmAjustado(_ original: Double) -> Double {
        let minimo = original * LimitesDoPlano.razaoConfortavelDoBPM.minimo, maximo = original * LimitesDoPlano.razaoConfortavelDoBPM.maximo
        let limitado = min(max(bpmAlvo, minimo), maximo)
        var arredondado = limitado.rounded(.toNearestOrEven)  // meio-para-par
        if arredondado < minimo { arredondado = minimo.rounded(.up) } else if arredondado > maximo { arredondado = maximo.rounded(.down) }
        return minimo <= arredondado && arredondado <= maximo ? arredondado : arredondarEmCasas(limitado, casas: 1)
    }

    /// A seção de maior energia entre as que têm vocal (>= 0,5); empata pela que mais se repete. Em empate total vale a primeira.
    static func escolherRefrao(_ analise: Analise) -> Secao {
        let repeticoes = Dictionary(analise.secoes.map { ($0.rotulo, 1) }, uniquingKeysWith: +)
        let comVocal = analise.secoes.filter { $0.vocal >= 0.5 }
        let candidatas = comVocal.isEmpty ? analise.secoes : comVocal
        var melhor = candidatas[0]
        for s in candidatas.dropFirst() {
            let a = (s.energia, repeticoes[s.rotulo] ?? 0), b = (melhor.energia, repeticoes[melhor.rotulo] ?? 0)
            if a.0 > b.0 || (a.0 == b.0 && a.1 > b.1) { melhor = s }
        }
        return melhor
    }

    static func escolherVerso(_ analise: Analise, _ refrao: Secao) -> Secao {
        let candidatas = analise.secoes.filter { $0.vocal >= 0.5 && $0.rotulo != refrao.rotulo }
        guard var melhor = candidatas.first else { return refrao }
        for s in candidatas.dropFirst() where s.vocal > melhor.vocal { melhor = s }
        return melhor
    }
}

// MARK: - Padrões

private let kickReto = "x...x...x...x..."
private let clap2e4 = "....x.......x..."
private let hatContratempo = "..x...x...x...x."
private let hatSemicolcheias = "x.x.x.x.x.x.x.x."
private let hatDisco = "o.x.o.x.o.x.o.x."
private let baixoContratempo = "..x...x...x...x."
private let semBaixo: JSONValor = ["padrao": "", "graus": [1]]

/// Os dados que todos os presets usam.
private struct Contexto {
    let analise: Analise
    let refrao: Secao
    let verso: Secao
    let bpm: Double

    var graus: JSONValor { analise.tonalidade.modo == .menor ? [1, 6, 4, 5] : [1, 5, 6, 4] }

    /// `_baixo`: `timbre` só aparece fora do padrão e `seguir_original` só quando verdadeiro.
    func baixo(_ padrao: String, _ graus: JSONValor, timbre: String = "sintetizado", seguir: Bool = false) -> JSONValor {
        var b: JSONValor = ["padrao": .texto(padrao), "graus": graus]
        if timbre != "sintetizado" { b = b.comChave("timbre", .texto(timbre)) }
        if seguir { b = b.comChave("seguir_original", true) }
        return b
    }

    func plano(_ justificativa: String, _ cabecalho: [(String, JSONValor)], _ secoes: [JSONValor]) -> JSONValor {
        .objeto(ObjetoJSON([("justificativa", .texto(justificativa)), ("bpm", .real(bpm))] + cabecalho + [("secoes", .lista(secoes))]))
    }

    // MARK: house

    func house(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g = graus
        let baixoDoDrop = baixo(baixoContratempo, g, seguir: seguir)
        func build() -> JSONValor {
            ["nome": "build", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": .texto(clap2e4), "hat": .texto(hatSemicolcheias),
             "baixo": semBaixo, "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"]]
        }
        func drop() -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4),
                                "hat": .texto(hatContratempo), "baixo": baixoDoDrop, "fx": []]
            if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        return plano("Template house: o refrão (\(refrao.id)) vira os drops, o verso (\(verso.id)) aparece no break com reverb e os builds picotam o refrão.",
                     [("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 16, "fonte": "", "vocal": "nenhum", "kick": .texto(kickReto), "clap": "", "hat": .texto(hatContratempo), "baixo": semBaixo,
             "fx": ["filtro_abrindo"]],
            build(), drop(),
            ["nome": "break", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": "", "hat": "..o...o...o...o.",
             "baixo": baixo("o...............", g, seguir: seguir), "fx": ["reverb_no_vocal"]],
            build(), drop(),
            ["nome": "outro", "compassos": 8, "fonte": "", "vocal": "nenhum", "kick": .texto(kickReto), "clap": "", "hat": .texto(hatContratempo), "baixo": semBaixo, "fx": []],
        ])
    }

    // MARK: brazilian bass

    func brazilianBass(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g = graus
        let slap = baixo("..x...x...x.x.x...x...x...x..x.x", g, timbre: "slap", seguir: seguir)
        let pluck: JSONValor = ["instrumento": "pluck", "papel": "arpejo", "padrao": .texto(hatSemicolcheias), "voicing": "5", "graus": g]
        let pad: JSONValor = ["instrumento": "supersaw", "papel": "acordes", "padrao": "x...............", "voicing": "5", "oitava": -1, "graus": g]
        let chops: JSONValor = ["padrao": "x..x..x...x.x...x..x..x.x.x.....", "graus": [5, 4, 5, 7, 5, 4, 3, 1, 3, 5], "fonte": .texto(refrao.id)]
        func build() -> JSONValor {
            ["nome": "build", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": "", "hat": .texto(hatSemicolcheias),
             "sintes": [pluck], "baixo": semBaixo, "fx": ["filtro_fechando", "riser", "rolo_de_caixa", "pausa_antes_do_drop"]]
        }
        func drop(comVocal: Bool) -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": comVocal ? "normal" : "nenhum", "kick": .texto(kickReto),
                                "clap": .texto(clap2e4), "hat": .texto(hatContratempo), "sintes": [pluck, pad], "baixo": slap, "fx": ["impacto"]]
            if !comVocal { s = s.comChave("chops", chops) } else if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        var versoSecao: JSONValor = ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4),
                                     "hat": .texto(hatContratempo), "baixo": slap, "fx": []]
        if harmonia { versoSecao = versoSecao.comChave("harmonia_original", true) }
        return plano("Preset Brazilian bass: baixo slap sincopado, arpejo de pluck, supersaw grave e chops do refrão (\(refrao.id)).",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": .texto(hatContratempo), "sintes": [pluck],
             "baixo": semBaixo, "fx": ["filtro_abrindo"]],
            versoSecao, build(), drop(comVocal: false),
            ["nome": "break", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": "", "hat": "..o...o...o...o.", "sintes": [pad],
             "baixo": semBaixo, "fx": ["reverb_no_vocal"]],
            build(), drop(comVocal: true),
            ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickReto), "clap": "", "hat": .texto(hatContratempo),
             "sintes": [pluck], "baixo": semBaixo, "fx": ["filtro_fechando"]],
        ])
    }

    // MARK: piano house

    func pianoHouse(seguir: Bool) -> JSONValor {
        let g = graus
        let piano: JSONValor = ["instrumento": "piano", "papel": "acordes", "padrao": "x..x..x...x.x...x..x..x...x..x..", "graus": g]
        let orgao: JSONValor = ["instrumento": "orgao", "papel": "acordes", "padrao": .texto(baixoContratempo), "oitava": 1, "graus": g]
        let baixoDoDrop = baixo(baixoContratempo, g, seguir: seguir)
        func build() -> JSONValor {
            ["nome": "build", "compassos": 4, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": .texto(clap2e4), "hat": .texto(hatSemicolcheias),
             "sintes": [piano], "baixo": semBaixo, "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"]]
        }
        func drop() -> JSONValor {
            ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatDisco),
             "sintes": [piano, orgao], "baixo": baixoDoDrop, "fx": []]
        }
        return plano("Preset piano house: stabs de piano 3+3+2, órgão no contratempo, chimbal disco e swing leve sobre \(refrao.id).",
                     [("kit", "house"), ("swing", 0.08), ("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 8, "fonte": .texto(verso.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": .texto(hatContratempo), "sintes": [piano],
             "baixo": semBaixo, "fx": ["filtro_abrindo"]],
            ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatDisco),
             "sintes": [piano], "baixo": baixoDoDrop, "fx": []],
            build(), drop(),
            ["nome": "break", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": "", "hat": "",
             "sintes": [["instrumento": "piano", "papel": "acordes", "padrao": "x.......x.......", "graus": g]],
             "baixo": baixo("x...............", g, seguir: seguir), "fx": ["reverb_no_vocal"]],
            build(), drop(),
            ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatDisco),
             "sintes": [orgao], "baixo": semBaixo, "fx": ["filtro_fechando"]],
        ])
    }

    // MARK: big room

    func bigRoom(seguir: Bool) -> JSONValor {
        let g = graus
        let piano: JSONValor = ["instrumento": "piano", "papel": "acordes", "padrao": "x.......x.......", "graus": g]
        let sawAcordes: JSONValor = ["instrumento": "supersaw", "papel": "acordes", "padrao": "x..x..x...x..x..", "voicing": "5", "graus": g]
        let sawLead: JSONValor = ["instrumento": "supersaw", "papel": "melodia", "padrao": "x..x..x.x...x...x..x..x.x.x.x...", "graus": [8, 7, 5, 7, 8, 10, 8, 7, 5, 4, 5, 3]]
        let baixoDoDrop = baixo("x..x..x...x..x..", g, timbre: "808", seguir: seguir)
        func build() -> JSONValor {
            ["nome": "build", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": "", "hat": "", "sintes": [piano], "baixo": semBaixo,
             "fx": ["filtro_fechando", "riser", "rolo_de_caixa", "pausa_antes_do_drop"]]
        }
        return plano("Preset big room: piano na intro/break, rolo de caixa no build e drops com impacto e supersaws sobre \(refrao.id).",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": "", "sintes": [piano], "baixo": semBaixo,
             "fx": ["filtro_abrindo"]],
            ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [piano], "baixo": baixo("x...............", g, timbre: "808", seguir: seguir), "fx": []],
            build(),
            ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [sawAcordes], "baixo": baixoDoDrop, "fx": ["impacto"]],
            ["nome": "break", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": "", "hat": "", "sintes": [piano], "baixo": semBaixo,
             "fx": ["reverb_no_vocal"]],
            build(),
            ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickReto), "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [sawAcordes, sawLead], "baixo": baixoDoDrop, "fx": ["impacto"]],
            ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickReto), "clap": "", "hat": .texto(hatContratempo),
             "sintes": [piano], "baixo": semBaixo, "fx": ["filtro_fechando"]],
        ])
    }

    // MARK: funk

    func funk(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g: JSONValor = [1]
        let kickFunk = "x..x..x...x..x..x..x..x...x.x.x.", clapFunk = "....x.......x.......x.......x..x", percFunk = "..x..x.x..x..xx...x..x.x..x.x.xx"
        let baixo808 = baixo(kickFunk, g, timbre: "808", seguir: seguir)
        func breque() -> JSONValor {
            ["nome": "breque", "compassos": 4, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": .texto(clap2e4), "hat": "xxxxxxxxxxxxxxxx",
             "perc": "x..x..x.x..x..x.", "baixo": semBaixo, "fx": ["filtro_fechando", "riser", "sirene", "virada", "pausa_antes_do_drop"]]
        }
        func drop() -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickFunk), "clap": .texto(clapFunk),
                                "hat": .texto(hatSemicolcheias), "perc": .texto(percFunk), "baixo": baixo808, "fx": []]
            if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        var versoSecao: JSONValor = ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": "x..x..x...x..x..", "clap": .texto(clap2e4), "hat": "",
                                     "perc": "..x..x.x..x..x..", "baixo": baixo("x..x..x...x..x..", g, timbre: "808", seguir: seguir), "fx": []]
        var respiro: JSONValor = ["nome": "respiro", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": "", "hat": "", "perc": "..x..x.x..x..x..",
                                  "baixo": baixo("x.......x.......", g, timbre: "808", seguir: seguir), "fx": ["reverb_no_vocal"]]
        var intro: JSONValor = ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "loop", "loop_compassos": .inteiro(Int64(min(2, refrao.compassos))),
                                "kick": "", "clap": "", "hat": .texto(hatSemicolcheias), "perc": .texto(percFunk), "baixo": semBaixo, "fx": ["filtro_abrindo"]]
        var outro: JSONValor = ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "x..x..x...x..x..", "clap": .texto(clap2e4), "hat": "",
                                "perc": "..x..x.x..x..x..", "baixo": baixo("x..x..x...x..x..", g, timbre: "808", seguir: seguir), "fx": ["filtro_fechando"]]
        if harmonia {
            intro = intro.comChave("harmonia_original", true)
            versoSecao = versoSecao.comChave("harmonia_original", true)
            respiro = respiro.comChave("harmonia_original", true)
            outro = outro.comChave("harmonia_original", true)
        }
        return plano("Preset funk de baile: kit seco saturado, tamborzão em 2 compassos, 808 seguindo o baixo e breques com sirene sobre \(refrao.id).",
                     [("kit", "funk"), ("transpor_semitons", 0)], [intro, versoSecao, breque(), drop(), respiro, breque(), drop(), outro])
    }

    // MARK: garage

    func garage(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g = graus
        let kick2step = "x.........x.....x.......x.x.....", clap2step = "....x.......x.......x.......x..o"
        let sub808 = baixo("x.....x...x.....", g, timbre: "808", seguir: seguir)
        let chops: JSONValor = ["padrao": "x..x..x...x.x...x..x..x.x.x.....", "graus": [5, 4, 5, 8, 7, 5, 4, 3, 1, 3], "fonte": .texto(refrao.id)]
        func build() -> JSONValor {
            ["nome": "build", "compassos": 4, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": .texto(clap2e4), "hat": "xxxxxxxxxxxxxxxx", "baixo": semBaixo,
             "fx": ["filtro_fechando", "riser", "virada", "pausa_antes_do_drop"]]
        }
        func drop(comVocal: Bool) -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": comVocal ? "normal" : "nenhum", "kick": .texto(kick2step),
                                "clap": .texto(clap2step), "hat": .texto(hatDisco), "perc": "......x.......x.", "baixo": sub808, "fx": []]
            if !comVocal { s = s.comChave("chops", chops) }
            if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        var intro: JSONValor = ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": .texto(hatDisco), "chops": chops,
                                "baixo": semBaixo, "fx": ["filtro_abrindo"]]
        var versoSecao: JSONValor = ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kick2step), "clap": .texto(clap2e4),
                                     "hat": .texto(hatDisco), "baixo": sub808, "fx": []]
        var outro: JSONValor = ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "x.........x.....", "clap": .texto(clap2e4),
                                "hat": .texto(hatDisco), "chops": chops, "baixo": semBaixo, "fx": ["filtro_fechando"]]
        if harmonia {
            intro = intro.comChave("harmonia_original", true)
            versoSecao = versoSecao.comChave("harmonia_original", true)
            outro = outro.comChave("harmonia_original", true)
        }
        return plano("Preset UK garage 2-step: swing de 60%, kick sincopado, sub 808 e gancho de vocal chops de \(refrao.id).",
                     [("kit", "house"), ("swing", 0.2), ("transpor_semitons", 0)],
                     [intro, versoSecao, build(), drop(comVocal: false), build(), drop(comVocal: true), outro])
    }

    // MARK: pop

    /// Forma de canção: verso contido, refrão que abre e uma camada guardada para o último refrão (skill `pop`).
    /// A subida e o refrão se chamam `build` e `drop` para o lint e as variações reconhecerem os papéis.
    func pop(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g = graus
        let kickDoVerso = "x.........x....."
        let baixoDoVerso = baixo(kickDoVerso, g, seguir: seguir)
        let baixoDoRefrao = baixo("x..x..x...x..xx.", g, seguir: seguir)
        // O segundo acorde do compasso entra uma colcheia antes do tempo três.
        let piano: JSONValor = ["instrumento": "piano", "papel": "acordes", "padrao": "x.....x.........", "graus": g]
        let pluck: JSONValor = ["instrumento": "pluck", "papel": "arpejo", "padrao": .texto(hatContratempo), "volume": 0.6, "graus": g]
        let serra: JSONValor = ["instrumento": "supersaw", "papel": "acordes", "padrao": "x...............", "voicing": "5", "volume": 0.5, "graus": g]
        let chops: JSONValor = ["padrao": "x.....x...x.....x.....x.........", "graus": [5, 3, 1, 5, 4], "fonte": .texto(refrao.id)]
        func refraoCheio(_ sintes: JSONValor) -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4),
                                "hat": .texto(hatSemicolcheias), "sintes": sintes, "baixo": baixoDoRefrao, "fx": []]
            if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        return plano("Preset pop: verso contido (\(verso.id)), refrão \(refrao.id) com baixo sincopado e piano, uma novidade por vez e uma camada só no último refrão.",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": "", "sintes": [piano], "baixo": semBaixo,
             "fx": ["filtro_abrindo"]],
            ["nome": "verso", "compassos": 16, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickDoVerso), "clap": .texto(clap2e4), "hat": "",
             "baixo": baixoDoVerso, "fx": []],
            ["nome": "build", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [piano], "baixo": semBaixo, "fx": ["riser", "pausa_antes_do_drop"]],
            refraoCheio([piano]),
            ["nome": "verso", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickDoVerso), "clap": .texto(clap2e4),
             "hat": .texto(hatContratempo), "sintes": [pluck], "baixo": baixoDoVerso, "fx": []],
            ["nome": "build", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [piano], "chops": chops, "baixo": semBaixo, "fx": ["filtro_fechando", "pausa_antes_do_drop"]],
            refraoCheio([piano, pluck]),
            ["nome": "ponte", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": "", "sintes": [piano], "chops": chops,
             "baixo": baixo("x...............", g, seguir: seguir), "fx": []],
            refraoCheio([piano, pluck, serra]),
            ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickDoVerso), "clap": .texto(clap2e4), "hat": "",
             "sintes": [piano], "baixo": semBaixo, "fx": ["filtro_fechando"]],
        ])
    }

    // MARK: synth-pop

    /// Baixo em colcheias, arpejo e pad, com o gancho de sintetizador em seções próprias, sem a voz (skill `synth-pop`).
    func synthPop(seguir: Bool, harmonia: Bool) -> JSONValor {
        let g = graus
        let colcheias = hatSemicolcheias
        let pulso = baixo(colcheias, g, seguir: seguir)
        // Melodia própria, na pentatônica do modo.
        let grausDoGancho: JSONValor = analise.tonalidade.modo == .menor ? [5, 8, 7, 5, 4, 3, 4] : [5, 8, 6, 5, 3, 2, 3]
        let arpejo: JSONValor = ["instrumento": "pluck", "papel": "arpejo", "padrao": .texto(colcheias), "volume": 0.6, "graus": g]
        let pad: JSONValor = ["instrumento": "supersaw", "papel": "acordes", "padrao": "x...............", "volume": 0.4, "graus": g]
        let lead: JSONValor = ["instrumento": "supersaw", "papel": "melodia", "padrao": "x.....x...x.....x...x.....x.x...", "graus": grausDoGancho]
        let orgao: JSONValor = ["instrumento": "orgao", "papel": "acordes", "padrao": .texto(hatContratempo), "volume": 0.4, "graus": g]
        func gancho() -> JSONValor {
            ["nome": "gancho", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": .texto(kickReto), "clap": .texto(clap2e4),
             "hat": .texto(colcheias), "sintes": [lead, pad], "baixo": pulso, "fx": []]
        }
        func versoSecao(_ compassos: Int64, sintes: JSONValor) -> JSONValor {
            ["nome": "verso", "compassos": .inteiro(compassos), "fonte": .texto(verso.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4),
             "hat": "", "sintes": sintes, "baixo": pulso, "fx": []]
        }
        func refraoCheio(_ sintes: JSONValor) -> JSONValor {
            var s: JSONValor = ["nome": "drop", "compassos": 16, "fonte": .texto(refrao.id), "vocal": "normal", "kick": .texto(kickReto), "clap": .texto(clap2e4),
                                "hat": .texto(colcheias), "sintes": sintes, "baixo": pulso, "fx": []]
            if harmonia { s = s.comChave("harmonia_original", true) }
            return s
        }
        return plano("Preset synth-pop: baixo em colcheias, arpejo e pad, com um gancho de sintetizador sem voz depois de cada refrão (\(refrao.id)).",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            ["nome": "intro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": "", "sintes": [arpejo, pad],
             "baixo": semBaixo, "fx": ["filtro_abrindo"]],
            gancho(), versoSecao(16, sintes: [arpejo]),
            ["nome": "build", "compassos": 8, "fonte": .texto(verso.id), "vocal": "normal", "kick": "", "clap": .texto(clap2e4), "hat": "", "sintes": [arpejo, pad],
             "baixo": semBaixo, "fx": ["riser", "pausa_antes_do_drop"]],
            refraoCheio([arpejo, pad]), gancho(), versoSecao(8, sintes: [arpejo, pad]),
            ["nome": "build", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "stutter", "kick": "", "clap": .texto(clap2e4), "hat": .texto(hatContratempo),
             "sintes": [arpejo, pad], "baixo": semBaixo, "fx": ["filtro_fechando", "pausa_antes_do_drop"]],
            refraoCheio([arpejo, pad, orgao]), gancho(),
            ["nome": "outro", "compassos": 8, "fonte": .texto(refrao.id), "vocal": "nenhum", "kick": "", "clap": "", "hat": "", "sintes": [arpejo, pad],
             "baixo": semBaixo, "fx": ["filtro_fechando"]],
        ])
    }
}
