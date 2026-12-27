import Foundation

/// Uma peça de bateria ou percussão com a articulação dela, num inteiro de 64 bits em que cada nível ocupa um grupo de bits: o ramo, a peça e a
/// articulação. Um padrão cita a peça, e só a saída (o MIDI, o kit do Logic, a voz do motor) a troca pelo que ela toca.
public struct UIDDePeca: Hashable, Sendable {
    public let bits: UInt64

    /// Do mais geral ao mais específico: o ramo, a peça e a articulação.
    private static let niveis: [UInt64] = [0xF000_0000, 0x0F00_0000, 0x00FF_0000]

    private init(_ bits: UInt64) { self.bits = bits }

    /// Esta peça é `ancestral` ou uma articulação dela: `caixa.aro` pertence à `caixa`, e a `caixa` não pertence à `caixa.aro`.
    public func pertence(a ancestral: UIDDePeca) -> Bool {
        let mascara = Self.niveis.filter { ancestral.bits & $0 != 0 }.reduce(0, |)
        return bits & mascara == ancestral.bits
    }

    /// O nível de cima: a peça de uma articulação e o ramo de uma peça; `nil` no ramo.
    public var ancestral: UIDDePeca? {
        guard let ultimo = Self.niveis.last(where: { bits & $0 != 0 }), ultimo != Self.niveis[0] else { return nil }
        return UIDDePeca(bits & ~ultimo)
    }

    public static let bateria = UIDDePeca(0x1000_0000)
    public static let bumbo = UIDDePeca(0x1100_0000)
    public static let caixa = UIDDePeca(0x1200_0000)
    public static let caixaAro = UIDDePeca(0x1201_0000)
    public static let caixaFantasma = UIDDePeca(0x1202_0000)
    public static let palma = UIDDePeca(0x1300_0000)
    public static let chimbal = UIDDePeca(0x1400_0000)
    public static let chimbalFechado = UIDDePeca(0x1401_0000)
    public static let chimbalAberto = UIDDePeca(0x1402_0000)
    public static let tom = UIDDePeca(0x1500_0000)
    public static let tomGrave = UIDDePeca(0x1501_0000)
    public static let tomMedio = UIDDePeca(0x1502_0000)
    public static let tomAgudo = UIDDePeca(0x1503_0000)
    public static let prato = UIDDePeca(0x1600_0000)
    public static let pratoAtaque = UIDDePeca(0x1601_0000)
    public static let pratoConducao = UIDDePeca(0x1602_0000)
    public static let percussao = UIDDePeca(0x2000_0000)
    public static let shaker = UIDDePeca(0x2100_0000)
    public static let cowbell = UIDDePeca(0x2200_0000)
    public static let conga = UIDDePeca(0x2300_0000)
    public static let congaGrave = UIDDePeca(0x2301_0000)
    public static let congaAguda = UIDDePeca(0x2302_0000)
    public static let clave = UIDDePeca(0x2400_0000)

    /// O nome de cada peça nos estilos, no JSON do motor e nos testes, com a nota General MIDI dela.
    static let tabela: [(nome: String, peca: UIDDePeca, notaGM: Int)] = [
        ("bumbo", .bumbo, 36), ("caixa", .caixa, 38), ("caixa.aro", .caixaAro, 37), ("caixa.fantasma", .caixaFantasma, 38), ("palma", .palma, 39),
        ("chimbal", .chimbal, 42), ("chimbal.fechado", .chimbalFechado, 42), ("chimbal.aberto", .chimbalAberto, 46), ("tom", .tom, 47),
        ("tom.grave", .tomGrave, 43), ("tom.medio", .tomMedio, 47), ("tom.agudo", .tomAgudo, 50), ("prato", .prato, 49),
        ("prato.ataque", .pratoAtaque, 49), ("prato.conducao", .pratoConducao, 51), ("shaker", .shaker, 70), ("cowbell", .cowbell, 56),
        ("conga", .conga, 63), ("conga.grave", .congaGrave, 64), ("conga.aguda", .congaAguda, 63), ("clave", .clave, 75),
    ]
    private static let porNome = Dictionary(uniqueKeysWithValues: tabela.map { ($0.nome, $0.peca) })
    private static let porPeca = Dictionary(uniqueKeysWithValues: tabela.map { ($0.peca, (nome: $0.nome, nota: $0.notaGM)) })

    public init?(nome: String) {
        guard let peca = Self.porNome[nome] else { return nil }
        self = peca
    }

    public var nome: String { Self.porPeca[self]?.nome ?? ancestral?.nome ?? "bateria" }
    public var notaGM: Int { Self.porPeca[self]?.nota ?? ancestral?.notaGM ?? 38 }

    /// A peça de uma batida avulsa do Logic, pela pasta do patch (a `subcategoria`) e, nos tons e chimbais, pelo nome; `nil` nos efeitos.
    public init?(batida: RecursoDeSom) {
        let nome = batida.nome.lowercased()
        func contem(_ palavras: String...) -> Bool { palavras.contains { nome.contains($0) } }
        switch batida.subcategoria {
        case "Kick": self = .bumbo
        case "Snare": self = contem("rim", "side stick", "sidestick") ? .caixaAro : .caixa
        case "Clap": self = .palma
        case "Tom": self = contem("low", "floor", "deep") ? .tomGrave : contem("high", "hi ") ? .tomAgudo : .tomMedio
        case "Hi-hat": self = contem("open") ? .chimbalAberto : .chimbalFechado
        case "Cymbal": self = contem("ride") ? .pratoConducao : .pratoAtaque
        case "Shaker": self = .shaker
        case "Percussion": self = contem("cowbell") ? .cowbell : contem("conga", "bongo") ? .conga : contem("clave", "stick", "block") ? .clave : .percussao
        default: return nil
        }
    }
}
