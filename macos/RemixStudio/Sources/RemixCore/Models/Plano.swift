import Foundation

public enum Kit: String, Sendable, Hashable, CaseIterable {
    case house, funk, rock
    public static let paleta1: [Kit] = [.house, .funk]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}
public enum ModoVocal: String, Sendable, Hashable, CaseIterable { case normal, loop, stutter, nenhum }
public enum Efeito: String, Sendable, Hashable, CaseIterable {
    case filtroAbrindo = "filtro_abrindo", filtroFechando = "filtro_fechando", riser, virada
    case pausaAntesDoDrop = "pausa_antes_do_drop", reverbNoVocal = "reverb_no_vocal", sirene
    case roloDeCaixa = "rolo_de_caixa", impacto
    // paleta 2 (F-PALETA-2, tarefa 46.8b), no fim
    case downlifter, pratoReverso = "prato_reverso", paradaDeFita = "parada_de_fita", ecoNoVocal = "eco_no_vocal", gateRitmico = "gate_ritmico"
    public static let paleta1: [Efeito] = [.filtroAbrindo, .filtroFechando, .riser, .virada, .pausaAntesDoDrop, .reverbNoVocal, .sirene,
                                           .roloDeCaixa, .impacto]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}
/// Os valores da paleta 2 (`F-PALETA-2`, tarefa 46.8) ficam no fim, nunca no meio, como no motor, e só valem com a flag. Quem sorteia ou lista
/// a paleta de sempre usa `paleta1`, nunca `allCases`.
public enum TimbreDoBaixo: String, Sendable, Hashable, CaseIterable {
    case sintetizado, b808 = "808", slap
    case reese, baixoEletrico = "baixo_eletrico"
    public static let paleta1: [TimbreDoBaixo] = [.sintetizado, .b808, .slap]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}
public enum Instrumento: String, Sendable, Hashable, CaseIterable {
    case supersaw, pluck, piano, orgao
    case pad, stab, lead, acid, sino, guitarra
    public static let paleta1: [Instrumento] = [.supersaw, .pluck, .piano, .orgao]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}
public enum Papel: String, Sendable, Hashable, CaseIterable { case acordes, arpejo, melodia }
public enum Voicing: String, Sendable, Hashable, CaseIterable { case triade, cinco = "5", setima = "7" }

public struct Baixo: Sendable, Hashable {
    public var padrao = ""
    public var graus = [1]
    public var timbre = TimbreDoBaixo.sintetizado
    public var seguirOriginal = false
    public var volume = 1.0
    public init() {}
}

public struct Chops: Sendable, Hashable {
    public var padrao: String
    public var graus = [1]
    public var fonte = ""
    public var volume = 1.0
    public init(padrao: String) { self.padrao = padrao }
}

public struct Sinte: Sendable, Hashable {
    public var instrumento: Instrumento
    public var papel = Papel.acordes
    public var padrao = ""
    public var graus: [Int] = []
    public var oitava = 0
    public var voicing = Voicing.triade
    public var seguirOriginal = true
    public var volume = 1.0
    public init(instrumento: Instrumento) { self.instrumento = instrumento }
}

/// Um campo do formato 2 do plano (D23, Modelo 9, tarefa 33.5): o nome da chave em `secoes[]` (ou na raiz do plano, desde a 47.9), a flag do
/// motor que o honra e a validação dele, que devolve as mensagens de erro (com o prefixo da seção) e recebe a seção inteira, para as regras
/// entre campos. Um campo da raiz recebe o plano inteiro e o prefixo vazio.
public struct CampoDoFormato2: Sendable {
    /// Onde o campo mora: em cada seção (`secoes[].grave`) ou na raiz do plano (`saturacao`, 47.9).
    public enum Nivel: Sendable { case secao, raiz }

    public let nome: String
    public let flag: FlagDoMotor.ID
    public let nivel: Nivel
    public let validar: @Sendable (_ valor: JSONValor, _ secao: ObjetoJSON, _ prefixo: String) -> [String]

