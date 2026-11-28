import Foundation

/// Como o Python vê um valor do JSON: `bool(x)` e `str(x)`. A validação e os modelos dependem disso para reproduzir `validacao.py` e `dominio.py`.
extension JSONValor {
    /// `bool(x)`: `None`, `False`, 0, 0.0, `""`, `[]` e `{}` são falsos; o resto é verdadeiro (inclusive NaN).
    public var ehVerdadeiro: Bool {
        switch self {
        case .nulo: false
        case .booleano(let b): b
        case .inteiro(let i): i != 0
        case .inteiroGrande: true
        case .real(let x): x != 0
        case .texto(let t): !t.isEmpty
        case .lista(let l): !l.isEmpty
        case .objeto(let o): o.count > 0
        }
    }

    /// `str(x)`: o próprio texto para strings e o `repr` para o resto (`None`, `True`, `8.0`, `[1, 2]`, `{'a': 1}`).
    public var strPython: String {
        if case .texto(let t) = self { return t }
        return reprPython(self)
    }

    /// `isinstance(v, int)` sem contar `bool`.
    var ehInteiroPython: Bool {
        switch self {
        case .inteiro, .inteiroGrande: true
        default: false
        }
    }

    /// `isinstance(v, (int, float)) and not bool and math.isfinite(v)`.
    var ehNumeroFinitoPython: Bool {
        switch self {
        case .inteiro, .inteiroGrande: true
        case .real(let x): x.isFinite
        default: false
        }
    }

    /// O valor numérico como double (inteiros enormes viram o double mais próximo). `nil` se não for número.
    var comoDoublePython: Double? {
        switch self {
        case .inteiro(let i): Double(i)
        case .inteiroGrande(let t): Double(t)
        case .real(let x): x
        default: nil
        }
    }
}

/// `round(x, casas)` do Python para floats: arredonda o valor binário exato para `casas` decimais (meio para par só quando o valor exato é meio)
/// e devolve o double mais próximo do resultado. É o que `"%.Nf"` seguido de nova leitura faz.
public func arredondarPython(_ x: Double, casas: Int) -> Double {
    guard x.isFinite else { return x }
    return Double(String(format: "%.\(casas)f", x)) ?? x
}
