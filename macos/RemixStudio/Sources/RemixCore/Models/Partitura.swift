import Foundation

// Tarefa 46.1 (design de 08/12/2026, `docs/superpowers/specs/2026-12-08-partitura-react-instrumentos-design.md`, seção 5.1): a partitura do
// remix. É o plano do produtor antes dos padrões: o conceito, o gancho, as seções com a energia pretendida e a função, quem toca em cada uma por
// naipe (a orquestração) e os riscos previstos. Nos planejadores agênticos o agente a registra antes do plano; nos outros caminhos ela é derivada
// do plano. A validação opera sobre o JSON cru, é total (nenhum JSON a derruba) e junta todos os erros, como a do plano.

/// Os naipes da partitura, na ordem em que são escritos.
public enum NaipeDaPartitura: String, Sendable, Hashable, CaseIterable {
    case bateria, grave, harmonia, voz, transicao

    /// O vocabulário fechado do naipe, derivado do plano, com a paleta 2 (46.8) no fim. A partitura derivada e a lida do disco aceitam a paleta 2
    /// sempre, porque o plano dela já passou pela validação com as flags do job; a do agente só pode usá-la com a `F-PALETA-2`, o que a 46.4
    /// confere ao registrá-la.
    public var vocabulario: [String] {
        switch self {
        case .bateria: ["loop_bateria", "loop_percussao", "bateria_original", "musico_bateria"]
        case .grave: ["loop_baixo", "musico_baixo"]
        case .harmonia: ["loop_harmonico", "loop_textura", "harmonia_original", "musico_teclas", "musico_pad"]
        case .voz: ["voz", "chops"]
        case .transicao: LimitesDoPlano.efeitos + LimitesDoPlano.efeitosDaPaleta2
        }
    }

    /// O que as partituras gravadas antes de 24/12/2026 ainda podem citar: os instrumentos programados, que o remix não toca mais, e o naipe
    /// `melodia`, que só tinha eles. A leitura do disco aceita; a partitura nova do agente, não.
    static let itensAntigos: Set<String> = Set(["kick", "clap", "hat", "perc", "sintetizado", "808", "slap", "reese", "baixo_eletrico", "supersaw",
                                                "pluck", "piano", "orgao", "pad", "stab", "lead", "acid", "sino", "guitarra"] + PartesRemovidas.efeitos)
    static let naipeAntigo = "melodia"
}

/// Quem escreveu a partitura: o agente (registrada na sessão) ou o app (derivada do plano, sem gancho nem riscos).
public enum OrigemDaPartitura: String, Sendable, Hashable, CaseIterable {
    case agente, derivada
}

/// A ferramenta que confere um risco da partitura.
public enum ConferenciaDoRisco: String, Sendable, Hashable, CaseIterable {
    case secoes
    case frasesVocais = "frases_vocais"
    case harmonia, confianca, esticamento, previa, verificacao
}

public struct RiscoDaPartitura: Sendable, Hashable {
    public var risco: String
    public var conferir: ConferenciaDoRisco

    public init(risco: String, conferir: ConferenciaDoRisco) {
        self.risco = risco
        self.conferir = conferir
    }
}

public struct SecaoDaPartitura: Sendable, Hashable {
    public var nome: String
    public var compassos: Int
    /// O id da seção da original, ou "" sem fonte.
    public var fonte: String
    public var energia: Double
    public var funcao: String
    /// As 5 chaves, sempre; cada lista na ordem em que foi escrita, sem repetição.
    public var naipes: [NaipeDaPartitura: [String]]

    public init(nome: String, compassos: Int, fonte: String = "", energia: Double, funcao: String, naipes: [NaipeDaPartitura: [String]]) {
        self.nome = nome
        self.compassos = compassos
        self.fonte = fonte
        self.energia = energia
        self.funcao = funcao
        self.naipes = Dictionary(uniqueKeysWithValues: NaipeDaPartitura.allCases.map { ($0, naipes[$0] ?? []) })
    }
}

/// Uma diferença de orquestração entre a partitura e o plano, numa seção (contada de 1) que existe nos dois.
public struct DiferencaDeOrquestracao: Sendable, Hashable {
    public enum Tipo: String, Sendable, Hashable {
        /// A partitura declara e o plano não toca.
        case naoToca = "nao_toca"
        /// O plano toca e a partitura não declara.
        case foraDaPartitura = "fora_da_partitura"
    }

    public let secao: Int
    public let naipe: NaipeDaPartitura
    public let instrumento: String
    public let tipo: Tipo

