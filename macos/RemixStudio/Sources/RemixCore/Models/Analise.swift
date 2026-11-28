import Foundation

/// Erro ao ler um modelo do JSON (campo ausente ou com tipo errado). A mensagem diz o caminho.
public struct ErroDeModelo: Error, Equatable, Sendable, LocalizedError, CustomStringConvertible {
    public let mensagem: String
    public init(_ mensagem: String) { self.mensagem = mensagem }
    public var errorDescription: String? { mensagem }
    public var description: String { mensagem }
}

public enum Modo: String, Sendable, Hashable, CaseIterable { case maior, menor }

public struct Tonalidade: Sendable, Hashable {
    /// Classe de altura 0...11 (0 = Dó).
    public var tonica: Int
    public var modo: Modo

    public init(tonica: Int, modo: Modo) {
        self.tonica = tonica
        self.modo = modo
    }

    public var nome: String { "\(Notas.nomes[tonica]) \(modo.rawValue)" }

    /// Notação da roda de Camelot: 8A = Lá menor, 8B = Dó maior.
    public var camelot: String {
        let relativaMaior = modo == .maior ? tonica : (tonica + 3) % 12
        return "\((7 * relativaMaior + 7) % 12 + 1)\(modo == .maior ? "B" : "A")"
    }
}

public struct Secao: Sendable, Hashable {
    public var id: String          // "S1", "S2"...
    public var rotulo: String      // seções parecidas recebem a mesma letra
    public var compassoInicio: Int
    public var compassos: Int
    public var energia: Double     // 0...1, relativa às outras seções
    public var vocal: Double       // fração dos compassos com vocal, 0...1

    public init(id: String, rotulo: String, compassoInicio: Int, compassos: Int, energia: Double, vocal: Double) {
        self.id = id
        self.rotulo = rotulo
        self.compassoInicio = compassoInicio
        self.compassos = compassos
        self.energia = energia
        self.vocal = vocal
    }
}

public enum QualidadeDoAcorde: String, Sendable, Hashable { case maior, menor, cinco = "5", indefinida = "" }

public struct Acorde: Sendable, Hashable {
    /// -1 = compasso sem harmonia.
    public var tonica: Int
    public var qualidade: QualidadeDoAcorde

    public init(tonica: Int, qualidade: QualidadeDoAcorde) {
        self.tonica = tonica
        self.qualidade = qualidade
    }
}

public struct Analise: Sendable, Hashable {
    public var bpm: Double
    public var tonalidade: Tonalidade
    /// Segundos; `nCompassos + 1` valores (o último fecha o último compasso).
    public var iniciosCompasso: [Double]
    public var secoes: [Secao]
    public var duracao: Double
    /// Classe de altura do baixo em cada compasso; -1 = indefinida.
    public var notasBaixo: [Int]
    public var acordes: [Acorde]

    public init(bpm: Double, tonalidade: Tonalidade, iniciosCompasso: [Double], secoes: [Secao], duracao: Double, notasBaixo: [Int] = [], acordes: [Acorde] = []) {
        self.bpm = bpm
        self.tonalidade = tonalidade
        self.iniciosCompasso = iniciosCompasso
        self.secoes = secoes
        self.duracao = duracao
        self.notasBaixo = notasBaixo
        self.acordes = acordes
    }

    public var nCompassos: Int { iniciosCompasso.count - 1 }

    public func secao(_ id: String) -> Secao? { secoes.first { $0.id == id } }

    /// "Lá", "Fám" ou "Sol5"; "-" para compasso sem harmonia ou fora da lista.
    public func nomeDoAcorde(_ compasso: Int) -> String {
        guard compasso < acordes.count, acordes[compasso].tonica >= 0 else { return "-" }
        let acorde = acordes[compasso]
        return Notas.nomes[acorde.tonica] + (acorde.qualidade == .menor ? "m" : acorde.qualidade == .cinco ? "5" : "")
    }
}

// MARK: - JSON no formato de `Analise.para_dict()` / `Analise.de_dict()`

