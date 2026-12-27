import Foundation

/// Os músicos que o remix pode ter. Cada seção leva no máximo um de cada.
public enum TipoDeInstrumento: String, Sendable, Hashable, CaseIterable {
    case baixo, teclas, pad, bateria

    /// Os que o motor já toca. O plano, a instrução do LLM e a tela só oferecem estes.
    public static let disponiveis: [TipoDeInstrumento] = [.baixo]

    public var rotulo: String {
        switch self {
        case .baixo: "Baixo"
        case .teclas: "Teclas"
        case .pad: "Pad e cordas"
        case .bateria: "Bateria e percussão"
        }
    }

    /// Os timbres de cada músico, o padrão da casa primeiro. Os da bateria são os kits, um por estilo.
    public var timbres: [String] {
        switch self {
        case .baixo: ["sintetizador", "eletrico"]
        case .teclas: ["piano_eletrico", "clavinete"]
        case .pad: ["pad_analogico", "corda_dedilhada"]
        case .bateria: EstilosMusicais.ids
        }
    }

    /// As camadas que "gerar de novo" pode trocar neste músico.
    public var camadas: [CamadaDaGeracao] {
        switch self {
        case .baixo: [.baixo]
        case .teclas: [.teclas]
        case .pad: [.pad]
        case .bateria: [.base, .sistema, .acentos, .viradas, .percussao]
        }
    }

    public static func rotulo(doTimbre timbre: String) -> String {
        switch timbre {
        case "sintetizador": "Sintetizador"
        case "eletrico": "Elétrico"
        case "piano_eletrico": "Piano elétrico"
        case "clavinete": "Clavinete"
        case "pad_analogico": "Pad analógico"
        case "corda_dedilhada": "Corda dedilhada"
        default: EstilosMusicais.nome(timbre)
        }
    }
}

/// Um item de `secoes[].instrumentos`: quem toca e com que intenção. As notas nunca ficam no plano: saem daqui, da harmonia e do memento.
public struct InstrumentoDoPlano: Sendable, Hashable {
    public var tipo: TipoDeInstrumento
    /// Ausentes, valem o timbre do estilo e o estilo do kit do plano.
    public var timbre: String?
    public var estilo: String?
    /// De 0 a 100; ausentes, saem do papel e da energia da seção.
    public var complexidade: Int?
    public var intensidade: Int?
    public var viradas: Int?
    public var segue: FonteDoRitmo?
    public var volume = 1.0
    /// As escolhas desta seção, por cima das da raiz do plano.
    public var memento = MementoDeSementes()

    public init(tipo: TipoDeInstrumento) { self.tipo = tipo }

    /// Lê um item já aprovado pelo validador; `nil` no que ele recusaria.
    public init?(json: JSONValor) {
        guard case .objeto(let o) = json, case .texto(let t)? = o["tipo"], let tipo = TipoDeInstrumento(rawValue: t) else { return nil }
        self.init(tipo: tipo)
        func texto(_ chave: String) -> String? { if case .texto(let x)? = o[chave] { x } else { nil } }
        func inteiro(_ chave: String) -> Int? { o[chave]?.comoNumero.map { Int($0) } }
        timbre = texto("timbre")
        estilo = texto("estilo")
        complexidade = inteiro("complexidade")
        intensidade = inteiro("intensidade")
        viradas = inteiro("viradas")
        segue = texto("segue").flatMap(FonteDoRitmo.init(rawValue:))
        volume = o["volume"]?.comoNumero ?? 1
        memento = MementoDeSementes(json: o["memento"])
    }

    public func paraDict() -> JSONValor {
        var o = ObjetoJSON([("tipo", .texto(tipo.rawValue))])
        o["timbre"] = timbre.map { .texto($0) }
        o["estilo"] = estilo.map { .texto($0) }
        o["complexidade"] = complexidade.map { .inteiro(Int64($0)) }
        o["intensidade"] = intensidade.map { .inteiro(Int64($0)) }
        o["viradas"] = viradas.map { .inteiro(Int64($0)) }
        o["segue"] = segue.map { .texto($0.rawValue) }
        if volume != 1 { o["volume"] = .real(volume) }
        o["memento"] = memento.paraDict()
        return .objeto(o)
    }
}

extension SecaoDoPlano {
    /// Os músicos da seção, lidos do campo `instrumentos` do formato 2; o que o validador recusaria fica de fora.
    public var instrumentos: [InstrumentoDoPlano] {
        get {
            guard case .lista(let itens)? = camposDoFormato2["instrumentos"] else { return [] }
            return itens.compactMap(InstrumentoDoPlano.init(json:))
        }
        set { camposDoFormato2["instrumentos"] = newValue.isEmpty ? nil : .lista(newValue.map { $0.paraDict() }) }
    }
}

extension Plano {
    /// As escolhas de cada camada para o remix todo.
    public var memento: MementoDeSementes {
        get { MementoDeSementes(json: camposDaRaiz["memento"]) }
        set { camposDaRaiz["memento"] = newValue.paraDict() }
    }
    public var temInstrumentos: Bool { secoes.contains { !$0.instrumentos.isEmpty } }
}