    public init(nome: String, flag: FlagDoMotor.ID, nivel: Nivel = .secao,
                validar: @escaping @Sendable (_ valor: JSONValor, _ secao: ObjetoJSON, _ prefixo: String) -> [String]) {
        self.nome = nome
        self.flag = flag
        self.nivel = nivel
        self.validar = validar
    }

    /// Os campos do formato 2, na ordem em que o escritor os grava. Nasce vazio, como o catálogo de flags do motor: um campo só entra junto da
    /// flag que o usa (D23): `grave` com a F-GRAVE-DUCK (34.1), `breque` com a F-BREQUE-COM-CAUDA (34.12) e `groove` com a F-GROOVE-SIMBOLICO
    /// (47.1), e o primeiro da raiz, `saturacao`, com a F-SAT-NEURAL (47.9). O motor tem a mesma lista, nos `camposDoPlano` e `camposDaRaiz` de
    /// cada flag (render/flags/catalogo.cpp).
    public static let catalogo: [CampoDoFormato2] = [.grave, .breque, .groove, .saturacao, .master, .bateriaPecas, .reverb, .loops, .timbres]
}

/// Um loop do Catálogo de Sons citado em `secoes[].loops` (Requisito 10.1, F-SONS-DO-CATALOGO).
public struct LoopDoPlano: Sendable, Hashable, Codable {
    public var id: String
    public var volume: Double
    public var papel: PapelDoLoop?

    public init(id: String, volume: Double = 1.0, papel: PapelDoLoop? = nil) {
        self.id = id
        self.volume = volume
        self.papel = papel
    }
}

/// Escolha explícita de timbres do sampler e kit de bateria na raiz do plano (Requisito 10.2, F-SONS-DO-CATALOGO).
public struct TimbresDoPlano: Sendable, Hashable, Codable {
    public var sintes: [String: String]?
    public var baixo: [String: String]?
    public var bateria: String?

    public init(sintes: [String: String]? = nil, baixo: [String: String]? = nil, bateria: String? = nil) {
        self.sintes = sintes
        self.baixo = baixo
        self.bateria = bateria
    }
}

public struct SecaoDoPlano: Sendable, Hashable {
    public var nome: String
    public var compassos: Int
    public var fonte = ""
    public var vocal = ModoVocal.nenhum
    public var loopCompassos = 2
    public var bateriaOriginal = false
    public var kick = ""
    public var clap = ""
    public var hat = ""
    public var perc = ""
    public var baixo = Baixo()
    public var fx: [Efeito] = []
    public var harmoniaOriginal = false
    public var chops: Chops?
    public var sintes: [Sinte] = []
    /// Loops do Catálogo de Sons que tocam só nesta seção (`F-SONS-DO-CATALOGO`, Requisito 10.1).
    public var loops: [LoopDoPlano] = []
    /// Os campos do formato 2 da seção (`CampoDoFormato2.catalogo`), como vieram no JSON, para chegarem ao motor e voltarem ao disco.
    public var camposDoFormato2 = ObjetoJSON()
    /// O condicionamento espacial da seção para o master Atmos (tarefa 48.2): sobrescreve, chave a chave, o da raiz. Só a exportação Atmos o lê;
    /// o JSON que vai ao motor não o leva.
    public var espacial: EspacialDoPlano?
    public init(nome: String, compassos: Int) {
        self.nome = nome
        self.compassos = compassos
    }
}

