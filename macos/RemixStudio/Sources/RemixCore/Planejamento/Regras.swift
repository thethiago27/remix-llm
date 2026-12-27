import Foundation

// O planejador determinístico com presets por estilo. Serve para rodar sem chave de API, para testes reproduzíveis e como referência do que o
// LLM deve devolver. O resultado é o JSON cru do plano, com as chaves numa ordem fixa, para que a serialização seja estável byte a byte.

public enum EstiloDeRegras: String, Sendable, CaseIterable {
    case house, brazilianBass = "brazilian_bass", pianoHouse = "piano_house", bigRoom = "big_room", funk, garage, pop, synthPop = "synth_pop"
}

private extension EstiloDeRegras {
    /// O baixista do preset, onde o estilo dele não é o do kit.
    var baixista: InstrumentoDoPlano {
        var baixo = InstrumentoDoPlano(tipo: .baixo)
        switch self {
        case .house, .pianoHouse, .bigRoom, .funk: break
        case .brazilianBass, .garage: baixo.estilo = "tech_house"
        case .pop:
            baixo.estilo = "pop"
            baixo.timbre = "eletrico"
        case .synthPop:
            baixo.estilo = "pop"
            baixo.timbre = "sintetizador"
        }
        return baixo
    }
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

    /// O plano do estilo para a análise: a voz e os chops sobre loops do Catálogo de Sons, escolhidos pelo mesmo `RanqueadorDeSons` do agente
    /// (com `F-SONS-DO-CATALOGO` e `retrato`). Onde não há loop que sirva, tocam os stems originais: `bateria_original` com o stem `drums` e
    /// `harmonia_original` com `other`, `harmonia` ou `instrumental`; e, com `F-INSTRUMENTOS`, um baixista do app onde nenhum loop de baixo combina
    /// com os acordes.
    public func planejar(_ analise: Analise, stems: Set<String>?, flags: Set<FlagDoMotor.ID> = [],
                         retrato: RetratoDoCatalogo? = nil, indiceDeCatalogo: IndiceDoCatalogo? = nil,
                         detalhes: DetalhesDaAnalise? = nil) -> JSONValor {
        let refrao = Self.escolherRefrao(analise)
        let verso = Self.escolherVerso(analise, refrao)
        let bpm = bpmAjustado(analise.bpm)
        var paleta = PaletaDeLoops()
        if flags.contains(LimitesDoPlano.flagDosSons), let retrato, !retrato.recursos.isEmpty {
            paleta = PaletaDeLoops(analise: analise, secoes: refrao.id == verso.id ? [refrao] : [refrao, verso], bpm: bpm, kit: estilo == .funk ? .funk : .house,
                                   retrato: retrato, indice: indiceDeCatalogo, detalhes: detalhes)
        }
        // um baixista sem acorde medido tocaria no escuro
        let temMusicos = flags.contains(LimitesDoPlano.flagDosInstrumentos) && analise.acordes.contains { $0.tonica >= 0 }
        let c = Contexto(refrao: refrao, verso: verso, bpm: bpm, paleta: paleta, baixista: temMusicos ? estilo.baixista : nil, temBateria: stems?.contains("drums") ?? false,
                         temHarmonia: stems.map { !LimitesDoPlano.stemsDeHarmonia.isDisjoint(with: $0) } ?? false)
        return switch estilo {
        case .house: c.house()
        case .brazilianBass: c.brazilianBass()
        case .pianoHouse: c.pianoHouse()
        case .bigRoom: c.bigRoom()
        case .funk: c.funk()
        case .garage: c.garage()
        case .pop: c.pop()
        case .synthPop: c.synthPop()
        }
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

// MARK: - Loops

/// Os loops que o plano pode citar: os dois melhores de bateria e de percussão, para os drops e os builds não se repetirem, e o melhor de
/// baixo e de harmonia, que só tocam nas seções em que combinam com os acordes.
private struct PaletaDeLoops {
    /// A compatibilidade harmônica mínima de um loop tonal na seção.
    static let compatibilidadeMinima = 0.7

    var bateria: [String] = []
    var percussao: [String] = []
    var baixo: ResultadoDeSom?
    var harmonico: ResultadoDeSom?

    init() {}

    init(analise: Analise, secoes: [Secao], bpm: Double, kit: Kit, retrato: RetratoDoCatalogo, indice: IndiceDoCatalogo?, detalhes: DetalhesDaAnalise?) {
        let acordes = PerfilHarmonico.acordesPorSecao(analise: analise, detalhes: detalhes, transporSemitons: 0)
        func buscar(_ papel: PapelDoLoop, _ limite: Int) -> [ResultadoDeSom] {
            let consulta = papel.ehTonal
                ? ConsultaDeSons(papel: papel, secoes: secoes, bpmAlvo: bpm, acordesPorSecao: acordes, tomEfetivo: analise.tonalidade, kit: kit, limite: limite)
                : ConsultaDeSons(papel: papel, bpmAlvo: bpm, kit: kit, limite: limite)
            return RanqueadorDeSons.buscar(consulta, no: retrato, indice: indice)
        }
        bateria = buscar(.bateria, 2).map(\.recurso.id)
        percussao = buscar(.percussao, 2).map(\.recurso.id)
        baixo = buscar(.baixo, 1).first
        harmonico = buscar(.harmonico, 1).first
    }

    static func combina(_ som: ResultadoDeSom?, com fonte: String) -> String? {
        guard let som, !som.compatibilidadeIndisponivel, (som.compatibilidadePorSecao[fonte] ?? 0) >= compatibilidadeMinima else { return nil }
        return som.recurso.id
    }
}

/// O que uma seção pede; `bateriaB` e `percussaoB` são o segundo loop do papel, ou o primeiro quando só há um.
private enum Parte {
    case bateria, bateriaB, percussao, percussaoB, baixo, harmonia
}

// MARK: - Presets

private let chopsLongos = "x..x..x...x.x...x..x..x.x.x....."

/// Os dados que todos os presets usam.
private struct Contexto {
    let refrao: Secao
    let verso: Secao
    let bpm: Double
    let paleta: PaletaDeLoops
    let baixista: InstrumentoDoPlano?
    let temBateria: Bool
    let temHarmonia: Bool

    func plano(_ justificativa: String, _ cabecalho: [(String, JSONValor)], _ secoes: [JSONValor]) -> JSONValor {
        .objeto(ObjetoJSON([("justificativa", .texto(justificativa)), ("bpm", .real(bpm))] + cabecalho + [("secoes", .lista(secoes))]))
    }

    func chops(_ padrao: String, _ graus: JSONValor) -> JSONValor {
        ["padrao": .texto(padrao), "graus": graus, "fonte": .texto(refrao.id)]
    }

    /// Uma seção com as `partes` que existem: o loop do papel, ou o stem original no lugar dele. Uma seção que ficaria muda toca a voz com reverb.
    func secao(_ nome: String, _ compassos: Int, _ fonte: Secao, _ vocal: String, _ partes: [Parte], chops: JSONValor? = nil,
               fx: [String] = []) -> JSONValor {
        var loops: [JSONValor] = [], musicos: [JSONValor] = []
        var citados: Set<String> = []
        var bateriaOriginal = false, harmoniaOriginal = false
        func citar(_ id: String, _ papel: PapelDoLoop, _ volume: Double) {
            // um loop que serve de bateria e de percussão toca uma vez só na seção
            guard citados.insert(id).inserted else { return }
            loops.append(["id": .texto(id), "volume": .real(volume), "papel": .texto(papel.rawValue)])
        }
        for parte in partes {
            switch parte {
            case .bateria, .bateriaB:
                if let id = parte == .bateria ? paleta.bateria.first : paleta.bateria.last { citar(id, .bateria, 1.0) } else { bateriaOriginal = temBateria }
            case .percussao, .percussaoB:
                if let id = parte == .percussao ? paleta.percussao.first : paleta.percussao.last { citar(id, .percussao, 0.7) }
            case .baixo:
                if let id = PaletaDeLoops.combina(paleta.baixo, com: fonte.id) { citar(id, .baixo, 0.9) } else if let baixista { musicos = [baixista.paraDict()] }
            case .harmonia:
                if let id = PaletaDeLoops.combina(paleta.harmonico, com: fonte.id) { citar(id, .harmonico, 0.6) } else { harmoniaOriginal = temHarmonia }
            }
        }
        let muda = vocal == "nenhum" && chops == nil && loops.isEmpty && musicos.isEmpty && !bateriaOriginal && !harmoniaOriginal
        let modoDaVoz = muda ? "normal" : vocal
        let efeitos = muda && !fx.contains("reverb_no_vocal") ? fx + ["reverb_no_vocal"] : fx
        var s = ObjetoJSON([("nome", .texto(nome)), ("compassos", .inteiro(Int64(compassos))), ("fonte", .texto(fonte.id)), ("vocal", .texto(modoDaVoz))])
        if modoDaVoz == "loop" { s["loop_compassos"] = .inteiro(Int64(min(2, fonte.compassos))) }
        if bateriaOriginal { s["bateria_original"] = true }
        s["fx"] = .textos(efeitos)
        if harmoniaOriginal { s["harmonia_original"] = true }
        if let chops { s["chops"] = chops }
        if !loops.isEmpty { s["loops"] = .lista(loops) }
        if !musicos.isEmpty { s["instrumentos"] = .lista(musicos) }
        return .objeto(s)
    }

    /// O build: a voz picotada sobre a percussão, sem bateria nem baixo, com o filtro fechando e a pausa antes do drop.
    func build(_ compassos: Int = 8, segundo: Bool = false) -> JSONValor {
        secao("build", compassos, refrao, "stutter", [segundo ? .percussaoB : .percussao, .harmonia], fx: ["filtro_fechando", "pausa_antes_do_drop"])
    }

    func house() -> JSONValor {
        plano("Template house: o refrão (\(refrao.id)) vira os drops sobre loops de bateria, baixo e harmonia, o verso (\(verso.id)) aparece no break com "
                + "reverb e os builds picotam o refrão.",
              [("transpor_semitons", 0)], [
            secao("intro", 16, refrao, "nenhum", [.bateria, .percussao], fx: ["filtro_abrindo"]),
            build(), secao("drop", 16, refrao, "normal", [.bateria, .baixo, .harmonia]),
            secao("break", 8, verso, "normal", [.harmonia], fx: ["reverb_no_vocal"]),
            build(segundo: true), secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria, .percussao]),
        ])
    }

