import Foundation
@testable import RemixCore

extension JSONValor {
    var objeto: ObjetoJSON? { if case .objeto(let o) = self { o } else { nil } }
    var lista: [JSONValor]? { if case .lista(let l) = self { l } else { nil } }
    var texto: String? { if case .texto(let t) = self { t } else { nil } }
    var inteiro: Int? { if case .inteiro(let i) = self { Int(i) } else { nil } }
    subscript(chave: String) -> JSONValor? { objeto?[chave] }
}