public struct Plano: Sendable, Hashable {
    public var bpm: Double
    public var transporSemitons = 0
    public var secoes: [SecaoDoPlano]
    public var justificativa = ""
    public var kit = Kit.house
    public var tom: Tonalidade?
    public var swing = 0.0
    /// Timbres explícitos do catálogo (`F-SONS-DO-CATALOGO`, Requisito 10.2).
    public var timbres: TimbresDoPlano?
    /// Os campos do formato 2 da raiz do plano (`CampoDoFormato2.catalogo` com o nível raiz), como vieram no JSON (47.9).
    public var camposDaRaiz = ObjetoJSON()
    /// O condicionamento espacial do master Atmos (tarefa 48.2): sem ele, o do `kit`. Só a exportação Atmos o lê; o JSON que vai ao motor não o
    /// leva, então o render estéreo não muda.
    public var espacial: EspacialDoPlano?

    public init(bpm: Double, secoes: [SecaoDoPlano]) {
        self.bpm = bpm
        self.secoes = secoes
    }

    public var totalCompassos: Int { secoes.reduce(0) { $0 + $1.compassos } }
}

// MARK: - Leitura (`Plano.de_dict`)

extension Plano {
    /// Lê um plano já aprovado por `validarPlano`, com a semântica de `x or padrao`: `fonte` nula vira `""`,
    /// `baixo` nulo vira `{}`, `graus` vazio ou nulo do baixo e dos chops vira `[1]`, `graus` nulo dos sintes vira `[]` e `tom.tonica` passa por
    /// `classeDaNota`. `bpm` pode ser inteiro ou real e chaves desconhecidas são ignoradas.
    public init(json: JSONValor) throws { try self.init(json: json, camposDoFormato2: CampoDoFormato2.catalogo) }

    /// O mesmo, com os campos do formato 2 dados (os testes usam um catálogo sintético, porque o de verdade nasce vazio).
    init(json: JSONValor, camposDoFormato2 campos: [CampoDoFormato2]) throws {
        guard case .objeto(let dados) = json else { throw ErroDeModelo("O plano precisa ser um objeto JSON.") }
        // sem "formato", o plano já é do formato 2 (padrão desde a R9); com ele, só o inteiro 2, como no validador e no motor
        if let formato = dados["formato"], formato != .inteiro(2) { throw ErroDeModelo("Plano: 'formato' só aceita o inteiro 2.") }
        guard let bpm = dados["bpm"]?.comoNumero else { throw ErroDeModelo("Plano: 'bpm' precisa ser um número.") }
        guard case .lista(let itens)? = dados["secoes"] else { throw ErroDeModelo("Plano: 'secoes' precisa ser uma lista.") }
        var secoes: [SecaoDoPlano] = []
        for (i, item) in itens.enumerated() {
            var secao = try SecaoDoPlano(json: item, rotulo: "Plano: secoes[\(i)]")
            if case .objeto(let s) = item {
                for campo in campos where campo.nivel == .secao {
                    if let valor = s[campo.nome], valor != .nulo { secao.camposDoFormato2[campo.nome] = valor }
                }
            }
            secoes.append(secao)
        }
        self.init(bpm: bpm, secoes: secoes)
        transporSemitons = try Leitura.inteiro(dados["transpor_semitons"], padrao: 0, "Plano: 'transpor_semitons'")
        justificativa = Leitura.texto(dados["justificativa"])
        if let k = dados["kit"] {
            guard case .texto(let t) = k, let kit = Kit(rawValue: t) else { throw ErroDeModelo("Plano: kit \(k.textoDoValor) desconhecido.") }
            self.kit = kit
        }
        if let t = dados["tom"], t.ehVerdadeiro {
            guard case .objeto(let tom) = t, let tonica = classeDaNota(tom["tonica"]), case .texto(let m)? = tom["modo"], let modo = Modo(rawValue: m) else {
                throw ErroDeModelo("Plano: 'tom' precisa ser {\"tonica\": nota, \"modo\": \"maior\" | \"menor\"}.")
            }
            self.tom = Tonalidade(tonica: tonica, modo: modo)
        }
        swing = try Leitura.numero(dados["swing"], padrao: 0, "Plano: 'swing'")
        if let t = dados["timbres"], t != .nulo {
            self.timbres = try TimbresDoPlano(json: t, rotulo: "Plano: 'timbres'")
        }
        if let e = dados["espacial"], e != .nulo { espacial = try EspacialDoPlano(json: e, rotulo: "Plano: 'espacial'") }
        for campo in campos where campo.nivel == .raiz {
            if let valor = dados[campo.nome], valor != .nulo { camposDaRaiz[campo.nome] = valor }
        }
    }
}

