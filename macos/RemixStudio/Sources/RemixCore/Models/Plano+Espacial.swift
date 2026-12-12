import Foundation

// Tarefa 48.2: o condicionamento espacial do master Dolby Atmos (design de 10/12/2026, seção 5.4). Campo opcional nativo do plano, na raiz
// (`plano.espacial`) e em cada seção (`secoes[].espacial`, que sobrescreve só as chaves presentes). Não é campo do formato 2 nem pede flag: o
// render estéreo não o lê (o JSON que vai ao motor não o leva) e só a exportação Atmos o consome.

/// `{ abertura, movimento, altura }`, cada um de 0 a 1 e opcional (ausente ou nulo herda da raiz ou do `kit`).
public struct EspacialDoPlano: Sendable, Hashable {
    public var abertura: Double?
    public var movimento: Double?
    public var altura: Double?

    /// As únicas chaves do campo, na ordem em que o escritor as grava.
    public static let chaves = ["abertura", "movimento", "altura"]

    public init(abertura: Double? = nil, movimento: Double? = nil, altura: Double? = nil) {
        self.abertura = abertura
        self.movimento = movimento
        self.altura = altura
    }

    /// Lê um campo já aprovado por `validarPlano`: chaves ausentes ou nulas ficam nulas e chaves desconhecidas são ignoradas, como no resto do
    /// leitor.
    init(json: JSONValor, rotulo: String) throws {
        guard case .objeto(let o) = json else { throw ErroDeModelo("\(rotulo) precisa ser um objeto.") }
        func numero(_ chave: String) throws -> Double? {
            guard let v = o[chave], v != .nulo else { return nil }
            guard v.ehNumeroFinitoPython, let x = v.comoDoublePython else { throw ErroDeModelo("\(rotulo): '\(chave)' precisa ser um número.") }
            return x
        }
        self.init(abertura: try numero("abertura"), movimento: try numero("movimento"), altura: try numero("altura"))
    }

    /// Só as chaves presentes, na ordem de `chaves`.
    func paraDict() -> JSONValor {
        let valores: [(String, Double?)] = [("abertura", abertura), ("movimento", movimento), ("altura", altura)]
        return .objeto(ObjetoJSON(valores.compactMap { chave, valor in valor.map { (chave, JSONValor.real($0)) } }))
    }

    /// Este, com as chaves presentes em `outro` no lugar das daqui.
    public func sobrescrito(por outro: EspacialDoPlano?) -> EspacialDoPlano {
        guard let outro else { return self }
        return EspacialDoPlano(abertura: outro.abertura ?? abertura, movimento: outro.movimento ?? movimento, altura: outro.altura ?? altura)
    }
}

/// O condicionamento de uma seção com as três chaves resolvidas: a seção sobre a raiz, e a raiz sobre o padrão do `kit`.
public struct EspacialResolvido: Sendable, Hashable {
    public var abertura: Double
    public var movimento: Double
    public var altura: Double

    public init(abertura: Double, movimento: Double, altura: Double) {
        self.abertura = abertura
        self.movimento = movimento
        self.altura = altura
    }

    /// O padrão quando o plano não diz: o funk mais direto e firme, os demais mais envolventes.
    public static func padrao(kit: Kit) -> EspacialResolvido {
        switch kit {
        case .funk: EspacialResolvido(abertura: 0.55, movimento: 0.40, altura: 0.50)
        case .house: EspacialResolvido(abertura: 0.72, movimento: 0.55, altura: 0.65)
        case .rock: EspacialResolvido(abertura: 0.68, movimento: 0.45, altura: 0.58)
        }
    }
}

extension Plano {
    /// O condicionamento espacial da seção `indice`: cada chave da seção, senão a da raiz, senão a do padrão do `kit`.
    public func espacialResolvido(secao indice: Int) -> EspacialResolvido {
        let padrao = EspacialResolvido.padrao(kit: kit)
        let daSecao = secoes.indices.contains(indice) ? secoes[indice].espacial : nil
        let e = (espacial ?? EspacialDoPlano()).sobrescrito(por: daSecao)
        return EspacialResolvido(abertura: e.abertura ?? padrao.abertura, movimento: e.movimento ?? padrao.movimento,
                                 altura: e.altura ?? padrao.altura)
    }
}
