import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Property 1 (tarefas 7.1 a 7.3): o leitor e o escritor de JSON. Mensagens de erro com posição, inteiro distinto de real, inteiros grandes,
// NaN e Infinity, chave repetida, ordem das chaves e a ida e volta de valores e doubles pelo texto.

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

/// Tipos dos números na ordem em que aparecem.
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

@Suite("Leitor e escritor de JSON")
struct JSONTests {
    // MARK: Leitor

    @Test("a mensagem do erro traz o motivo, a linha, a coluna e o caractere")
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

    @Test("propriedade: um double qualquer volta ao mesmo valor pelo texto")
    func doublesVoltam() async {
        await propertyCheck(count: 2000, input: Gen.uint64(in: 0...UInt64.max)) { bits in
            let x = Double(bitPattern: bits)
            guard x.isFinite else { return }
            let texto = EscritorJSON.escrever(.real(x), indentacao: nil)
            guard case .real(let y) = try LeitorJSON.ler(texto) else { Issue.record("\(texto) não voltou como real"); return }
            #expect(y.bitPattern == x.bitPattern, "\(texto)")
            #expect(reprDoValor(x) == texto)
        }
    }

    // MARK: repr e formatos

    // MARK: Payloads de referência (Requisito 4.6)

    @Test("um JSON aninhado demais é recusado com erro, sem estourar a pilha")
    func jsonAninhado() throws {
        _ = try LeitorJSON.ler(String(repeating: "[", count: 100) + String(repeating: "]", count: 100))
        #expect(throws: ErroDeJSON.self) { _ = try LeitorJSON.ler(String(repeating: "[", count: 200_000)) }
        #expect(throws: ErroDeJSON.self) { _ = try LeitorJSON.ler(String(repeating: "{\"a\":", count: 200_000)) }
    }
}

// MARK: - Apoio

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