extension TimbresDoPlano {
    init(json: JSONValor, rotulo: String) throws {
        guard case .objeto(let o) = json else { throw ErroDeModelo("\(rotulo) precisa ser um objeto.") }
        var sintesMap: [String: String]?
        if let s = o["sintes"], s != .nulo {
            guard case .objeto(let so) = s else { throw ErroDeModelo("\(rotulo).sintes precisa ser um objeto.") }
            var mapa: [String: String] = [:]
            for par in so.pares {
                guard case .texto(let id) = par.valor else { throw ErroDeModelo("\(rotulo).sintes.\(par.chave) precisa ser um texto.") }
                mapa[par.chave] = id
            }
            sintesMap = mapa
        }
        var baixoMap: [String: String]?
        if let b = o["baixo"], b != .nulo {
            guard case .objeto(let bo) = b else { throw ErroDeModelo("\(rotulo).baixo precisa ser um objeto.") }
            var mapa: [String: String] = [:]
            for par in bo.pares {
                guard case .texto(let id) = par.valor else { throw ErroDeModelo("\(rotulo).baixo.\(par.chave) precisa ser um texto.") }
                mapa[par.chave] = id
            }
            baixoMap = mapa
        }
        var bateriaID: String?
        if let bat = o["bateria"], bat != .nulo {
            guard case .texto(let id) = bat else { throw ErroDeModelo("\(rotulo).bateria precisa ser um texto.") }
            bateriaID = id
        }
        self.init(sintes: sintesMap, baixo: baixoMap, bateria: bateriaID)
    }

    func paraDict() -> JSONValor {
        var pares: [(String, JSONValor)] = []
        if let sintes {
            pares.append(("sintes", .objeto(ObjetoJSON(sintes.sorted { $0.key < $1.key }.map { ($0.key, .texto($0.value)) }))))
        }
        if let baixo {
            pares.append(("baixo", .objeto(ObjetoJSON(baixo.sorted { $0.key < $1.key }.map { ($0.key, .texto($0.value)) }))))
        }
        if let bateria {
            pares.append(("bateria", .texto(bateria)))
        }
        return .objeto(ObjetoJSON(pares))
    }
}

