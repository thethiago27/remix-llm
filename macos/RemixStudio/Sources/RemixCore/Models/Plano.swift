import Foundation

public enum Kit: String, Sendable, Hashable, CaseIterable { case house, funk }
public enum ModoVocal: String, Sendable, Hashable, CaseIterable { case normal, loop, stutter, nenhum }
public enum Efeito: String, Sendable, Hashable, CaseIterable {
    case filtroAbrindo = "filtro_abrindo", filtroFechando = "filtro_fechando", riser, virada
    case pausaAntesDoDrop = "pausa_antes_do_drop", reverbNoVocal = "reverb_no_vocal", sirene
    case roloDeCaixa = "rolo_de_caixa", impacto
}
public enum TimbreDoBaixo: String, Sendable, Hashable, CaseIterable { case sintetizado, b808 = "808", slap }
public enum Instrumento: String, Sendable, Hashable, CaseIterable { case supersaw, pluck, piano, orgao }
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

    public init(bpm: Double, secoes: [SecaoDoPlano]) {
        self.bpm = bpm
        self.secoes = secoes
    }

    public var totalCompassos: Int { secoes.reduce(0) { $0 + $1.compassos } }
}

// MARK: - Leitura (`Plano.de_dict`)

extension Plano {
    /// Lê um plano já aprovado por `validarPlano`, com a semântica do `Plano.de_dict` do Python, inclusive a do `or`: `fonte` nula vira `""`,
    /// `baixo` nulo vira `{}`, `graus` vazio ou nulo do baixo e dos chops vira `[1]`, `graus` nulo dos sintes vira `[]` e `tom.tonica` passa por
    /// `classeDaNota`. `bpm` pode ser inteiro ou real e chaves desconhecidas são ignoradas.
    public init(json: JSONValor) throws {
        guard case .objeto(let dados) = json else { throw ErroDeModelo("O plano precisa ser um objeto JSON.") }
        guard let bpm = dados["bpm"]?.comoDoublePython else { throw ErroDeModelo("Plano: 'bpm' precisa ser um número.") }
        guard case .lista(let itens)? = dados["secoes"] else { throw ErroDeModelo("Plano: 'secoes' precisa ser uma lista.") }
        var secoes: [SecaoDoPlano] = []
        for (i, item) in itens.enumerated() { secoes.append(try SecaoDoPlano(json: item, rotulo: "Plano: secoes[\(i)]")) }
        self.init(bpm: bpm, secoes: secoes)
        transporSemitons = try Leitura.inteiro(dados["transpor_semitons"], padrao: 0, "Plano: 'transpor_semitons'")
        justificativa = Leitura.texto(dados["justificativa"])
        if let k = dados["kit"] {
            guard case .texto(let t) = k, let kit = Kit(rawValue: t) else { throw ErroDeModelo("Plano: kit \(k.strPython) desconhecido.") }
            self.kit = kit
        }
        if let t = dados["tom"], t.ehVerdadeiro {
            guard case .objeto(let tom) = t, let tonica = classeDaNota(tom["tonica"]), case .texto(let m)? = tom["modo"], let modo = Modo(rawValue: m) else {
                throw ErroDeModelo("Plano: 'tom' precisa ser {\"tonica\": nota, \"modo\": \"maior\" | \"menor\"}.")
            }
            self.tom = Tonalidade(tonica: tonica, modo: modo)
        }
        swing = try Leitura.numero(dados["swing"], padrao: 0, "Plano: 'swing'")
    }
}

