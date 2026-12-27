import Foundation

public enum Kit: String, Sendable, Hashable, CaseIterable {
    case house, funk, rock
    public static let paleta1: [Kit] = [.house, .funk]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}
public enum ModoVocal: String, Sendable, Hashable, CaseIterable { case normal, loop, stutter, nenhum }
public enum Efeito: String, Sendable, Hashable, CaseIterable {
    case filtroAbrindo = "filtro_abrindo", filtroFechando = "filtro_fechando"
    case pausaAntesDoDrop = "pausa_antes_do_drop", reverbNoVocal = "reverb_no_vocal"
    // paleta 2 (F-PALETA-2, tarefa 46.8b), no fim
    case paradaDeFita = "parada_de_fita", ecoNoVocal = "eco_no_vocal", gateRitmico = "gate_ritmico"
    public static let paleta1: [Efeito] = [.filtroAbrindo, .filtroFechando, .pausaAntesDoDrop, .reverbNoVocal]
    public var daPaleta2: Bool { !Self.paleta1.contains(self) }
}

/// As partes que os planos de antes de 24/12/2026 podiam trazer e que o remix não toca mais: a bateria, o baixo e os sintetizadores
/// programados, os efeitos sintetizados e a escolha de timbres. Um projeto com elas abre e é regravado como veio, e a validação e o motor o
/// recusam, pedindo um plano novo.
public enum PartesRemovidas {
    /// Os campos de `secoes[]`.
    public static let camposDaSecao = ["kick", "clap", "hat", "perc", "baixo", "sintes", "grave", "groove"]
    /// Os campos da raiz do plano.
    public static let camposDaRaiz = ["timbres"]
    public static let efeitos = ["riser", "virada", "sirene", "rolo_de_caixa", "impacto", "downlifter", "prato_reverso"]

    /// O campo pede som sintetizado. Um padrão vazio, um baixo sem `padrao` e uma lista sem camadas não pedem nada.
    static func pedeSom(_ campo: String, _ valor: JSONValor) -> Bool {
        guard valor.ehVerdadeiro else { return false }
        if campo == "baixo", case .objeto(let baixo) = valor { return baixo["padrao"]?.ehVerdadeiro ?? false }
        return true
    }

    /// O que o plano cita e não existe mais, na ordem em que aparece e sem repetir.
    public static func citadas(em plano: JSONValor) -> [String] {
        guard case .objeto(let raiz) = plano else { return [] }
        var nomes: [String] = []
        func anotar(_ nome: String) { if !nomes.contains(nome) { nomes.append(nome) } }
        if case .lista(let secoes)? = raiz["secoes"] {
            for case .objeto(let secao) in secoes {
                for campo in camposDaSecao { if let valor = secao[campo], pedeSom(campo, valor) { anotar(campo) } }
                if case .lista(let fx)? = secao["fx"] {
                    for case .texto(let efeito) in fx where efeitos.contains(efeito) { anotar(efeito) }
                }
            }
        }
        for campo in camposDaRaiz { if let valor = raiz[campo], pedeSom(campo, valor) { anotar(campo) } }
        return nomes
    }

    /// O erro da validação e o aviso da interface.
    public static func mensagem(_ citadas: [String]) -> String {
        "O plano usa sons sintetizados, que foram removidos (\(citadas.joined(separator: ", "))). Gere um plano novo, com loops em 'secoes[].loops'."
    }
}

public struct Chops: Sendable, Hashable {
    public var padrao: String
    public var graus = [1]
    public var fonte = ""
    public var volume = 1.0
    public init(padrao: String) { self.padrao = padrao }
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

    /// Os campos do formato 2, na ordem em que o escritor os grava. Um campo só entra junto da flag que o usa (D23): `breque` com a
    /// F-BREQUE-COM-CAUDA (34.12), e o primeiro da raiz, `saturacao`, com a F-SAT-NEURAL (47.9). O motor tem a mesma lista, nos
    /// `camposDoPlano` e `camposDaRaiz` de cada flag (render/flags/catalogo.cpp).
    public static let catalogo: [CampoDoFormato2] = [.breque, .saturacao, .master, .bateriaPecas, .reverb, .loops, .batidas, .volumes, .instrumentos, .memento]
}

/// Um loop do Catálogo de Sons citado em `secoes[].loops` (Requisito 10.1, F-SONS-DO-CATALOGO).
public struct LoopDoPlano: Sendable, Hashable, Codable {
    public var id: String
    public var volume: Double
    public var papel: PapelDoLoop?
    /// O primeiro e o último compasso da seção em que o loop toca, a partir de 1 e inclusivos; `nil` é o começo e o fim da seção.
    public var entra: Int?
    public var sai: Int?