extension SecaoDoPlano {
    init(json: JSONValor, rotulo: String) throws {
        guard case .objeto(let s) = json else { throw ErroDeModelo("\(rotulo) precisa ser um objeto.") }
        guard case .texto(let nome)? = s["nome"] else { throw ErroDeModelo("\(rotulo): 'nome' precisa ser um texto.") }
        self.init(nome: nome, compassos: try Leitura.inteiro(s["compassos"], padrao: nil, "\(rotulo): 'compassos'"))
        fonte = Leitura.textoOuVazio(s["fonte"])
        if let v = s["vocal"] {
            guard case .texto(let t) = v, let modo = ModoVocal(rawValue: t) else { throw ErroDeModelo("\(rotulo): vocal \(v.textoDoValor) desconhecido.") }
            vocal = modo
        }
        if vocal == .loop {
            loopCompassos = try Leitura.inteiro(s["loop_compassos"], padrao: 2, "\(rotulo): 'loop_compassos'")
        } else {
            loopCompassos = (try? Leitura.inteiro(s["loop_compassos"], padrao: 2, "\(rotulo): 'loop_compassos'")) ?? 2
        }
        bateriaOriginal = s["bateria_original"]?.ehVerdadeiro ?? false
        kick = Leitura.texto(s["kick"])
        clap = Leitura.texto(s["clap"])
        hat = Leitura.texto(s["hat"])
        perc = Leitura.texto(s["perc"])
        harmoniaOriginal = s["harmonia_original"]?.ehVerdadeiro ?? false

        if let b = s["baixo"], b.ehVerdadeiro {  // `s.get("baixo") or {}`
            guard case .objeto(let o) = b else { throw ErroDeModelo("\(rotulo): 'baixo' precisa ser um objeto.") }
            baixo.padrao = Leitura.texto(o["padrao"])
            let graus = try Leitura.listaDeInteiros(o["graus"], "\(rotulo): baixo.graus")
            baixo.graus = graus.isEmpty ? [1] : graus
            if let t = o["timbre"] {
                guard case .texto(let x) = t, let timbre = TimbreDoBaixo(rawValue: x) else { throw ErroDeModelo("\(rotulo): baixo.timbre \(t.textoDoValor) desconhecido.") }
                baixo.timbre = timbre
            }
            baixo.seguirOriginal = o["seguir_original"]?.ehVerdadeiro ?? false
            baixo.volume = try Leitura.numero(o["volume"], padrao: 1, "\(rotulo): baixo.volume")
        }
        if case .lista(let efeitos)? = s["fx"] {
            for e in efeitos {
                guard case .texto(let t) = e, let efeito = Efeito(rawValue: t) else { throw ErroDeModelo("\(rotulo): efeito \(e.textoDoValor) desconhecido.") }
                fx.append(efeito)
            }
        }
        if let c = s["chops"], c.ehVerdadeiro {  // `if s.get("chops")`
            guard case .objeto(let o) = c else { throw ErroDeModelo("\(rotulo): 'chops' precisa ser um objeto.") }
            var chops = Chops(padrao: Leitura.texto(o["padrao"]))
            let graus = try Leitura.listaDeInteiros(o["graus"], "\(rotulo): chops.graus")
            chops.graus = graus.isEmpty ? [1] : graus
            chops.fonte = Leitura.textoOuVazio(o["fonte"])
            chops.volume = try Leitura.numero(o["volume"], padrao: 1, "\(rotulo): chops.volume")
            self.chops = chops
        }
        if case .lista(let camadas)? = s["sintes"] {
            for (j, c) in camadas.enumerated() {
                guard case .objeto(let o) = c, case .texto(let nomeDoInstrumento)? = o["instrumento"], let instrumento = Instrumento(rawValue: nomeDoInstrumento) else {
                    throw ErroDeModelo("\(rotulo): sintes[\(j)] precisa ter um instrumento válido.")
                }
                var sinte = Sinte(instrumento: instrumento)
                if let p = o["papel"] {
                    guard case .texto(let x) = p, let papel = Papel(rawValue: x) else { throw ErroDeModelo("\(rotulo): papel \(p.textoDoValor) desconhecido.") }
                    sinte.papel = papel
                }
                sinte.padrao = Leitura.texto(o["padrao"])
                sinte.graus = try Leitura.listaDeInteiros(o["graus"], "\(rotulo): sintes[\(j)].graus")
                sinte.oitava = try Leitura.inteiro(o["oitava"], padrao: 0, "\(rotulo): sintes[\(j)].oitava")
                if let v = o["voicing"] {
                    guard case .texto(let x) = v, let voicing = Voicing(rawValue: x) else { throw ErroDeModelo("\(rotulo): voicing \(v.textoDoValor) desconhecido.") }
                    sinte.voicing = voicing
                }
                sinte.seguirOriginal = o["seguir_original"]?.ehVerdadeiro ?? true
                sinte.volume = try Leitura.numero(o["volume"], padrao: 1, "\(rotulo): sintes[\(j)].volume")
                sintes.append(sinte)
            }
        }
        if case .lista(let listaLoops)? = s["loops"] {
            for (j, item) in listaLoops.enumerated() {
                guard case .objeto(let o) = item, case .texto(let id)? = o["id"] else {
                    throw ErroDeModelo("\(rotulo): loops[\(j)] precisa ter 'id' em texto.")
                }
                let volume = try Leitura.numero(o["volume"], padrao: 1.0, "\(rotulo): loops[\(j)].volume")
                var papel: PapelDoLoop?
                if let p = o["papel"], p != .nulo {
                    guard case .texto(let t) = p, let parsed = PapelDoLoop(rawValue: t) else {
                        throw ErroDeModelo("\(rotulo): loops[\(j)].papel \(p.textoDoValor) desconhecido.")
                    }
                    papel = parsed
                }
                loops.append(LoopDoPlano(id: id, volume: volume, papel: papel))
            }
        }
        if let e = s["espacial"], e != .nulo { espacial = try EspacialDoPlano(json: e, rotulo: "\(rotulo): 'espacial'") }
    }
}