    public init(secao: Int, naipe: NaipeDaPartitura, instrumento: String, tipo: Tipo) {
        self.secao = secao
        self.naipe = naipe
        self.instrumento = instrumento
        self.tipo = tipo
    }
}

/// Uma chamada de ferramenta aceita, como a regra de risco conferido a lê: o nome, o aspecto de `inspecionar_analise` e o `bpm_alvo`.
public struct ChamadaDeConferencia: Sendable, Hashable {
    public let ferramenta: String
    public let aspecto: String?
    public let bpmAlvo: Double?

    public init(ferramenta: String, aspecto: String? = nil, bpmAlvo: Double? = nil) {
        self.ferramenta = ferramenta
        self.aspecto = aspecto
        self.bpmAlvo = bpmAlvo
    }
}

public struct Partitura: Sendable, Hashable {
    public var origem: OrigemDaPartitura
    public var conceito: String
    /// Obrigatório na do agente; vazio na derivada.
    public var gancho: String
    public var bpm: Double
    public var secoes: [SecaoDaPartitura]
    /// De 1 a 6 na do agente; nenhum na derivada.
    public var riscos: [RiscoDaPartitura]

    public init(origem: OrigemDaPartitura, conceito: String, gancho: String, bpm: Double, secoes: [SecaoDaPartitura], riscos: [RiscoDaPartitura]) {
        self.origem = origem
        self.conceito = conceito
        self.gancho = gancho
        self.bpm = bpm
        self.secoes = secoes
        self.riscos = riscos
    }

    public static let maximoDeRiscos = 6
    static let limiteDoConceito = 600
    static let limiteDoGancho = 300
    static let limiteDaFuncao = 200
    static let limiteDoRisco = 300
    static let limiteDoNome = 60
    static let conceitoDaDerivada = "derivada do plano"

    // MARK: Validação e leitura

    /// Confere o formato fechado. `modo` é o que a partitura tem de ser: `.agente` recusa a origem derivada e pede gancho e riscos; `.derivada`
    /// pede a origem derivada e recusa riscos. Sem `analise` (a leitura do disco), a fonte e o bpm não são conferidos contra a música.
    public static func validar(_ dados: JSONValor, analise: Analise?, modo: OrigemDaPartitura) -> ResultadoValidacao {
        var leitor = LeitorDaPartitura(analise: analise, modo: modo)
        _ = leitor.ler(dados)
        return leitor.resultado
    }

    /// Lê uma partitura válida. Sem `modo`, a origem vem do arquivo (sem ela, do agente). Lança `ErroDeModelo` com todos os erros.
    public init(json dados: JSONValor, analise: Analise? = nil, modo: OrigemDaPartitura? = nil) throws {
        let modoEfetivo = modo ?? Self.origemDeclarada(dados) ?? .agente
        var leitor = LeitorDaPartitura(analise: analise, modo: modoEfetivo)
        let lida = leitor.ler(dados)
        guard leitor.resultado.ok, let lida else { throw ErroDeModelo(leitor.resultado.erros.joined(separator: "\n")) }
        self = lida
    }

    static func origemDeclarada(_ dados: JSONValor) -> OrigemDaPartitura? {
        guard case .objeto(let o) = dados, case .texto(let t)? = o["origem"] else { return nil }
        return OrigemDaPartitura(rawValue: t)
    }

    // MARK: Escrita

    /// O JSON da partitura, com as chaves na ordem do formato e as 5 chaves dos naipes sempre presentes.
    public func paraJSON() -> JSONValor {
        let secoes: [JSONValor] = secoes.map { s in
            var o = ObjetoJSON([("nome", .texto(s.nome)), ("compassos", .inteiro(Int64(s.compassos)))])
            if !s.fonte.isEmpty { o["fonte"] = .texto(s.fonte) }
            o["energia"] = .real(s.energia)
            o["funcao"] = .texto(s.funcao)
            o["naipes"] = .objeto(ObjetoJSON(NaipeDaPartitura.allCases.map { ($0.rawValue, .textos(s.naipes[$0] ?? [])) }))
            return .objeto(o)
        }
        let bpm: JSONValor = bpm.rounded() == bpm && abs(bpm) < 1e15 ? .inteiro(Int64(bpm)) : .real(bpm)
        return .objeto(ObjetoJSON([
            ("origem", .texto(origem.rawValue)), ("conceito", .texto(conceito)), ("gancho", .texto(gancho)), ("bpm", bpm), ("secoes", .lista(secoes)),
            ("riscos", .lista(riscos.map { .objeto(ObjetoJSON([("risco", .texto($0.risco)), ("conferir", .texto($0.conferir.rawValue))])) })),
        ]))
    }