    func brazilianBass() -> JSONValor {
        let gancho = chops(chopsLongos, [5, 4, 5, 7, 5, 4, 3, 1, 3, 5])
        return plano("Preset Brazilian bass: loops de bateria e de baixo na frente e chops do refrão (\(refrao.id)) no primeiro drop.",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "nenhum", [.percussao, .harmonia], fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria, .baixo]),
            build(), secao("drop", 16, refrao, "nenhum", [.bateria, .percussao, .baixo], chops: gancho),
            secao("break", 8, verso, "normal", [.harmonia], fx: ["reverb_no_vocal"]),
            build(segundo: true), secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria, .percussao], fx: ["filtro_fechando"]),
        ])
    }

    func pianoHouse() -> JSONValor {
        plano("Preset piano house: o loop harmônico abre a música e volta em todas as partes, sobre bateria de house e \(refrao.id).",
              [("kit", "house"), ("transpor_semitons", 0)], [
            secao("intro", 8, verso, "nenhum", [.harmonia], fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria, .harmonia]),
            build(4), secao("drop", 16, refrao, "normal", [.bateria, .baixo, .harmonia]),
            secao("break", 8, verso, "normal", [.harmonia], fx: ["reverb_no_vocal"]),
            build(4, segundo: true), secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria, .harmonia], fx: ["filtro_fechando"]),
        ])
    }

    func bigRoom() -> JSONValor {
        plano("Preset big room: harmonia sozinha na intro e no break, builds longos com pausa e drops cheios sobre \(refrao.id), o último sem a voz.",
              [("kit", "house"), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "nenhum", [.harmonia], fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria, .harmonia]),
            build(), secao("drop", 16, refrao, "normal", [.bateria, .baixo, .harmonia]),
            secao("break", 8, verso, "normal", [.harmonia], fx: ["reverb_no_vocal"]),
            build(segundo: true), secao("drop", 16, refrao, "nenhum", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria], fx: ["filtro_fechando"]),
        ])
    }

    func funk() -> JSONValor {
        func breque(_ percussao: Parte) -> JSONValor {
            secao("breque", 4, refrao, "stutter", [percussao], fx: ["filtro_fechando", "pausa_antes_do_drop"])
        }
        return plano("Preset funk de baile: mix seca e saturada, loops de bateria e percussão na frente, a voz em loop na intro e breques picotados sobre "
                        + "\(refrao.id).",
                     [("kit", "funk"), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "loop", [.percussao], fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria, .percussao]),
            breque(.percussao), secao("drop", 16, refrao, "normal", [.bateria, .percussao, .baixo]),
            secao("respiro", 8, verso, "normal", [.harmonia], fx: ["reverb_no_vocal"]),
            breque(.percussaoB), secao("drop", 16, refrao, "normal", [.bateriaB, .percussaoB, .baixo]),
            secao("outro", 8, refrao, "nenhum", [.bateria, .percussao], fx: ["filtro_fechando"]),
        ])
    }

    func garage() -> JSONValor {
        let gancho = chops(chopsLongos, [5, 4, 5, 8, 7, 5, 4, 3, 1, 3])
        return plano("Preset UK garage: chops com swing de 60% sobre loops de bateria e de baixo, com o gancho de vocal chops de \(refrao.id).",
                     [("kit", "house"), ("swing", 0.2), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "nenhum", [.percussao, .harmonia], chops: gancho, fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria, .baixo]),
            build(4), secao("drop", 16, refrao, "nenhum", [.bateria, .percussao, .baixo], chops: gancho),
            build(4, segundo: true), secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria], chops: gancho, fx: ["filtro_fechando"]),
        ])
    }

    /// Forma de canção: verso contido, refrão que abre e uma camada guardada para o último refrão (skill `pop`).
    /// A subida e o refrão se chamam `build` e `drop` para o lint reconhecer os papéis.
    func pop() -> JSONValor {
        let gancho = chops("x.....x...x.....x.....x.........", [5, 3, 1, 5, 4])
        return plano("Preset pop: verso contido (\(verso.id)), refrão \(refrao.id) com a base inteira, uma novidade por vez e outro loop de bateria só no "
                        + "último refrão.",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "nenhum", [.harmonia], fx: ["filtro_abrindo"]),
            secao("verso", 16, verso, "normal", [.bateria]),
            secao("build", 8, verso, "normal", [.percussao, .harmonia], fx: ["pausa_antes_do_drop"]),
            secao("drop", 16, refrao, "normal", [.bateria, .harmonia]),
            secao("verso", 8, verso, "normal", [.bateria, .percussao]),
            secao("build", 8, refrao, "nenhum", [.percussao, .harmonia], chops: gancho, fx: ["filtro_fechando", "pausa_antes_do_drop"]),
            secao("drop", 16, refrao, "normal", [.bateria, .baixo, .harmonia]),
            secao("ponte", 8, refrao, "nenhum", [.harmonia], chops: gancho),
            secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]),
            secao("outro", 8, refrao, "nenhum", [.bateria], fx: ["filtro_fechando"]),
        ])
    }

    /// O gancho instrumental em seções próprias, sem a voz (skill `synth-pop`).
    func synthPop() -> JSONValor {
        func gancho(_ bateria: Parte) -> JSONValor { secao("gancho", 8, refrao, "nenhum", [bateria, .baixo, .harmonia]) }
        return plano("Preset synth-pop: loops de baixo e de harmonia pulsando, com um gancho instrumental sem voz depois de cada refrão (\(refrao.id)).",
                     [("kit", "house"), ("transpor_semitons", 0)], [
            secao("intro", 8, refrao, "nenhum", [.harmonia], fx: ["filtro_abrindo"]),
            gancho(.bateria), secao("verso", 16, verso, "normal", [.bateria, .baixo]),
            secao("build", 8, verso, "normal", [.percussao, .harmonia], fx: ["pausa_antes_do_drop"]),
            secao("drop", 16, refrao, "normal", [.bateria, .baixo, .harmonia]), gancho(.bateria),
            secao("verso", 8, verso, "normal", [.bateria, .percussao, .baixo]),
            build(segundo: true), secao("drop", 16, refrao, "normal", [.bateriaB, .baixo, .harmonia]), gancho(.bateriaB),
            secao("outro", 8, refrao, "nenhum", [.harmonia], fx: ["filtro_fechando"]),
        ])
    }
}
