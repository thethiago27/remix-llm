/// Objeto JSON com a ordem de inserção das chaves, como o `dict` do Python.
public struct ObjetoJSON: Hashable, Sendable {
    public private(set) var pares: [(chave: String, valor: JSONValor)]
    private var posicoes: [String: Int]

    public init() {
        pares = []
        posicoes = [:]
    }

    /// Chave repetida: vale o último valor, na posição da primeira (como `{"a": 1, "b": 2, "a": 3}` no Python).
    public init(_ pares: [(String, JSONValor)]) {
        self.init()
        for (chave, valor) in pares { self[chave] = valor }
    }

    public var count: Int { pares.count }
    public var chaves: [String] { pares.map(\.chave) }

    /// Atribuir a uma chave existente mantém a posição; atribuir `nil` remove a chave.
    public subscript(chave: String) -> JSONValor? {
        get { posicoes[chave].map { pares[$0].valor } }
        set {
            if let i = posicoes[chave] {
                if let novo = newValue {
                    pares[i].valor = novo
                } else {
                    pares.remove(at: i)
                    posicoes = Dictionary(uniqueKeysWithValues: pares.enumerated().map { ($1.chave, $0) })
                }
            } else if let novo = newValue {
                posicoes[chave] = pares.count
                pares.append((chave, novo))
            }
        }
    }

    /// Igualdade pela sequência de pares (a ordem importa).
    public static func == (a: ObjetoJSON, b: ObjetoJSON) -> Bool {
        a.pares.count == b.pares.count && zip(a.pares, b.pares).allSatisfy { $0.chave == $1.chave && $0.valor == $1.valor }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(pares.count)
        for par in pares {
            hasher.combine(par.chave)
            hasher.combine(par.valor)
        }
    }
}

/// JSON cru, com a distinção de tipos do `json.loads` do Python.
public indirect enum JSONValor: Hashable, Sendable {
    case nulo
    case booleano(Bool)
    case inteiro(Int64)
    case inteiroGrande(String)  // lexema de inteiro fora de Int64, como o `int` do Python
    case real(Double)           // inclui NaN e ±Infinity, aceitos pelo json do Python
    case texto(String)
    case lista([JSONValor])
    case objeto(ObjetoJSON)
}

// Literais, para montar JSON em Swift sem escrever `.texto(...)` e `.inteiro(...)` em cada valor. O literal inteiro vira `.inteiro` e o de ponto
// flutuante vira `.real`, como `8` e `8.0` no Python. Não há literal `nil`: `.nulo` é sempre escrito.
extension JSONValor: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral,
                     ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral valor: String) { self = .texto(valor) }
    public init(integerLiteral valor: Int64) { self = .inteiro(valor) }
    public init(floatLiteral valor: Double) { self = .real(valor) }
    public init(booleanLiteral valor: Bool) { self = .booleano(valor) }
    public init(arrayLiteral elementos: JSONValor...) { self = .lista(elementos) }
    /// A ordem do literal é a ordem das chaves; chave repetida vale a última, na posição da primeira.
    public init(dictionaryLiteral elementos: (String, JSONValor)...) { self = .objeto(ObjetoJSON(elementos)) }
}

extension JSONValor {
    /// Um texto de uma lista de strings (atalho para listas de enums).
    public static func textos(_ itens: [String]) -> JSONValor { .lista(itens.map { .texto($0) }) }

    /// Devolve uma cópia com o valor do `caminho` (chaves de objetos) transformado. Caminho que não existe deixa o valor como está.
    public func atualizando(_ caminho: [String], _ transformar: (JSONValor) -> JSONValor) -> JSONValor {
        guard let primeira = caminho.first else { return transformar(self) }
        guard case .objeto(var o) = self, let filho = o[primeira] else { return self }
        o[primeira] = filho.atualizando(Array(caminho.dropFirst()), transformar)
        return .objeto(o)
    }

    /// Uma cópia do objeto com a chave atribuída (nova chave vai para o fim, existente mantém a posição).
    public func comChave(_ chave: String, _ valor: JSONValor) -> JSONValor {
        guard case .objeto(var o) = self else { return self }
        o[chave] = valor
        return .objeto(o)
    }
}