    // MARK: Derivação e orquestração

    /// A partitura que o app escreve para um plano sem agente: a estrutura do plano, o que toca em cada seção, a energia pela fração de naipes
    /// ativos e a função pelo papel da seção (lido do nome, como no lint).
    public static func derivar(de plano: Plano) -> Partitura {
        let secoes = plano.secoes.map { s -> SecaoDaPartitura in
            let naipes = orquestracao(de: s)
            let ativos = NaipeDaPartitura.allCases.filter { !(naipes[$0] ?? []).isEmpty }.count
            let energia = (Double(ativos) / Double(NaipeDaPartitura.allCases.count) * 100).rounded() / 100
            return SecaoDaPartitura(nome: s.nome, compassos: s.compassos, fonte: s.fonte, energia: energia, funcao: PapelDaSecao.de(s.nome).rawValue,
                                    naipes: naipes)
        }
        return Partitura(origem: .derivada, conceito: conceitoDaDerivada, gancho: "", bpm: plano.bpm, secoes: secoes, riscos: [])
    }

    /// O que toca numa seção do plano, por naipe: os loops pelo papel (sem papel citado, textura, como no motor), os stems originais, a voz, os
    /// chops com batida no padrão e os efeitos, na ordem do plano e sem repetição.
    public static func orquestracao(de s: SecaoDoPlano) -> [NaipeDaPartitura: [String]] {
        func semRepeticao(_ itens: [String]) -> [String] {
            var vistos = Set<String>()
            return itens.filter { vistos.insert($0).inserted }
        }
        func loops(_ papeis: PapelDoLoop...) -> [String] {
            semRepeticao(s.loops.map { $0.papel ?? .textura }.filter(papeis.contains).map { "loop_\($0.rawValue)" })
        }
        func musicos(_ tipos: TipoDeInstrumento...) -> [String] { s.instrumentos.map(\.tipo).filter(tipos.contains).map { "musico_\($0.rawValue)" } }
        let bateria = loops(.bateria, .percussao) + (s.bateriaOriginal ? ["bateria_original"] : []) + musicos(.bateria)
        let harmonia = loops(.harmonico, .textura) + (s.harmoniaOriginal ? ["harmonia_original"] : []) + musicos(.teclas, .pad)
        var voz: [String] = []
        if s.vocal != .nenhum { voz.append("voz") }
        if let chops = s.chops, chops.padrao.contains(where: { $0 == "x" || $0 == "o" }) { voz.append("chops") }
        return [.bateria: bateria, .grave: loops(.baixo) + musicos(.baixo), .harmonia: harmonia, .voz: voz, .transicao: semRepeticao(s.fx.map(\.rawValue)) + (s.batidas.isEmpty ? [] : ["batidas"])]
    }

    // MARK: Comparação com o plano

    /// As diferenças de estrutura com o plano, em texto: o bpm, a quantidade de seções e, posição a posição, o nome, os compassos e a fonte. Vazia
    /// quando a estrutura bate.
    public func diferencasDeEstrutura(com plano: Plano) -> [String] {
        var diferencas: [String] = []
        if abs(plano.bpm - bpm) > Self.toleranciaDoBPM {
            diferencas.append("o bpm do plano é \(TextoDoLint.numero(plano.bpm)) e o da partitura, \(TextoDoLint.numero(bpm)).")
        }
        if plano.secoes.count != secoes.count {
            diferencas.append("o plano tem \(plano.secoes.count) seções e a partitura, \(secoes.count).")
        }
        func descrever(_ nome: String, _ compassos: Int, _ fonte: String) -> String {
            "\(nome), \(compassos) compassos, \(fonte.isEmpty ? "sem fonte" : "fonte \(fonte)")"
        }
        for (i, (doPlano, daPartitura)) in zip(plano.secoes, secoes).enumerated()
        where doPlano.nome != daPartitura.nome || doPlano.compassos != daPartitura.compassos || doPlano.fonte != daPartitura.fonte {
            diferencas.append("seção \(i + 1): o plano tem \(descrever(doPlano.nome, doPlano.compassos, doPlano.fonte)); a partitura tem "
                              + "\(descrever(daPartitura.nome, daPartitura.compassos, daPartitura.fonte)).")
        }
        return diferencas
    }

