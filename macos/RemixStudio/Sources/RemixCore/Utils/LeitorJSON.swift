/// Erro de leitura: motivo, posição em caracteres (pontos de código), linha e coluna (base 1).
public struct ErroDeJSON: Error, Equatable, Sendable, CustomStringConvertible {
    public let motivo: String
    public let posicao: Int
    public let linha: Int
    public let coluna: Int
    /// "Expecting ',' delimiter: line 1 column 6 (char 5)".
    public var description: String { "\(motivo): line \(linha) column \(coluna) (char \(posicao))" }
}

/// Leitor de JSON: mensagens e posições de erro em inglês ("Expecting value"), `NaN`/`Infinity`/`-Infinity` aceitos, inteiro distinto de real, inteiros fora de Int64 como `inteiroGrande`, e chave repetida valendo a última na posição da primeira.
public enum LeitorJSON {
    public static func ler(_ texto: String) throws(ErroDeJSON) -> JSONValor {
        var leitor = Leitor(Array(texto.unicodeScalars))
        return try leitor.documento()
    }
}

private struct Leitor {
    /// A leitura é recursiva: sem um limite, um texto muito aninhado (argumento de ferramenta do LLM, corpo do MCP) estoura a pilha.
    /// Medido em debug, nos 512 KB das threads do Swift Concurrency: cai entre 200 e 300 níveis.
    static let profundidadeMaxima = 100
    let s: [Unicode.Scalar]
    let n: Int
    init(_ escalares: [Unicode.Scalar]) {
        s = escalares
        n = escalares.count
    }

    func erro(_ motivo: String, _ pos: Int) -> ErroDeJSON {
        var linha = 1, ultimaQuebra = -1
        for i in 0..<min(pos, n) where s[i] == "\n" {
            linha += 1
            ultimaQuebra = i
        }
        let coluna = ultimaQuebra >= 0 ? pos - ultimaQuebra : pos + 1
        return ErroDeJSON(motivo: motivo, posicao: pos, linha: linha, coluna: coluna)
    }

    func ehEspaco(_ c: Unicode.Scalar) -> Bool { c == " " || c == "\t" || c == "\n" || c == "\r" }
    func ehDigito(_ c: Unicode.Scalar) -> Bool { c.value >= 48 && c.value <= 57 }
    func pularEspacos(_ i: Int) -> Int {
        var i = i
        while i < n && ehEspaco(s[i]) { i += 1 }
        return i
    }

    mutating func documento() throws(ErroDeJSON) -> JSONValor {
        if n > 0 && s[0].value == 0xFEFF { throw erro("Unexpected UTF-8 BOM (decode using utf-8-sig)", 0) }
        let inicio = pularEspacos(0)
        let (valor, fim) = try valor(em: inicio)
        let depois = pularEspacos(fim)
        if depois != n { throw erro("Extra data", depois) }
        return valor
    }

    /// `scan_once`: o valor que começa em `i` e o índice logo depois dele. Falha com "Expecting value" em `i`.
    func valor(em i: Int, nivel: Int = 0) throws(ErroDeJSON) -> (JSONValor, Int) {
        guard i < n else { throw erro("Expecting value", i) }
        guard nivel <= Self.profundidadeMaxima else { throw erro("Too deeply nested", i) }
        switch s[i] {
        case "\"":
            let (texto, fim) = try escanearTexto(i + 1)
            return (.texto(texto), fim)
        case "{": return try objeto(i + 1, nivel: nivel + 1)
        case "[": return try lista(i + 1, nivel: nivel + 1)
        case "n" where casa("null", i): return (.nulo, i + 4)
        case "t" where casa("true", i): return (.booleano(true), i + 4)
        case "f" where casa("false", i): return (.booleano(false), i + 5)
        case "N" where casa("NaN", i): return (.real(.nan), i + 3)
        case "I" where casa("Infinity", i): return (.real(.infinity), i + 8)
        case "-" where casa("-Infinity", i): return (.real(-.infinity), i + 9)
        default: return try numero(i)
        }
    }

    func casa(_ palavra: String, _ i: Int) -> Bool {
        let escalares = Array(palavra.unicodeScalars)
        guard i + escalares.count <= n else { return false }
        return (0..<escalares.count).allSatisfy { s[i + $0] == escalares[$0] }
    }

    /// Um número JSON (inteiro, fração e expoente).
    func numero(_ inicio: Int) throws(ErroDeJSON) -> (JSONValor, Int) {
        var i = inicio
        let ultimo = n - 1
        if s[i] == "-" {
            i += 1
            if i > ultimo { throw erro("Expecting value", inicio) }
        }
        if s[i].value >= 49 && s[i].value <= 57 {  // 1-9: segue com todos os dígitos
            i += 1
            while i <= ultimo && ehDigito(s[i]) { i += 1 }
        } else if s[i] == "0" {
            i += 1  // começa em 0: só um dígito inteiro
        } else {
            throw erro("Expecting value", inicio)
        }
        var real = false
        if i < ultimo && s[i] == "." && ehDigito(s[i + 1]) {
            real = true
            i += 2
            while i <= ultimo && ehDigito(s[i]) { i += 1 }
        }
        if i < ultimo && (s[i] == "e" || s[i] == "E") {
            let inicioExp = i
            i += 1
            if i < ultimo && (s[i] == "-" || s[i] == "+") { i += 1 }
            while i <= ultimo && ehDigito(s[i]) { i += 1 }
            if ehDigito(s[i - 1]) { real = true } else { i = inicioExp }  // sem dígito no expoente: volta
        }
        var lexema = String.UnicodeScalarView()
        lexema.append(contentsOf: s[inicio..<i])
        let texto = String(lexema)
        if real { return (.real(Double(texto) ?? .nan), i) }
        if let inteiro = Int64(texto) { return (.inteiro(inteiro), i) }
        return (.inteiroGrande(texto), i)
    }

