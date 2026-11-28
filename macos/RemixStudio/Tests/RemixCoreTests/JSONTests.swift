import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Property 1 (tarefas 7.1 a 7.3): o JSON do Swift é o do Python. Fixtures do grupo "json_python" (json.loads/dumps, JSONDecodeError e repr do Python 3.11)
// e os payloads de planejamento da tarefa 2.8 (schema, resumo, planos das regras).

private func lerJSON(_ texto: String) throws -> JSONValor { try LeitorJSON.ler(texto) }

private func objeto(_ valor: JSONValor?) -> ObjetoJSON? {
    if case .objeto(let o)? = valor { return o }
    return nil
}
private func lista(_ valor: JSONValor?) -> [JSONValor]? {
    if case .lista(let l)? = valor { return l }
    return nil
}
private func texto(_ valor: JSONValor?) -> String? {
    if case .texto(let t)? = valor { return t }
    return nil
}
private func inteiro(_ valor: JSONValor?) -> Int? {
    if case .inteiro(let i)? = valor { return Int(i) }
    return nil
}

/// Tipos dos números na ordem em que aparecem, como o `_tipado` da captura.
private func tipos(_ valor: JSONValor) -> [String] {
    switch valor {
    case .inteiro: ["inteiro"]
    case .inteiroGrande: ["inteiro_grande"]
    case .real: ["real"]
    case .lista(let itens): itens.flatMap(tipos)
    case .objeto(let o): o.pares.flatMap { tipos($0.valor) }
    default: []
    }
}

@Suite("JSON compatível com o Python")
struct JSONTests {
    // MARK: Leitor

    @Test("válidos: o Python e o Swift concordam sobre os tipos e o texto escrito (indent=2 e compacto)")
    func validos() throws {
        let casos = try #require(lista(try lerJSON(Referencias.texto("json/validos.json"))))
        #expect(casos.count > 100)
        for caso in casos {
            let c = try #require(objeto(caso)), entrada = try #require(texto(c["texto"]))
            let valor: JSONValor
            do { valor = try lerJSON(entrada) } catch { Issue.record("não leu \(reprPython(entrada)): \(error)"); continue }
            let esperadoTipos = try #require(lista(c["tipos"])).compactMap(texto)
            #expect(tipos(valor) == esperadoTipos, "tipos de \(reprPython(entrada))")
            #expect(EscritorJSON.escrever(valor) == texto(c["indent2"]), "indent=2 de \(reprPython(entrada))")
            #expect(EscritorJSON.escrever(valor, indentacao: nil) == texto(c["compacto"]), "compacto de \(reprPython(entrada))")
        }
    }

