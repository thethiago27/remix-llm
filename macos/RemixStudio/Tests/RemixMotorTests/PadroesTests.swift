import Foundation
import PropertyBased
import RemixMotor
import Testing

// Tarefa 13.5 — Property 7: Padrões de 32 passos.
// Para todo padrão `p` de 32 passos e todo compasso `k`, `padraoDoCompasso(p, k)` é a primeira metade de `p`
// se `k` é par e a segunda se é ímpar. Para todo padrão de 16 passos ou vazio, o resultado é o próprio padrão.

private func padraoDoCompasso(_ padrao: String, compasso: Int) throws -> String {
    let r = try diagnosticar("padrao_do_compasso", #"{"padrao": "\#(padrao)", "compasso": \#(compasso)}"#)
    return try #require(r["padrao"] as? String)
}

private func padroesDoCompasso(_ padrao: String, compassos: [Int]) throws -> [String] {
    let lista = "[" + compassos.map(String.init).joined(separator: ",") + "]"
    let r = try diagnosticar("padrao_do_compasso", #"{"padrao": "\#(padrao)", "compassos": \#(lista)}"#)
    return try #require(r["padroes"] as? [Any]).compactMap { $0 as? String }
}

private func padraoAleatorio(semente: UInt64, comprimento: Int) -> String {
    let alfabeto = ["x", "o", "."]
    var estado = semente
    var saida = ""
    saida.reserveCapacity(comprimento)
    for _ in 0..<comprimento {
        estado &+= 0x9E37_79B9_7F4A_7C15
        var z = estado
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= (z >> 31)
        saida += alfabeto[Int(z % 3)]
    }
    return saida
}

@Suite("Padrões de 32 passos (Property 7)")
struct PadroesTests {
    @Test("casos explícitos: vazio, 16 passos, 32 passos, compassos pares/ímpares/negativos e padrões das referências")
    func casosExplicitos() throws {
        // Vazio permanece vazio
        for k in [-2, -1, 0, 1, 2, 159, 160] {
            #expect(try padraoDoCompasso("", compasso: k) == "")
        }

        // 16 passos permanece idêntico
        let p16 = "x...x...x...x..."
        for k in [-2, -1, 0, 1, 2, 159, 160] {
            #expect(try padraoDoCompasso(p16, compasso: k) == p16)
        }

        // 32 passos real de completo_funk.json (drop.hat)
        let primeira = "..x...x...x...x."
        let segunda = "x.x.x.x.x.x.x.x."
        let p32 = primeira + segunda
        #expect(p32.count == 32)
        #expect(try padraoDoCompasso(p32, compasso: 0) == primeira)
        #expect(try padraoDoCompasso(p32, compasso: 1) == segunda)
        #expect(try padraoDoCompasso(p32, compasso: 2) == primeira)
        #expect(try padraoDoCompasso(p32, compasso: 3) == segunda)
        #expect(try padraoDoCompasso(p32, compasso: 160) == primeira)
        #expect(try padraoDoCompasso(p32, compasso: 159) == segunda)
        // Módulo estilo Python para compasso negativo: (-1) % 2 == 1, (-2) % 2 == 0
        #expect(try padraoDoCompasso(p32, compasso: -1) == segunda)
        #expect(try padraoDoCompasso(p32, compasso: -2) == primeira)

        // Conferir todos os padrões de 32 passos presentes nos arquivos de render/sintetica/*.json
        let pasta = Referencias.versionada("render/sintetica")
        let arquivos = try FileManager.default.contentsOfDirectory(at: pasta, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        var padroes32Encontrados = 0
        for url in arquivos {
            let raiz = try #require(lerJSONExato(url) as? [String: Any])
            let plano = try #require(raiz["plano"] as? [String: Any])
            let secoes = try #require(plano["secoes"] as? [[String: Any]])
            for s in secoes {
                var candidatos: [String] = []
                for campo in ["kick", "clap", "hat", "perc"] {
                    if let p = s[campo] as? String { candidatos.append(p) }
                }
                if let b = s["baixo"] as? [String: Any], let p = b["padrao"] as? String { candidatos.append(p) }
                if let c = s["chops"] as? [String: Any], let p = c["padrao"] as? String { candidatos.append(p) }
                if let sintes = s["sintes"] as? [[String: Any]] {
                    for camada in sintes { if let p = camada["padrao"] as? String { candidatos.append(p) } }
                }
                for p in candidatos where p.count == 32 {
                    padroes32Encontrados += 1
                    #expect(try padraoDoCompasso(p, compasso: 0) == String(p.prefix(16)))
                    #expect(try padraoDoCompasso(p, compasso: 1) == String(p.suffix(16)))
                }
            }
        }
        #expect(padroes32Encontrados >= 1)
    }

    @Test("propriedade: padrões de 32 passos alternam primeira metade em compasso par e segunda em ímpar")
    func propriedadePadrao32Passos() async throws {
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max), Gen.int(in: 0...160)) { semente, k in
            let padrao = padraoAleatorio(semente: semente, comprimento: 32)
            let primeira = String(padrao.prefix(16))
            let segunda = String(padrao.suffix(16))
            let resultados = try padroesDoCompasso(padrao, compassos: [k, k + 1, k + 2])
            #expect(resultados.count == 3)
            #expect(resultados[0].count == 16)
            #expect(resultados[0] == (k % 2 == 0 ? primeira : segunda))
            #expect(resultados[1] == (k % 2 == 0 ? segunda : primeira))
            #expect(resultados[2] == resultados[0], "periodicidade de 2 compassos")
            let par = k % 2 == 0 ? resultados[0] : resultados[1]
            let impar = k % 2 == 0 ? resultados[1] : resultados[0]
            #expect(par + impar == padrao)
        }
    }

    @Test("propriedade: padrões de 16 passos ou vazios retornam o próprio padrão em qualquer compasso")
    func propriedadePadrao16OuVazio() async throws {
        await propertyCheck(count: 200, input: Gen.uint64(in: 0...UInt64.max), Gen.bool, Gen.int(in: 0...160)) { semente, vazio, k in
            let padrao = vazio ? "" : padraoAleatorio(semente: semente, comprimento: 16)
            let obtido = try padraoDoCompasso(padrao, compasso: k)
            #expect(obtido == padrao)
        }
    }
}