/// Conversões com a semântica de `int()`, `float()` e `x or padrao`, só no que a leitura do plano usa.
enum Leitura {
    static func inteiro(_ v: JSONValor?, padrao: Int?, _ campo: String) throws -> Int {
        switch v {
        case nil: if let padrao { return padrao }
        case .inteiro(let i)?: return Int(i)
        case .real(let x)? where x.isFinite && abs(x) < 1e15: return Int(x)  // int(2.9) == 2
        case .booleano(let b)?: return b ? 1 : 0
        default: break
        }
        throw ErroDeModelo("\(campo) precisa ser um inteiro.")
    }

    static func numero(_ v: JSONValor?, padrao: Double, _ campo: String) throws -> Double {
        if v == nil { return padrao }
        if case .booleano(let b)? = v { return b ? 1 : 0 }
        guard let x = v?.comoNumero else { throw ErroDeModelo("\(campo) precisa ser um número.") }
        return x
    }

    /// Texto, ou `""` quando ausente ou nulo (o campo não é validado como texto; o que não for texto vira `str(x)`).
    static func texto(_ v: JSONValor?) -> String {
        switch v {
        case nil, .nulo?: ""
        default: v!.textoDoValor
        }
    }

    /// `s.get("fonte") or ""`.
    static func textoOuVazio(_ v: JSONValor?) -> String {
        guard let v, v.ehVerdadeiro else { return "" }
        return v.textoDoValor
    }

    /// `tuple(x or ())`: ausente, nulo e lista vazia dão `[]`.
    static func listaDeInteiros(_ v: JSONValor?, _ campo: String) throws -> [Int] {
        guard let v, v.ehVerdadeiro else { return [] }
        guard case .lista(let itens) = v else { throw ErroDeModelo("\(campo) precisa ser uma lista.") }
        return try itens.map { try inteiro($0, padrao: nil, campo) }
    }
}

// MARK: - Escrita (`Plano.para_dict`)

extension Plano {
    /// O JSON do plano: todos os campos, numa ordem fixa. Com algum campo do formato 2, ele vai depois dos campos de
    /// sempre da seção, e o plano ganha `"formato": 2` na frente (Requisito 37.2); sem nenhum, o JSON é o de sempre. O `espacial` (48.2), quando
    /// há, vem antes dos campos do formato 2, na seção e na raiz, e não pede o `"formato": 2`.
    public func paraDict() -> JSONValor { paraDict(comEspacial: true) }

    /// O JSON que vai ao motor: o de `paraDict()` sem o `espacial` (48.2), que só a exportação Atmos lê.
    func paraDictDoMotor() -> JSONValor { paraDict(comEspacial: false) }