    public init(id: String, volume: Double = 1.0, papel: PapelDoLoop? = nil, entra: Int? = nil, sai: Int? = nil) {
        self.id = id
        self.volume = volume
        self.papel = papel
        self.entra = entra
        self.sai = sai
    }

    /// Os compassos em que o loop toca numa seção de `compassos`, sempre dentro dela.
    public func intervalo(naSecaoDe compassos: Int) -> ClosedRange<Int> {
        let fim = max(1, compassos)
        let inicio = min(max(1, entra ?? 1), fim)
        return inicio...max(inicio, min(sai ?? fim, fim))
    }
}

/// Uma batida avulsa do Catálogo de Sons citada em `secoes[].batidas`: toca uma vez, no compasso (a partir de 1) e no tempo (1 a 4,99) da seção.
public struct BatidaDoPlano: Sendable, Hashable {
    public var id: String
    public var compasso: Int
    public var tempo: Double
    public var volume: Double
}

public struct SecaoDoPlano: Sendable, Hashable {
    public var nome: String
    public var compassos: Int
    public var fonte = ""
    public var vocal = ModoVocal.nenhum
    public var loopCompassos = 2
    public var bateriaOriginal = false
    public var fx: [Efeito] = []
    public var harmoniaOriginal = false
    public var chops: Chops?
    /// Loops do Catálogo de Sons que tocam só nesta seção (`F-SONS-DO-CATALOGO`, Requisito 10.1).
    public var loops: [LoopDoPlano] = []
    /// Os campos do formato 2 da seção (`CampoDoFormato2.catalogo`), como vieram no JSON, para chegarem ao motor e voltarem ao disco.
    public var camposDoFormato2 = ObjetoJSON()
    /// As batidas avulsas da seção, lidas do campo `batidas` do formato 2; os itens que o validador recusaria ficam de fora.
    public var batidas: [BatidaDoPlano] {
        guard case .lista(let itens)? = camposDoFormato2["batidas"] else { return [] }
        return itens.compactMap { item in
            guard case .texto(let id)? = item.campo("id"), case .inteiro(let compasso)? = item.campo("compasso") else { return nil }
            return BatidaDoPlano(id: id, compasso: Int(compasso), tempo: item.campo("tempo")?.comoNumero ?? 1, volume: item.campo("volume")?.comoNumero ?? 1)
        }
    }
    /// Os sons do Catálogo que a seção cita: os loops e, uma vez cada, as batidas avulsas.
    public var sonsCitados: [LoopDoPlano] {
        var vistos = Set(loops.map(\.id))
        return loops + batidas.filter { vistos.insert($0.id).inserted }.map { LoopDoPlano(id: $0.id, volume: $0.volume, papel: nil) }
    }
    /// O condicionamento espacial da seção para o master Atmos (tarefa 48.2): sobrescreve, chave a chave, o da raiz. Só a exportação Atmos o lê;
    /// o JSON que vai ao motor não o leva.
    public var espacial: EspacialDoPlano?
    /// As partes removidas (`PartesRemovidas`) que a seção trazia, como vieram no JSON: não tocam, e voltam ao disco para o plano antigo
    /// continuar reconhecível. Em `fx` ficam só os efeitos removidos.
    public var removidas = ObjetoJSON()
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
    /// As partes removidas da raiz (`timbres`), como nas seções.
    public var removidas = ObjetoJSON()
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

    /// O que o plano cita e o remix não toca mais; vazia num plano atual.
    public var partesRemovidas: [String] { PartesRemovidas.citadas(em: paraDict()) }
}

// MARK: - Leitura (`Plano.de_dict`)

extension Plano {
    /// Lê um plano já aprovado por `validarPlano`, com a semântica de `x or padrao`: `fonte` nula vira `""`, `graus` vazio ou nulo dos chops
    /// vira `[1]` e `tom.tonica` passa por `classeDaNota`. `bpm` pode ser inteiro ou real, chaves desconhecidas são ignoradas e as partes
    /// removidas ficam em `removidas`.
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
            secoes.append(try SecaoDoPlano(json: item, rotulo: "Plano: secoes[\(i)]", camposDoFormato2: campos))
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
        for campo in PartesRemovidas.camposDaRaiz {
            if let valor = dados[campo], PartesRemovidas.pedeSom(campo, valor) { removidas[campo] = valor }
        }
        if let e = dados["espacial"], e != .nulo { espacial = try EspacialDoPlano(json: e, rotulo: "Plano: 'espacial'") }
        for campo in campos where campo.nivel == .raiz {
            if let valor = dados[campo.nome], valor != .nulo { camposDaRaiz[campo.nome] = valor }
        }
    }
}