extension SecaoDoPlano {
    init(json: JSONValor, rotulo: String) throws {
        guard case .objeto(let s) = json else { throw ErroDeModelo("\(rotulo) precisa ser um objeto.") }
        guard case .texto(let nome)? = s["nome"] else { throw ErroDeModelo("\(rotulo): 'nome' precisa ser um texto.") }
        self.init(nome: nome, compassos: try Leitura.inteiro(s["compassos"], padrao: nil, "\(rotulo): 'compassos'"))
        fonte = Leitura.textoOuVazio(s["fonte"])
        if let v = s["vocal"] {
            guard case .texto(let t) = v, let modo = ModoVocal(rawValue: t) else { throw ErroDeModelo("\(rotulo): vocal \(v.strPython) desconhecido.") }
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
                guard case .texto(let x) = t, let timbre = TimbreDoBaixo(rawValue: x) else { throw ErroDeModelo("\(rotulo): baixo.timbre \(t.strPython) desconhecido.") }
                baixo.timbre = timbre
            }
            baixo.seguirOriginal = o["seguir_original"]?.ehVerdadeiro ?? false
            baixo.volume = try Leitura.numero(o["volume"], padrao: 1, "\(rotulo): baixo.volume")
        }
        if case .lista(let efeitos)? = s["fx"] {
            for e in efeitos {
                guard case .texto(let t) = e, let efeito = Efeito(rawValue: t) else { throw ErroDeModelo("\(rotulo): efeito \(e.strPython) desconhecido.") }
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
                    guard case .texto(let x) = p, let papel = Papel(rawValue: x) else { throw ErroDeModelo("\(rotulo): papel \(p.strPython) desconhecido.") }
                    sinte.papel = papel
                }
                sinte.padrao = Leitura.texto(o["padrao"])
                sinte.graus = try Leitura.listaDeInteiros(o["graus"], "\(rotulo): sintes[\(j)].graus")
                sinte.oitava = try Leitura.inteiro(o["oitava"], padrao: 0, "\(rotulo): sintes[\(j)].oitava")
                if let v = o["voicing"] {
                    guard case .texto(let x) = v, let voicing = Voicing(rawValue: x) else { throw ErroDeModelo("\(rotulo): voicing \(v.strPython) desconhecido.") }
                    sinte.voicing = voicing
                }
                sinte.seguirOriginal = o["seguir_original"]?.ehVerdadeiro ?? true
                sinte.volume = try Leitura.numero(o["volume"], padrao: 1, "\(rotulo): sintes[\(j)].volume")
                sintes.append(sinte)
            }
        }
    }
}

/// Conversões com a semântica de `int()`, `float()` e `x or default` do Python, só no que o `de_dict` usa.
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
        guard let x = v?.comoDoublePython else { throw ErroDeModelo("\(campo) precisa ser um número.") }
        return x
    }

    /// Texto, ou `""` quando ausente ou nulo (o campo não é validado como texto; o que não for texto vira `str(x)`).
    static func texto(_ v: JSONValor?) -> String {
        switch v {
        case nil, .nulo?: ""
        default: v!.strPython
        }
    }

    /// `s.get("fonte") or ""`.
    static func textoOuVazio(_ v: JSONValor?) -> String {
        guard let v, v.ehVerdadeiro else { return "" }
        return v.strPython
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
    /// O JSON de `Plano.para_dict()`: todos os campos, na ordem do `dataclass`.
    public func paraDict() -> JSONValor {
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
            return .objeto(ObjetoJSON([
                ("nome", .texto(s.nome)), ("compassos", .inteiro(Int64(s.compassos))), ("fonte", .texto(s.fonte)), ("vocal", .texto(s.vocal.rawValue)),
                ("loop_compassos", .inteiro(Int64(s.loopCompassos))), ("bateria_original", .booleano(s.bateriaOriginal)),
                ("kick", .texto(s.kick)), ("clap", .texto(s.clap)), ("hat", .texto(s.hat)), ("baixo", baixoJSON),
                ("fx", .lista(s.fx.map { .texto($0.rawValue) })), ("perc", .texto(s.perc)), ("harmonia_original", .booleano(s.harmoniaOriginal)),
                ("chops", chopsJSON), ("sintes", sintesJSON),
            ]))
        }
        let tomJSON: JSONValor = tom.map { .objeto(ObjetoJSON([("tonica", .texto(Notas.nomes[$0.tonica])), ("modo", .texto($0.modo.rawValue))])) } ?? .nulo
        return .objeto(ObjetoJSON([
            ("bpm", .real(bpm)), ("transpor_semitons", .inteiro(Int64(transporSemitons))), ("secoes", .lista(secoesJSON)),
            ("justificativa", .texto(justificativa)), ("kit", .texto(kit.rawValue)), ("tom", tomJSON), ("swing", .real(swing)),
        ]))
    }
}