    private func paraDict(comEspacial: Bool) -> JSONValor {
        func inteiros(_ x: [Int]) -> JSONValor { .lista(x.map { .inteiro(Int64($0)) }) }
        let secoesJSON: [JSONValor] = secoes.map { s in
            let baixoJSON = JSONValor.objeto(ObjetoJSON([
                ("padrao", .texto(s.baixo.padrao)), ("graus", inteiros(s.baixo.graus)), ("timbre", .texto(s.baixo.timbre.rawValue)),
                ("seguir_original", .booleano(s.baixo.seguirOriginal)), ("volume", .real(s.baixo.volume)),
            ]))
            let chopsJSON: JSONValor = s.chops.map { c in
                .objeto(ObjetoJSON([("padrao", .texto(c.padrao)), ("graus", inteiros(c.graus)), ("fonte", .texto(c.fonte)), ("volume", .real(c.volume))]))
            } ?? .nulo
            let sintesJSON = JSONValor.lista(s.sintes.map { c in
                .objeto(ObjetoJSON([
                    ("instrumento", .texto(c.instrumento.rawValue)), ("papel", .texto(c.papel.rawValue)), ("padrao", .texto(c.padrao)),
                    ("graus", inteiros(c.graus)), ("oitava", .inteiro(Int64(c.oitava))), ("voicing", .texto(c.voicing.rawValue)),
                    ("seguir_original", .booleano(c.seguirOriginal)), ("volume", .real(c.volume)),
                ]))
            })
            var pares: [(String, JSONValor)] = [
                ("nome", .texto(s.nome)), ("compassos", .inteiro(Int64(s.compassos))), ("fonte", .texto(s.fonte)), ("vocal", .texto(s.vocal.rawValue)),
                ("loop_compassos", .inteiro(Int64(s.loopCompassos))), ("bateria_original", .booleano(s.bateriaOriginal)),
                ("kick", .texto(s.kick)), ("clap", .texto(s.clap)), ("hat", .texto(s.hat)), ("baixo", baixoJSON),
                ("fx", .lista(s.fx.map { .texto($0.rawValue) })), ("perc", .texto(s.perc)), ("harmonia_original", .booleano(s.harmoniaOriginal)),
                ("chops", chopsJSON), ("sintes", sintesJSON),
            ]
            if comEspacial, let e = s.espacial { pares.append(("espacial", e.paraDict())) }
            if !s.loops.isEmpty {
                let loopsJSON = JSONValor.lista(s.loops.map { loop in
                    var lp: [(String, JSONValor)] = [("id", .texto(loop.id)), ("volume", .real(loop.volume))]
                    if let p = loop.papel { lp.append(("papel", .texto(p.rawValue))) }
                    return .objeto(ObjetoJSON(lp))
                })
                pares.append(("loops", loopsJSON))
            }
            for par in s.camposDoFormato2.pares where par.chave != "loops" { pares.append((par.chave, par.valor)) }
            return .objeto(ObjetoJSON(pares))
        }
        let tomJSON: JSONValor = tom.map { .objeto(ObjetoJSON([("tonica", .texto(Notas.nomes[$0.tonica])), ("modo", .texto($0.modo.rawValue))])) } ?? .nulo
        let camposRaizSemTimbres = camposDaRaiz.pares.filter { $0.chave != "timbres" }
        let comCampos = !camposRaizSemTimbres.isEmpty || timbres != nil
            || secoes.contains { !$0.loops.isEmpty || $0.camposDoFormato2.pares.contains { $0.chave != "loops" } }
        var pares: [(String, JSONValor)] = comCampos ? [("formato", .inteiro(2))] : []
        pares += [
            ("bpm", .real(bpm)), ("transpor_semitons", .inteiro(Int64(transporSemitons))), ("secoes", .lista(secoesJSON)),
            ("justificativa", .texto(justificativa)), ("kit", .texto(kit.rawValue)), ("tom", tomJSON), ("swing", .real(swing)),
        ]
        if comEspacial, let e = espacial { pares.append(("espacial", e.paraDict())) }
        if let timbres { pares.append(("timbres", timbres.paraDict())) }
        for par in camposRaizSemTimbres { pares.append((par.chave, par.valor)) }
        return .objeto(ObjetoJSON(pares))
    }
}