    /// As diferenças de orquestração nas seções que existem nas duas listas (até a menor delas), por seção, naipe e na ordem do vocabulário: o
    /// que a partitura declara e o plano não toca, e o que o plano toca fora da partitura.
    public func diferencasDeOrquestracao(com plano: Plano) -> [DiferencaDeOrquestracao] {
        var diferencas: [DiferencaDeOrquestracao] = []
        for (i, (doPlano, daPartitura)) in zip(plano.secoes, secoes).enumerated() {
            let tocados = Self.orquestracao(de: doPlano)
            for naipe in NaipeDaPartitura.allCases {
                let noPlano = Set(tocados[naipe] ?? []), naPartitura = Set(daPartitura.naipes[naipe] ?? [])
                for instrumento in naipe.vocabulario {
                    if naPartitura.contains(instrumento), !noPlano.contains(instrumento) {
                        diferencas.append(DiferencaDeOrquestracao(secao: i + 1, naipe: naipe, instrumento: instrumento, tipo: .naoToca))
                    } else if noPlano.contains(instrumento), !naPartitura.contains(instrumento) {
                        diferencas.append(DiferencaDeOrquestracao(secao: i + 1, naipe: naipe, instrumento: instrumento, tipo: .foraDaPartitura))
                    }
                }
            }
        }
        return diferencas
    }

    static let toleranciaDoBPM = 0.005

    // MARK: Riscos

    /// Um risco conta como conferido só por uma chamada aceita da ferramenta dele feita depois do registro desta partitura (quem chama passa só
    /// essas). No esticamento, o `bpm_alvo` tem de ser o bpm da partitura.
    public func conferido(_ risco: RiscoDaPartitura, porChamadasDepoisDoRegistro chamadas: [ChamadaDeConferencia]) -> Bool {
        chamadas.contains { c in
            switch risco.conferir {
            case .previa: c.ferramenta == "previa_secoes"
            case .verificacao: c.ferramenta == "verificar_plano"
            case .esticamento:
                c.ferramenta == "inspecionar_analise" && c.aspecto == ConferenciaDoRisco.esticamento.rawValue
                    && c.bpmAlvo.map { abs($0 - bpm) <= Self.toleranciaDoBPM } == true
            case .secoes, .frasesVocais, .harmonia, .confianca:
                c.ferramenta == "inspecionar_analise" && c.aspecto == risco.conferir.rawValue
            }
        }
    }
}

/// A leitura e a validação juntas: cada campo errado vira uma mensagem, e a partitura só sai quando nenhum campo errou.
private struct LeitorDaPartitura {
    let analise: Analise?
    let modo: OrigemDaPartitura
    var resultado = ResultadoValidacao()

    static let chaves = ["origem", "conceito", "gancho", "bpm", "secoes", "riscos"]
    static let chavesDaSecao = ["nome", "compassos", "fonte", "energia", "funcao", "naipes"]
    static let chavesDoRisco = ["risco", "conferir"]

    init(analise: Analise?, modo: OrigemDaPartitura) {
        self.analise = analise
        self.modo = modo
    }

    mutating func erro(_ mensagem: String) { resultado.erros.append("Partitura: \(mensagem)") }

    /// Um texto não vazio (depois de tirar os espaços) de até `limite` caracteres.
    static func texto(_ valor: JSONValor?, limite: Int) -> String? {
        guard case .texto(let t)? = valor, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, t.count <= limite else { return nil }
        return t
    }

    /// Um número finito que não é booleano.
    static func numero(_ valor: JSONValor?) -> Double? {
        switch valor {
        case .inteiro(let i)?: Double(i)
        case .real(let x)? where x.isFinite: x
        default: nil
        }
    }

    mutating func chavesConhecidas(_ objeto: ObjetoJSON, _ aceitas: [String], onde: String) {
        for chave in objeto.chaves where !aceitas.contains(chave) {
            erro("\(onde)não aceita '\(chave)' (aceita \(aceitas.joined(separator: ", "))).")
        }
    }