extension SecaoDoPlano {
    init(json: JSONValor, rotulo: String, camposDoFormato2 campos: [CampoDoFormato2] = CampoDoFormato2.catalogo) throws {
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
        for campo in campos where campo.nivel == .secao {
            if let valor = s[campo.nome], valor != .nulo { camposDoFormato2[campo.nome] = valor }
        }
        bateriaOriginal = s["bateria_original"]?.ehVerdadeiro ?? false
        harmoniaOriginal = s["harmonia_original"]?.ehVerdadeiro ?? false

        for campo in PartesRemovidas.camposDaSecao {
            if let valor = s[campo], PartesRemovidas.pedeSom(campo, valor) { removidas[campo] = valor }
        }
        if case .lista(let efeitos)? = s["fx"] {
            var fxRemovidos: [JSONValor] = []
            for e in efeitos {
                if case .texto(let t) = e, PartesRemovidas.efeitos.contains(t) { fxRemovidos.append(e); continue }
                guard case .texto(let t) = e, let efeito = Efeito(rawValue: t) else { throw ErroDeModelo("\(rotulo): efeito \(e.textoDoValor) desconhecido.") }
                fx.append(efeito)
            }
            if !fxRemovidos.isEmpty { removidas["fx"] = .lista(fxRemovidos) }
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
                func compasso(_ chave: String) throws -> Int? {
                    guard let valor = o[chave], valor != .nulo else { return nil }
                    return try Leitura.inteiro(valor, padrao: nil, "\(rotulo): loops[\(j)].\(chave)")
                }
                loops.append(LoopDoPlano(id: id, volume: volume, papel: papel, entra: try compasso("entra"), sai: try compasso("sai")))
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
            let chopsJSON: JSONValor = s.chops.map { c in
                .objeto(ObjetoJSON([("padrao", .texto(c.padrao)), ("graus", inteiros(c.graus)), ("fonte", .texto(c.fonte)), ("volume", .real(c.volume))]))
            } ?? .nulo
            var fxJSON: [JSONValor] = s.fx.map { .texto($0.rawValue) }
            if case .lista(let removidos)? = s.removidas["fx"] { fxJSON += removidos }
            var pares: [(String, JSONValor)] = [
                ("nome", .texto(s.nome)), ("compassos", .inteiro(Int64(s.compassos))), ("fonte", .texto(s.fonte)), ("vocal", .texto(s.vocal.rawValue)),
                ("loop_compassos", .inteiro(Int64(s.loopCompassos))), ("bateria_original", .booleano(s.bateriaOriginal)),
                ("fx", .lista(fxJSON)), ("harmonia_original", .booleano(s.harmoniaOriginal)), ("chops", chopsJSON),
            ]
            if comEspacial, let e = s.espacial { pares.append(("espacial", e.paraDict())) }
            if !s.loops.isEmpty {
                let loopsJSON = JSONValor.lista(s.loops.map { loop in
                    var lp: [(String, JSONValor)] = [("id", .texto(loop.id)), ("volume", .real(loop.volume))]
                    if let p = loop.papel { lp.append(("papel", .texto(p.rawValue))) }
                    if let entra = loop.entra { lp.append(("entra", .inteiro(Int64(entra)))) }
                    if let sai = loop.sai { lp.append(("sai", .inteiro(Int64(sai)))) }
                    return .objeto(ObjetoJSON(lp))
                })
                pares.append(("loops", loopsJSON))
            }
            for par in s.camposDoFormato2.pares where par.chave != "loops" { pares.append((par.chave, par.valor)) }
            for par in s.removidas.pares where par.chave != "fx" { pares.append((par.chave, par.valor)) }
            return .objeto(ObjetoJSON(pares))
        }
        let tomJSON: JSONValor = tom.map { .objeto(ObjetoJSON([("tonica", .texto(Notas.nomes[$0.tonica])), ("modo", .texto($0.modo.rawValue))])) } ?? .nulo
        let comCampos = !camposDaRaiz.pares.isEmpty
            || secoes.contains { !$0.loops.isEmpty || $0.camposDoFormato2.pares.contains { $0.chave != "loops" } }
        var pares: [(String, JSONValor)] = comCampos ? [("formato", .inteiro(2))] : []
        pares += [
            ("bpm", .real(bpm)), ("transpor_semitons", .inteiro(Int64(transporSemitons))), ("secoes", .lista(secoesJSON)),
            ("justificativa", .texto(justificativa)), ("kit", .texto(kit.rawValue)), ("tom", tomJSON), ("swing", .real(swing)),
        ]
        if comEspacial, let e = espacial { pares.append(("espacial", e.paraDict())) }
        for par in removidas.pares { pares.append((par.chave, par.valor)) }
        for par in camposDaRaiz.pares { pares.append((par.chave, par.valor)) }
        return .objeto(ObjetoJSON(pares))
    }
}