    @Test("inválidos: motivo, posição, linha e coluna são os do json.JSONDecodeError")
    func invalidos() throws {
        let casos = try #require(lista(try lerJSON(Referencias.texto("json/invalidos.json"))))
        #expect(casos.count >= 70)
        for caso in casos {
            let c = try #require(objeto(caso)), entrada = try #require(texto(c["texto"]))
            let esperado = ErroDeJSON(motivo: try #require(texto(c["motivo"])), posicao: try #require(inteiro(c["pos"])),
                                      linha: try #require(inteiro(c["linha"])), coluna: try #require(inteiro(c["coluna"])))
            do {
                _ = try lerJSON(entrada)
                Issue.record("o Swift aceitou \(reprPython(entrada))")
            } catch {
                let obtido = error as? ErroDeJSON
                #expect(obtido == esperado, "\(reprPython(entrada)): \(error) contra \(esperado)")
            }
        }
    }

    @Test("a mensagem do erro sai no formato do Python")
    func mensagem() {
        do { _ = try lerJSON("[1, 2") } catch { #expect("\(error)" == "Expecting ',' delimiter: line 1 column 6 (char 5)") }
        do { _ = try lerJSON("{\n  \"a\": ,\n}") } catch { #expect("\(error)" == "Expecting value: line 2 column 8 (char 9)") }
    }

    @Test("inteiro e real são distintos, inteiros grandes guardam o lexema e NaN e Infinity entram")
    func distincoes() throws {
        #expect(try lerJSON("8") == .inteiro(8))
        #expect(try lerJSON("8.0") == .real(8))
        #expect(try lerJSON("8") != lerJSON("8.0"))
        #expect(try lerJSON("-0") == .inteiro(0))
        #expect(try lerJSON("9223372036854775807") == .inteiro(Int64.max))
        #expect(try lerJSON("9223372036854775808") == .inteiroGrande("9223372036854775808"))
        #expect(try lerJSON("-9223372036854775809") == .inteiroGrande("-9223372036854775809"))
        #expect(try lerJSON("1e400") == .real(.infinity))
        #expect(try lerJSON("Infinity") == .real(.infinity))
        #expect(try lerJSON("-Infinity") == .real(-.infinity))
        guard case .real(let nan) = try lerJSON("NaN") else { Issue.record("NaN não virou real"); return }
        #expect(nan.isNaN)
        guard case .real(let zero) = try lerJSON("-0.0") else { return }
        #expect(zero == 0 && zero.sign == .minus)
    }

    @Test("chave duplicada: vale a última, na posição da primeira")
    func chavesDuplicadas() throws {
        let valor = try lerJSON(#"{"a": 1, "b": 2, "a": 3}"#)
        let o = try #require(objeto(valor))
        #expect(o.chaves == ["a", "b"])
        #expect(o["a"] == .inteiro(3) && o["b"] == .inteiro(2))
        #expect(EscritorJSON.escrever(valor, indentacao: nil) == #"{"a": 3, "b": 2}"#)
    }

    @Test("ObjetoJSON: atribuir mantém a posição, remover tira a chave e a igualdade depende da ordem")
    func objetoJSON() {
        var o = ObjetoJSON([("x", .inteiro(1)), ("y", .inteiro(2)), ("z", .inteiro(3))])
        o["y"] = .inteiro(20)
        #expect(o.chaves == ["x", "y", "z"] && o["y"] == .inteiro(20))
        o["y"] = nil
        #expect(o.chaves == ["x", "z"] && o["y"] == nil && o["z"] == .inteiro(3))
        o["w"] = .nulo
        #expect(o.chaves == ["x", "z", "w"])
        let a = ObjetoJSON([("a", .nulo), ("b", .nulo)]), b = ObjetoJSON([("b", .nulo), ("a", .nulo)])
        #expect(a != b)
        #expect(a == ObjetoJSON([("a", .nulo), ("b", .nulo)]) && a.hashValue == ObjetoJSON([("a", .nulo), ("b", .nulo)]).hashValue)
    }

    // MARK: Ida e volta (Property 1)

    @Test("propriedade: ler(escrever(v)) == v para valores sem NaN, com indent=2 e compacto")
    func idaEVolta() async {
        await propertyCheck(count: 300, input: Gen.int(in: 0...Int(Int32.max))) { semente in
            var gerador = SplitMix(semente: UInt64(semente))
            let valor = sortear(&gerador, profundidade: 0)
            for indentacao in [2, nil] as [Int?] {
                let texto = EscritorJSON.escrever(valor, indentacao: indentacao)
                let volta = try LeitorJSON.ler(texto)
                #expect(volta == valor, "indentação \(String(describing: indentacao)), semente \(semente)")
                #expect(EscritorJSON.escrever(volta, indentacao: indentacao) == texto, "escrever é estável, semente \(semente)")
            }
        }
    }

    @Test("propriedade: um double qualquer volta ao mesmo valor pelo texto do Python")
    func doublesVoltam() async {
        await propertyCheck(count: 2000, input: Gen.uint64(in: 0...UInt64.max)) { bits in
            let x = Double(bitPattern: bits)
            guard x.isFinite else { return }
            let texto = EscritorJSON.escrever(.real(x), indentacao: nil)
            guard case .real(let y) = try LeitorJSON.ler(texto) else { Issue.record("\(texto) não voltou como real"); return }
            #expect(y.bitPattern == x.bitPattern, "\(texto)")
            #expect(reprPython(x) == texto)
        }
    }

    // MARK: repr e formatos

    @Test("reprPython de textos, floats e valores bate com o repr() do Python")
    func reprs() throws {
        let r = try #require(objeto(try lerJSON(Referencias.texto("json/reprs.json"))))
        for caso in try #require(lista(r["textos"])) {
            let c = try #require(objeto(caso)), original = try #require(texto(c["texto"]))
            #expect(reprPython(original) == texto(c["repr"]), "repr de \(String(describing: texto(c["repr"])))")
        }
        for caso in try #require(lista(r["floats"])) {
            let c = try #require(objeto(caso)), bits = try #require(texto(c["bits"]))
            let x = try #require(Double(bits))  // float.hex é aceito por Double(_:)
            #expect(reprPython(x) == texto(c["repr"]), "repr de \(bits)")
            #expect(EscritorJSON.escrever(.real(x), indentacao: nil) == texto(c["json"]))
        }
        for caso in try #require(lista(r["valores"])) {
            let c = try #require(objeto(caso)), python = try #require(texto(c["python"]))
            let valor = try lerJSON(python)
            #expect(reprPython(valor) == texto(c["repr"]), "repr de \(python)")
        }
    }

    @Test("formatarComoPython: :.1f e :.0% batem com o Python (arredondamento exato do valor binário)")
    func formatos() throws {
        let r = try #require(objeto(try lerJSON(Referencias.texto("json/reprs.json"))))
        for caso in try #require(lista(r["formato_1f"])) {
            let c = try #require(objeto(caso)), bits = try #require(texto(c["bits"]))
            let x = try #require(Double(bits))
            #expect(formatarComoPython(x, casas: 1) == texto(c["texto"]), "\(x):.1f")
        }
        for caso in try #require(lista(r["formato_0pct"])) {
            let c = try #require(objeto(caso)), bits = try #require(texto(c["bits"]))
            let x = try #require(Double(bits))
            #expect(formatarPercentualComoPython(x) == texto(c["texto"]), "\(x):.0%")
        }
    }

    // MARK: Payloads de referência (Requisito 4.6)

    @Test("schema e resumo da tarefa 2.8: ler e escrever devolve os mesmos bytes UTF-8 do json.dumps(indent=2, ensure_ascii=False)")
    func schemaEResumo() throws {
        let linhas = try Referencias.linhas("planejamento/schema_e_resumo.jsonl")
        #expect(linhas.count == 12)
        for linha in linhas {
            let registro = try #require(objeto(try lerJSON(linha)))
            for campo in ["schema_texto", "resumo_texto"] {
                let original = try #require(texto(registro[campo]))
                let valor = try lerJSON(original)
                #expect(Array(EscritorJSON.escrever(valor).utf8) == Array(original.utf8), "\(campo) de \(String(describing: texto(registro["analise"])))/\(String(describing: texto(registro["stems"])))")
            }
        }
    }

    @Test("planos das regras (120 linhas da 2.8): ida e volta e leitura estável do JSONL inteiro")
    func planosDasRegras() throws {
        let linhas = try Referencias.linhas("planejamento/regras.jsonl")
        #expect(linhas.count == 120)
        for linha in linhas {
            let valor = try lerJSON(linha)
            let compacto = EscritorJSON.escrever(valor, indentacao: nil)
            #expect(try lerJSON(compacto) == valor)
            let indentado = EscritorJSON.escrever(valor)
            #expect(try lerJSON(indentado) == valor)
            // o JSONL foi gravado com separadores compactos ("," e ":"): tirar os espaços de fora das strings reproduz a linha
            #expect(compactoSemEspacos(compacto) == linha)
        }
    }

    @Test("corpus de validação, bases e helpers da 2.8 passam pelo leitor e o texto escrito é estável (alguns trazem NaN, que não é igual a si mesmo)")
    func demaisFixtures() throws {
        func conferir(_ original: String, _ nome: String) throws {
            let escrito = EscritorJSON.escrever(try lerJSON(original))
            let relido = try lerJSON(escrito)
            #expect(EscritorJSON.escrever(relido) == escrito, "\(nome)")
        }
        for (i, linha) in try Referencias.linhas("planejamento/validacao_corpus.jsonl").enumerated() { try conferir(linha, "validacao_corpus.jsonl:\(i + 1)") }
        for arquivo in ["planejamento/helpers.json", "planejamento/validacao_bases.json", "planejamento/analise_demo.json", "planejamento/validacao_corpus_resumo.json"] {
            try conferir(try Referencias.texto(arquivo), arquivo)
        }
    }
}