extension Analise {
    /// Lê o JSON da análise (o do cache do Python). Chaves desconhecidas são ignoradas.
    public init(json: JSONValor) throws {
        guard case .objeto(let o) = json else { throw ErroDeModelo("A análise precisa ser um objeto JSON.") }
        func numero(_ valor: JSONValor?, _ campo: String) throws -> Double {
            switch valor {
            case .inteiro(let i)?: return Double(i)
            case .real(let x)?: return x
            case .inteiroGrande(let t)?: return Double(t) ?? 0
            default: throw ErroDeModelo("Análise: '\(campo)' precisa ser um número.")
            }
        }
        func inteiro(_ valor: JSONValor?, _ campo: String) throws -> Int {
            switch valor {
            case .inteiro(let i)?: return Int(i)
            case .real(let x)? where x.isFinite && abs(x) < 1e15: return Int(x)
            default: throw ErroDeModelo("Análise: '\(campo)' precisa ser um inteiro.")
            }
        }
        func texto(_ valor: JSONValor?, _ campo: String) throws -> String {
            if case .texto(let t)? = valor { return t }
            throw ErroDeModelo("Análise: '\(campo)' precisa ser um texto.")
        }
        func lista(_ valor: JSONValor?, _ campo: String, opcional: Bool = false) throws -> [JSONValor] {
            if case .lista(let l)? = valor { return l }
            if opcional, valor == nil { return [] }
            throw ErroDeModelo("Análise: '\(campo)' precisa ser uma lista.")
        }

        guard case .objeto(let ton)? = o["tonalidade"] else { throw ErroDeModelo("Análise: falta 'tonalidade'.") }
        let nomeDoModo = try texto(ton["modo"], "tonalidade.modo")
        guard let modo = Modo(rawValue: nomeDoModo) else { throw ErroDeModelo("Análise: modo '\(nomeDoModo)' desconhecido (use maior ou menor).") }
        let tonica = try inteiro(ton["tonica"], "tonalidade.tonica")
        guard (0...11).contains(tonica) else { throw ErroDeModelo("Análise: tonalidade.tonica precisa estar entre 0 e 11.") }

        var secoes: [Secao] = []
        for (i, item) in try lista(o["secoes"], "secoes").enumerated() {
            guard case .objeto(let s) = item else { throw ErroDeModelo("Análise: secoes[\(i)] precisa ser um objeto.") }
            secoes.append(Secao(id: try texto(s["id"], "secoes[\(i)].id"), rotulo: try texto(s["rotulo"], "secoes[\(i)].rotulo"),
                                compassoInicio: try inteiro(s["compasso_inicio"], "secoes[\(i)].compasso_inicio"),
                                compassos: try inteiro(s["compassos"], "secoes[\(i)].compassos"),
                                energia: try numero(s["energia"], "secoes[\(i)].energia"), vocal: try numero(s["vocal"], "secoes[\(i)].vocal")))
        }
        var acordes: [Acorde] = []
        for (i, item) in try lista(o["acordes"], "acordes", opcional: true).enumerated() {
            guard case .lista(let par) = item, par.count == 2, case .texto(let q) = par[1] else { throw ErroDeModelo("Análise: acordes[\(i)] precisa ser [tônica, qualidade].") }
            guard let qualidade = QualidadeDoAcorde(rawValue: q) else { throw ErroDeModelo("Análise: qualidade de acorde '\(q)' desconhecida.") }
            acordes.append(Acorde(tonica: try inteiro(par[0], "acordes[\(i)][0]"), qualidade: qualidade))
        }
        self.init(bpm: try numero(o["bpm"], "bpm"), tonalidade: Tonalidade(tonica: tonica, modo: modo),
                  iniciosCompasso: try lista(o["inicios_compasso"], "inicios_compasso").enumerated().map { try numero($1, "inicios_compasso[\($0)]") },
                  secoes: secoes, duracao: try numero(o["duracao"], "duracao"),
                  notasBaixo: try lista(o["notas_baixo"], "notas_baixo", opcional: true).enumerated().map { try inteiro($1, "notas_baixo[\($0)]") },
                  acordes: acordes)
    }

    /// O JSON de `Analise.para_dict()`, na mesma ordem de chaves.
    public func paraDict() -> JSONValor {
        .objeto(ObjetoJSON([
            ("bpm", .real(bpm)),
            ("tonalidade", .objeto(ObjetoJSON([("tonica", .inteiro(Int64(tonalidade.tonica))), ("modo", .texto(tonalidade.modo.rawValue))]))),
            ("inicios_compasso", .lista(iniciosCompasso.map { .real($0) })),
            ("secoes", .lista(secoes.map { s in
                .objeto(ObjetoJSON([("id", .texto(s.id)), ("rotulo", .texto(s.rotulo)), ("compasso_inicio", .inteiro(Int64(s.compassoInicio))),
                                    ("compassos", .inteiro(Int64(s.compassos))), ("energia", .real(s.energia)), ("vocal", .real(s.vocal))]))
            })),
            ("duracao", .real(duracao)),
            ("notas_baixo", .lista(notasBaixo.map { .inteiro(Int64($0)) })),
            ("acordes", .lista(acordes.map { .lista([.inteiro(Int64($0.tonica)), .texto($0.qualidade.rawValue)]) })),
        ]))
    }
}
