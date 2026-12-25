import Foundation
@testable import RemixCore

/// Gerador pseudoaleatório simples e determinístico (SplitMix64) para os testes de propriedade.
struct GeradorAleatorio {
    var estado: UInt64
    init(semente: UInt64) { estado = semente }
    mutating func proximo() -> UInt64 {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func inteiro(_ limite: Int) -> Int { Int(proximo() % UInt64(max(1, limite))) }
    mutating func escolher<T>(_ itens: [T]) -> T { itens[inteiro(itens.count)] }
    mutating func sorte(_ probabilidade: Double) -> Bool { Double(proximo() >> 11) / 9_007_199_254_740_992.0 < probabilidade }
}

/// Geradores de `JSONValor` para os testes do plano (`GeradoresDePlano` da tarefa 10.3).
enum GeradoresDePlano {
    static let valoresRuins: [JSONValor] = [
        .nulo, .booleano(true), .booleano(false), .inteiro(0), .inteiro(-1), .inteiro(1), .inteiro(3), .inteiro(4), .inteiro(7), .inteiro(8), .inteiro(16),
        .inteiro(160), .inteiro(161), .real(1e9), .real(0.5), .real(1.5), .real(2), .inteiro(124), .real(124), .texto(""), .texto(" "), .texto("x"),
        .texto("house"), .texto("x...x...x...x..."), .texto("x...x...x...x...."), .texto(String(repeating: "x", count: 32)), .texto("Dó#"), .texto("maior"),
        .texto("loop"), .texto("S1"), .texto("S9"), .texto("filtro_abrindo"), .texto("percussao"), .lista([]), .lista([.inteiro(1)]), .lista([.inteiro(0)]),
        .lista([.texto("x")]), .lista([.texto("riser"), .texto("filtro_abrindo")]), .objeto(ObjetoJSON()), .objeto(ObjetoJSON([("a", .inteiro(1))])),
        .real(.nan), .real(.infinity), .real(-.infinity), .real(0.19), .real(0.2), .real(1.51), .real(-0.01), .real(0.41),
        .inteiroGrande("9223372036854775808"), .inteiro(-(1 << 31)),
    ]

    /// Um JSON qualquer, de profundidade limitada.
    static func jsonQualquer(_ g: inout GeradorAleatorio, profundidade: Int = 0) -> JSONValor {
        let tipo = g.inteiro(profundidade >= 3 ? 4 : 7)
        switch tipo {
        case 0: return g.escolher(valoresRuins)
        case 1: return .inteiro(Int64(g.inteiro(200)) - 20)
        case 2: return .texto(g.escolher(["", "nenhum", "normal", "bpm", "secoes", "x...x...x...x...", "S1", "drums"]))
        case 3: return .real(Double(g.inteiro(2000)) / 10)
        case 4: return .lista((0..<g.inteiro(4)).map { _ in jsonQualquer(&g, profundidade: profundidade + 1) })
        default:
            var o = ObjetoJSON()
            let chaves = ["bpm", "secoes", "nome", "compassos", "vocal", "fonte", "kick", "baixo", "chops", "loops", "fx", "tom", "swing", "kit", "graus", "padrao"]
            for _ in 0..<g.inteiro(6) { o[g.escolher(chaves)] = jsonQualquer(&g, profundidade: profundidade + 1) }
            return .objeto(o)
        }
    }

    /// Troca ou apaga valores em caminhos sorteados do plano.
    static func mutar(_ plano: JSONValor, _ g: inout GeradorAleatorio, vezes: Int) -> JSONValor {
        var atual = plano
        for _ in 0..<vezes {
            let caminhos = caminhosDe(atual)
            guard !caminhos.isEmpty else { break }
            atual = alterar(atual, caminhos[g.inteiro(caminhos.count)][...], apagar: g.sorte(0.2), valor: g.escolher(valoresRuins))
        }
        return atual
    }

    static func caminhosDe(_ no: JSONValor, prefixo: [PassoDoCaminho] = []) -> [[PassoDoCaminho]] {
        var saida: [[PassoDoCaminho]] = []
        switch no {
        case .objeto(let o):
            for (chave, valor) in o.pares {
                saida.append(prefixo + [.chave(chave)])
                saida += caminhosDe(valor, prefixo: prefixo + [.chave(chave)])
            }
        case .lista(let l):
            for (i, valor) in l.enumerated() {
                saida.append(prefixo + [.indice(i)])
                saida += caminhosDe(valor, prefixo: prefixo + [.indice(i)])
            }
        default: break
        }
        return saida
    }

    enum PassoDoCaminho { case chave(String), indice(Int) }

    static func alterar(_ no: JSONValor, _ caminho: ArraySlice<PassoDoCaminho>, apagar: Bool, valor: JSONValor) -> JSONValor {
        guard let passo = caminho.first else { return valor }
        let ultimo = caminho.count == 1
        switch (no, passo) {
        case (.objeto(var o), .chave(let c)):
            if ultimo { o[c] = apagar ? nil : valor } else if let filho = o[c] { o[c] = alterar(filho, caminho.dropFirst(), apagar: apagar, valor: valor) }
            return .objeto(o)
        case (.lista(var l), .indice(let i)) where l.indices.contains(i):
            if ultimo { if apagar { l.remove(at: i) } else { l[i] = valor } } else { l[i] = alterar(l[i], caminho.dropFirst(), apagar: apagar, valor: valor) }
            return .lista(l)
        default: return no
        }
    }
}