// MARK: - Apoio

/// Tira os espaços depois de "," e ":" fora de strings (o JSONL da captura usa separadores compactos).
private func compactoSemEspacos(_ texto: String) -> String {
    var saida = String.UnicodeScalarView()
    var dentro = false, escape = false
    let escalares = Array(texto.unicodeScalars)
    var i = 0
    while i < escalares.count {
        let c = escalares[i]
        saida.append(c)
        if dentro {
            if escape { escape = false } else if c == "\\" { escape = true } else if c == "\"" { dentro = false }
        } else if c == "\"" {
            dentro = true
        } else if (c == "," || c == ":"), i + 1 < escalares.count, escalares[i + 1] == " " {
            i += 1
        }
        i += 1
    }
    return String(saida)
}

private struct SplitMix {
    var estado: UInt64
    init(semente: UInt64) { estado = semente }
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func inteiro(_ limite: Int) -> Int { Int(proximo() % UInt64(limite)) }
}

private let textos = ["", "a", "abc", "é", "中文", "😀", "a\"b", "a\\b", "linha\nnova", "tab\t", "\u{0}", "\u{1F}", "\u{7F}", "\u{2028}", "x y", "{}", "[1]", "null"]

private func sortear(_ g: inout SplitMix, profundidade: Int) -> JSONValor {
    let tipo = g.inteiro(profundidade >= 3 ? 7 : 9)
    switch tipo {
    case 0: return .nulo
    case 1: return .booleano(g.inteiro(2) == 0)
    case 2: return .inteiro(Int64(bitPattern: g.proximo()) >> UInt64(g.inteiro(60)))
    case 3: return .inteiroGrande(["9223372036854775808", "-9223372036854775809", "123456789012345678901234567890"][g.inteiro(3)])
    case 4:
        var x = Double(bitPattern: g.proximo())
        while !x.isFinite { x = Double(bitPattern: g.proximo()) }
        return .real(x)
    case 5: return .real([0.0, -0.0, 1.0, 8.0, 0.1, 1e16, 1e-5, 123456.789, .infinity, -.infinity][g.inteiro(10)])
    case 6: return .texto(textos[g.inteiro(textos.count)])
    case 7: return .lista((0..<g.inteiro(5)).map { _ in sortear(&g, profundidade: profundidade + 1) })
    default:
        var o = ObjetoJSON()
        for i in 0..<g.inteiro(5) { o[textos[g.inteiro(textos.count)] + String(i)] = sortear(&g, profundidade: profundidade + 1) }
        return .objeto(o)
    }
}
