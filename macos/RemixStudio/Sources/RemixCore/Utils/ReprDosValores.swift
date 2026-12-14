import Foundation

// A forma literal dos valores do JSON nas mensagens de validação (`(recebi 'oito')`, `None`, `True`, `8.0`) e os formatos `{bpm:.1f}` e
// `{vocal:.0%}`. As categorias do Unicode são as de 2021 (Unicode 14); as mais novas que o Swift conhece só mudam o resultado para caracteres
// atribuídos depois disso.

/// `repr(float)`: o menor texto que volta ao mesmo double, em notação científica quando o expoente decimal é menor que -4 ou maior que 16.
public func reprDoValor(_ x: Double) -> String {
    if x.isNaN { return "nan" }
    if x.isInfinite { return x < 0 ? "-inf" : "inf" }
    if x == 0 { return x.sign == .minus ? "-0.0" : "0.0" }
    let (digitos, decpt) = digitosMaisCurtos(abs(x))
    let sinal = x < 0 ? "-" : ""
    let d = Array(digitos)
    if decpt <= -4 || decpt > 16 {  // `repr` usa o expoente fora de 1e-4 <= |x| < 1e16
        let expoente = decpt - 1
        let mantissa = d.count == 1 ? String(d[0]) : String(d[0]) + "." + String(d[1...])
        let absoluto = String(abs(expoente))
        return sinal + mantissa + "e" + (expoente < 0 ? "-" : "+") + (absoluto.count < 2 ? "0" : "") + absoluto
    }
    if decpt <= 0 { return sinal + "0." + String(repeating: "0", count: -decpt) + digitos }
    if decpt >= d.count { return sinal + digitos + String(repeating: "0", count: decpt - d.count) + ".0" }
    return sinal + String(d[..<decpt]) + "." + String(d[decpt...])
}

/// Dígitos decimais mais curtos que identificam `x` (positivo, finito, diferente de zero) e a posição da vírgula: x = 0.DIGITOS × 10^decpt.
private func digitosMaisCurtos(_ x: Double) -> (String, Int) {
    // `description` do Swift é o menor texto que volta ao mesmo double; só a formatação difere.
    let texto = x.description
    let partes = texto.split(separator: "e", maxSplits: 1)
    let expoente = partes.count > 1 ? Int(partes[1])! : 0
    let mantissa = partes[0].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    let inteira = String(mantissa[0]), fracao = mantissa.count > 1 ? String(mantissa[1]) : ""
    var digitos = Array(inteira + fracao)
    var decpt = inteira.count + expoente
    while digitos.first == "0" && digitos.count > 1 {
        digitos.removeFirst()
        decpt -= 1
    }
    while digitos.last == "0" && digitos.count > 1 { digitos.removeLast() }
    return (String(digitos), decpt)
}

/// `repr(str)`: aspas simples, a menos que o texto tenha `'` e não tenha `"`; escapes `\\`, `\n`, `\r`, `\t`, `\xNN`, `\uNNNN` e `\UNNNNNNNN` para o
/// que não é imprimível.
public func reprDoValor(_ texto: String) -> String {
    let escalares = texto.unicodeScalars
    let aspa: Unicode.Scalar = escalares.contains("'") && !escalares.contains("\"") ? "\"" : "'"
    var saida = String.UnicodeScalarView()
    saida.append(aspa)
    for c in escalares {
        switch c {
        case aspa, "\\":
            saida.append("\\")
            saida.append(c)
        case "\n": saida.append(contentsOf: "\\n".unicodeScalars)
        case "\r": saida.append(contentsOf: "\\r".unicodeScalars)
        case "\t": saida.append(contentsOf: "\\t".unicodeScalars)
        default:
            if c.value < 0x20 || c.value == 0x7F {
                saida.append(contentsOf: hexa("\\x", c.value, 2).unicodeScalars)
            } else if c.value < 0x7F || impressivel(c) {
                saida.append(c)
            } else if c.value <= 0xFF {
                saida.append(contentsOf: hexa("\\x", c.value, 2).unicodeScalars)
            } else if c.value <= 0xFFFF {
                saida.append(contentsOf: hexa("\\u", c.value, 4).unicodeScalars)
            } else {
                saida.append(contentsOf: hexa("\\U", c.value, 8).unicodeScalars)
            }
        }
    }
    saida.append(aspa)
    return String(saida)
}

private func hexa(_ prefixo: String, _ valor: UInt32, _ largura: Int) -> String {
    let h = String(valor, radix: 16)
    return prefixo + String(repeating: "0", count: max(0, largura - h.count)) + h
}

/// `str.isprintable` por caractere: não imprimíveis são as categorias Cc, Cf, Cs, Co, Cn, Zl, Zp e Zs (exceto o espaço ASCII).
private func impressivel(_ c: Unicode.Scalar) -> Bool {
    if c == " " { return true }
    switch c.properties.generalCategory {
    case .control, .format, .surrogate, .privateUse, .unassigned, .lineSeparator, .paragraphSeparator, .spaceSeparator: return false
    default: return true
    }
}

/// A forma literal de um valor do JSON nas mensagens: `None`, `True`, `False`, `8`, `8.0`, `'texto'`, `[1, 2]`, `{'a': 1}`.
public func reprDoValor(_ valor: JSONValor) -> String {
    switch valor {
    case .nulo: return "None"
    case .booleano(let b): return b ? "True" : "False"
    case .inteiro(let i): return String(i)
    case .inteiroGrande(let lexema): return lexema
    case .real(let x): return reprDoValor(x)
    case .texto(let t): return reprDoValor(t)
    case .lista(let itens): return "[" + itens.map(reprDoValor).joined(separator: ", ") + "]"
    case .objeto(let o): return "{" + o.pares.map { reprDoValor($0.chave) + ": " + reprDoValor($0.valor) }.joined(separator: ", ") + "}"
    }
}

/// `f"{x:.{casas}f}"`: arredondamento exato do valor binário (meio para par), como o `printf` correto do Darwin.
public func formatarComCasas(_ x: Double, casas: Int) -> String {
    if x.isNaN { return "nan" }
    if x.isInfinite { return x < 0 ? "-inf" : "inf" }
    return String(format: "%.\(casas)f", x)
}

/// `f"{x:.{casas}%}"`: multiplica por 100 em double, formata com `casas` decimais e acrescenta `%`.
public func formatarPercentual(_ x: Double, casas: Int = 0) -> String {
    if x.isNaN { return "nan%" }
    if x.isInfinite { return (x < 0 ? "-inf" : "inf") + "%" }
    return formatarComCasas(x * 100, casas: casas) + "%"
}
