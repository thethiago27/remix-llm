/// Escritor de JSON que reproduz `json.dumps(valor, ensure_ascii=False, indent=2)` do Python: ordem de inserção das chaves, `repr` de float do
/// Python (`1.0`, `1e-05`, `1e+16`), `NaN`/`Infinity`/`-Infinity` e só o escape que o `json` faz (`"`, `\`, `\n`, `\r`, `\t`, `\b`, `\f` e `\u00XX`
/// para os demais controles abaixo de 0x20). Sem `indentacao`, usa os separadores padrão do Python (", " e ": ").
public enum EscritorJSON {
    public static func escrever(_ valor: JSONValor, indentacao: Int? = 2) -> String {
        var saida = ""
        escrever(valor, indentacao: indentacao, nivel: 0, em: &saida)
        return saida
    }

    private static func escrever(_ valor: JSONValor, indentacao: Int?, nivel: Int, em saida: inout String) {
        switch valor {
        case .nulo: saida += "null"
        case .booleano(let b): saida += b ? "true" : "false"
        case .inteiro(let i): saida += String(i)
        case .inteiroGrande(let lexema): saida += lexema
        case .real(let x): saida += textoDoFloat(x)
        case .texto(let t): escreverTexto(t, em: &saida)
        case .lista(let itens):
            if itens.isEmpty { saida += "[]"; return }
            saida += "["
            for (i, item) in itens.enumerated() {
                separador(i, indentacao: indentacao, nivel: nivel + 1, em: &saida)
                escrever(item, indentacao: indentacao, nivel: nivel + 1, em: &saida)
            }
            fechar("]", indentacao: indentacao, nivel: nivel, em: &saida)
        case .objeto(let objeto):
            if objeto.count == 0 { saida += "{}"; return }
            saida += "{"
            for (i, par) in objeto.pares.enumerated() {
                separador(i, indentacao: indentacao, nivel: nivel + 1, em: &saida)
                escreverTexto(par.chave, em: &saida)
                saida += ": "
                escrever(par.valor, indentacao: indentacao, nivel: nivel + 1, em: &saida)
            }
            fechar("}", indentacao: indentacao, nivel: nivel, em: &saida)
        }
    }

    private static func separador(_ indice: Int, indentacao: Int?, nivel: Int, em saida: inout String) {
        if let n = indentacao {
            if indice > 0 { saida += "," }
            saida += "\n" + String(repeating: " ", count: n * nivel)
        } else if indice > 0 {
            saida += ", "
        }
    }

    private static func fechar(_ fecho: String, indentacao: Int?, nivel: Int, em saida: inout String) {
        if let n = indentacao { saida += "\n" + String(repeating: " ", count: n * nivel) }
        saida += fecho
    }

    /// `float.__repr__` do json: `NaN`, `Infinity` e `-Infinity` em vez de `nan` e `inf`.
    static func textoDoFloat(_ x: Double) -> String {
        if x.isNaN { return "NaN" }
        if x.isInfinite { return x < 0 ? "-Infinity" : "Infinity" }
        return reprPython(x)
    }

    private static func escreverTexto(_ texto: String, em saida: inout String) {
        saida += "\""
        for c in texto.unicodeScalars {
            switch c {
            case "\"": saida += "\\\""
            case "\\": saida += "\\\\"
            case "\n": saida += "\\n"
            case "\r": saida += "\\r"
            case "\t": saida += "\\t"
            case "\u{08}": saida += "\\b"
            case "\u{0C}": saida += "\\f"
            default:
                if c.value < 0x20 {
                    let hex = String(c.value, radix: 16)
                    saida += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    saida.unicodeScalars.append(c)
                }
            }
        }
        saida += "\""
    }
}