    mutating func ler(_ dados: JSONValor) -> Partitura? {
        guard case .objeto(let raiz) = dados else {
            resultado.erros.append("A partitura precisa ser um objeto JSON.")
            return nil
        }
        chavesConhecidas(raiz, Self.chaves, onde: "")

        let origem: OrigemDaPartitura? = switch raiz["origem"] {
        case nil, .nulo?: .agente
        case .texto(let t)?: OrigemDaPartitura(rawValue: t)
        default: nil
        }
        if origem != modo {
            erro("'origem' deve ser \"\(modo.rawValue)\" nesta partitura (recebi \(raiz["origem"].map(reprDoValor) ?? "None")).")
        }

        let conceito = Self.texto(raiz["conceito"], limite: Partitura.limiteDoConceito)
        if conceito == nil { erro("'conceito' deve ser um texto não vazio de até \(Partitura.limiteDoConceito) caracteres.") }

        var gancho = ""
        switch modo {
        case .agente:
            if let g = Self.texto(raiz["gancho"], limite: Partitura.limiteDoGancho) { gancho = g }
            else { erro("'gancho' deve ser um texto não vazio de até \(Partitura.limiteDoGancho) caracteres: uma ideia além do pedido.") }
        case .derivada:
            switch raiz["gancho"] {
            case nil, .nulo?: break
            case .texto(let t)? where t.count <= Partitura.limiteDoGancho: gancho = t
            default: erro("'gancho' deve ser um texto de até \(Partitura.limiteDoGancho) caracteres.")
            }
        }

        let bpm = lerBPM(raiz["bpm"])
        let secoes = lerSecoes(raiz["secoes"])
        let riscos = lerRiscos(raiz["riscos"])

        guard resultado.ok, let conceito, let bpm, let secoes, let riscos else { return nil }
        return Partitura(origem: modo, conceito: conceito, gancho: gancho, bpm: bpm, secoes: secoes, riscos: riscos)
    }

    mutating func lerBPM(_ valor: JSONValor?) -> Double? {
        guard let bpm = Self.numero(valor), bpm > 0 else {
            erro("bpm precisa ser um número positivo.")
            return nil
        }
        if let analise {
            let minimo = analise.bpm * LimitesDoPlano.razaoDoBPM.minimo, maximo = analise.bpm * LimitesDoPlano.razaoDoBPM.maximo
            if !(minimo <= bpm && bpm <= maximo) {
                erro("bpm \(TextoDoLint.numero(bpm)) está longe demais do original (\(TextoDoLint.numero(analise.bpm, casas: 1))); use entre "
                     + "\(TextoDoLint.numero(minimo, casas: 0)) e \(TextoDoLint.numero(maximo, casas: 0)), como no plano.")
                return nil
            }
        }
        return bpm
    }

    mutating func lerSecoes(_ valor: JSONValor?) -> [SecaoDaPartitura]? {
        guard case .lista(let itens)? = valor, !itens.isEmpty else {
            erro("'secoes' deve ser uma lista não vazia, com as mesmas seções do plano, na mesma ordem.")
            return nil
        }
        var secoes: [SecaoDaPartitura] = []
        var falhou = false
        var total = 0
        for (i, item) in itens.enumerated() {
            if let s = lerSecao(i + 1, item) {
                secoes.append(s)
                total += s.compassos
            } else {
                falhou = true
            }
        }
        if total > LimitesDoPlano.maximoDeCompassos {
            erro("o remix tem \(total) compassos; o máximo é \(LimitesDoPlano.maximoDeCompassos).")
            return nil
        }
        return falhou ? nil : secoes
    }

    mutating func lerSecao(_ i: Int, _ item: JSONValor) -> SecaoDaPartitura? {
        var prefixo = "secoes[\(i)]"
        guard case .objeto(let s) = item else {
            erro("\(prefixo) precisa ser um objeto.")
            return nil
        }
        let nome = Self.texto(s["nome"], limite: Partitura.limiteDoNome)
        if let nome { prefixo += " (\(nome))" } else { erro("\(prefixo): 'nome' deve ser um texto não vazio de até \(Partitura.limiteDoNome) caracteres.") }
        let antes = resultado.erros.count
        chavesConhecidas(s, Self.chavesDaSecao, onde: "\(prefixo): ")

        var compassos = 0
        if case .inteiro(let c)? = s["compassos"], (4...32).contains(c), c % 4 == 0 { compassos = Int(c) }
        else { erro("\(prefixo): 'compassos' deve ser múltiplo de 4 entre 4 e 32 (recebi \(s["compassos"].map(reprDoValor) ?? "None")).") }

        var fonte = ""
        switch s["fonte"] {
        case nil, .nulo?, .texto("")?: break
        case .texto(let id)?:
            if let analise, analise.secao(id) == nil {
                erro("\(prefixo): fonte '\(id)' não existe; as seções da original são \(analise.secoes.map(\.id).joined(separator: ", ")).")
            }
            fonte = id
        default: erro("\(prefixo): 'fonte' deve ser o id de uma seção da original.")
        }

        let energia = Self.numero(s["energia"])
        if energia.map({ !(0...1).contains($0) }) ?? true { erro("\(prefixo): 'energia' deve ser um número de 0 a 1.") }

        let funcao = Self.texto(s["funcao"], limite: Partitura.limiteDaFuncao)
        if funcao == nil { erro("\(prefixo): 'funcao' deve ser um texto não vazio de até \(Partitura.limiteDaFuncao) caracteres.") }

        let naipes = lerNaipes(s["naipes"], prefixo)
        guard resultado.erros.count == antes, let nome, let energia, let funcao, let naipes else { return nil }
        return SecaoDaPartitura(nome: nome, compassos: compassos, fonte: fonte, energia: energia, funcao: funcao, naipes: naipes)
    }

