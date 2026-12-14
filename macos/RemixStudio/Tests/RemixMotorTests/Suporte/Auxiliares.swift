import Foundation
@testable import RemixCore

extension JSONValor {
    var objeto: ObjetoJSON? { if case .objeto(let o) = self { o } else { nil } }
    var lista: [JSONValor]? { if case .lista(let l) = self { l } else { nil } }
    var texto: String? { if case .texto(let t) = self { t } else { nil } }
}

/// Gerador determinístico (SplitMix64) para as propriedades: o mesmo resultado em toda máquina.
struct Sorteio {
    var estado: UInt64
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func inteiro(_ faixa: ClosedRange<Int>) -> Int { faixa.lowerBound + Int(proximo() % UInt64(faixa.count)) }
    mutating func escolher<T>(_ itens: [T]) -> T { itens[inteiro(0...(itens.count - 1))] }
}