    /// Uma string JSON: `i` é o índice logo depois da aspa de abertura.
    func escanearTexto(_ comeco: Int) throws(ErroDeJSON) -> (String, Int) {
        let aberta = comeco - 1
        var saida = String.UnicodeScalarView()
        var i = comeco
        func hex(_ c: Unicode.Scalar) -> UInt32? {
            switch c.value {
            case 48...57: c.value - 48
            case 97...102: c.value - 87
            case 65...70: c.value - 55
            default: nil
            }
        }
        while true {
            var j = i
            while j < n && s[j] != "\"" && s[j] != "\\" {
                if s[j].value <= 0x1f { throw erro("Invalid control character at", j) }
                j += 1
            }
            saida.append(contentsOf: s[i..<j])
            guard j < n else { throw erro("Unterminated string starting at", aberta) }
            if s[j] == "\"" { return (String(saida), j + 1) }
            // barra invertida em j
            var proximo = j + 1
            guard proximo < n else { throw erro("Unterminated string starting at", aberta) }
            let c = s[proximo]
            if c != "u" {
                let fim = proximo + 1
                switch c {
                case "\"": saida.append("\"")
                case "\\": saida.append("\\")
                case "/": saida.append("/")
                case "b": saida.append("\u{08}")
                case "f": saida.append("\u{0C}")
                case "n": saida.append("\n")
                case "r": saida.append("\r")
                case "t": saida.append("\t")
                default: throw erro("Invalid \\escape", fim - 2)
                }
                i = fim
                continue
            }
            proximo += 1  // primeiro dígito hexadecimal
            var fim = proximo + 4
            if fim >= n { throw erro("Invalid \\uXXXX escape", proximo - 1) }
            var codigo: UInt32 = 0
            for k in proximo..<fim {
                guard let d = hex(s[k]) else { throw erro("Invalid \\uXXXX escape", fim - 5) }
                codigo = codigo << 4 | d
            }
            var cursor = fim
            if codigo >= 0xD800 && codigo <= 0xDBFF && fim + 6 < n && s[cursor] == "\\" && s[cursor + 1] == "u" {
                cursor += 2
                fim += 6
                var segundo: UInt32 = 0
                for k in cursor..<fim {
                    guard let d = hex(s[k]) else { throw erro("Invalid \\uXXXX escape", fim - 5) }
                    segundo = segundo << 4 | d
                }
                if segundo >= 0xDC00 && segundo <= 0xDFFF { codigo = 0x10000 + ((codigo - 0xD800) << 10) + (segundo - 0xDC00) } else { fim -= 6 }
            }
            // Substituto solto: a String do Swift não tem como guardá-lo; vira U+FFFD.
            saida.append(Unicode.Scalar(codigo) ?? "\u{FFFD}")
            i = fim
        }
    }

    func lista(_ comeco: Int, nivel: Int) throws(ErroDeJSON) -> (JSONValor, Int) {
        var itens: [JSONValor] = []
        var i = pularEspacos(comeco)
        if i >= n || s[i] != "]" {
            while true {
                let (v, fim) = try valor(em: i, nivel: nivel)
                itens.append(v)
                i = pularEspacos(fim)
                if i < n && s[i] == "]" { break }
                if i >= n || s[i] != "," { throw erro("Expecting ',' delimiter", i) }
                i = pularEspacos(i + 1)
            }
        }
        return (.lista(itens), i + 1)
    }

    func objeto(_ comeco: Int, nivel: Int) throws(ErroDeJSON) -> (JSONValor, Int) {
        var resultado = ObjetoJSON()
        var i = pularEspacos(comeco)
        if i >= n || s[i] != "}" {
            while true {
                if i >= n || s[i] != "\"" { throw erro("Expecting property name enclosed in double quotes", i) }
                let (chave, fimChave) = try escanearTexto(i + 1)
                i = pularEspacos(fimChave)
                if i >= n || s[i] != ":" { throw erro("Expecting ':' delimiter", i) }
                i = pularEspacos(i + 1)
                let (v, fim) = try valor(em: i, nivel: nivel)
                resultado[chave] = v
                i = pularEspacos(fim)
                if i < n && s[i] == "}" { break }
                if i >= n || s[i] != "," { throw erro("Expecting ',' delimiter", i) }
                i = pularEspacos(i + 1)
            }
        }
        return (.objeto(resultado), i + 1)
    }
}