    mutating func lerNaipes(_ valor: JSONValor?, _ prefixo: String) -> [NaipeDaPartitura: [String]]? {
        let todos = NaipeDaPartitura.allCases.map(\.rawValue)
        let formato = "'naipes' deve ter as chaves \(todos.joined(separator: ", ")), cada uma com uma lista"
        guard case .objeto(let o)? = valor else {
            erro("\(prefixo): \(formato).")
            return nil
        }
        let antes = resultado.erros.count
        let doDisco = analise == nil
        for chave in o.chaves where NaipeDaPartitura(rawValue: chave) == nil && !(doDisco && chave == NaipeDaPartitura.naipeAntigo) {
            erro("\(prefixo): 'naipes' não aceita '\(chave)'; \(formato).")
        }
        var naipes: [NaipeDaPartitura: [String]] = [:]
        for naipe in NaipeDaPartitura.allCases {
            let onde = "\(prefixo): naipes.\(naipe.rawValue)"
            guard let bruto = o[naipe.rawValue] else {
                erro("\(prefixo): falta o naipe \(naipe.rawValue); \(formato) (vazia quando o naipe não toca).")
                continue
            }
            guard case .lista(let itens) = bruto else {
                erro("\(onde) deve ser uma lista de textos.")
                continue
            }
            var lista: [String] = []
            for item in itens {
                guard case .texto(let t) = item else {
                    erro("\(onde) deve ser uma lista de textos.")
                    continue
                }
                if !naipe.vocabulario.contains(t), !(doDisco && NaipeDaPartitura.itensAntigos.contains(t)) {
                    erro("\(onde) não aceita '\(t)'; aceita \(naipe.vocabulario.joined(separator: ", ")).")
                } else if lista.contains(t) {
                    erro("\(onde) tem '\(t)' repetido.")
                } else {
                    lista.append(t)
                }
            }
            naipes[naipe] = lista
        }
        return resultado.erros.count == antes ? naipes : nil
    }

    mutating func lerRiscos(_ valor: JSONValor?) -> [RiscoDaPartitura]? {
        if modo == .derivada {
            switch valor {
            case nil, .nulo?: return []
            case .lista(let l)? where l.isEmpty: return []
            default:
                erro("a partitura derivada não tem 'riscos'.")
                return nil
            }
        }
        guard case .lista(let itens)? = valor, (1...Partitura.maximoDeRiscos).contains(itens.count) else {
            erro("'riscos' deve ser uma lista de 1 a \(Partitura.maximoDeRiscos) riscos, cada um com 'risco' e 'conferir'.")
            return nil
        }
        let antes = resultado.erros.count
        var riscos: [RiscoDaPartitura] = []
        for (i, item) in itens.enumerated() {
            let prefixo = "riscos[\(i + 1)]"
            guard case .objeto(let o) = item else {
                erro("\(prefixo) precisa ser um objeto com 'risco' e 'conferir'.")
                continue
            }
            chavesConhecidas(o, Self.chavesDoRisco, onde: "\(prefixo): ")
            let risco = Self.texto(o["risco"], limite: Partitura.limiteDoRisco)
            if risco == nil { erro("\(prefixo): 'risco' deve ser um texto não vazio de até \(Partitura.limiteDoRisco) caracteres.") }
            var conferir: ConferenciaDoRisco?
            if case .texto(let t)? = o["conferir"] { conferir = ConferenciaDoRisco(rawValue: t) }
            if conferir == nil {
                erro("\(prefixo): 'conferir' deve ser um de \(ConferenciaDoRisco.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
            if let risco, let conferir { riscos.append(RiscoDaPartitura(risco: risco, conferir: conferir)) }
        }
        return resultado.erros.count == antes ? riscos : nil
    }
}
