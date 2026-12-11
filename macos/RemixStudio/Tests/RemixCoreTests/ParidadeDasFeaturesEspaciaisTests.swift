import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.5 (design de 10/12/2026, seção 6 e Apêndice A): a paridade do extrator de features espaciais do app (vDSP) com o do treino
// (tools/treino-espacial/contrato_espacial.py, torch.fft), pelas fixtures de Tests/Referencias/espacial-atmos/. Os sinais são as receitas de
// `casos.json` (senos e um ruído de LCG de 64 bits), refeitas aqui; as saídas esperadas são as do Python. A meta é 1e-4.

private enum ReceitaDeSinal {
    static func ruido(_ semente: UInt64, _ n: Int) -> [Double] {
        var x = semente
        return (0..<n).map { _ in
            x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(x >> 11) * 0x1p-53 * 2 - 1
        }
    }

    static func canal(_ componentes: [JSONValor], _ n: Int) throws -> [Float] {
        var soma = [Double](repeating: 0, count: n)
        for componente in componentes {
            guard case .objeto(let c) = componente else { throw ErroDeModelo("componente sem objeto") }
            func numeros(_ chave: String) -> [Double]? {
                guard case .lista(let itens)? = c[chave] else { return nil }
                return itens.compactMap { $0.comoDoublePython }
            }
            var v: [Double]
            if let s = numeros("seno") {
                v = (0..<n).map { s[1] * sin(2 * Double.pi * s[0] * Double($0) / 44_100) }
            } else if let d = numeros("dc") {
                v = [Double](repeating: d[0], count: n)
            } else if let r = numeros("ruido") {
                v = ruido(UInt64(r[0]), n).map { r[1] * $0 }
            } else {
                throw ErroDeModelo("componente desconhecido")
            }
            if let janela = numeros("janela") {
                for i in 0..<n where !(Double(i) >= janela[0] && Double(i) < janela[1]) { v[i] = 0 }
            }
            for i in 0..<n { soma[i] += v[i] }
        }
        return soma.map(Float.init)
    }
}

@Suite("A paridade das features espaciais com o treino em Python (tarefa 48.5)")
struct ParidadeDasFeaturesEspaciaisTests {
    @Test("os dois casos das fixtures: as fronteiras iguais, as 24 features a menos de 1e-4, a condição exata e o dB de energia a 1e-6",
          arguments: ["cantos", "grade"])
    func paridade(_ nome: String) throws {
        guard case .objeto(let raiz) = try LeitorJSON.ler(Referencias.texto("espacial-atmos/casos.json")),
              case .objeto(let casos)? = raiz["casos"], case .objeto(let caso)? = casos[nome] else {
            Issue.record("casos.json sem o caso \(nome)")
            return
        }
        // as fronteiras: dadas, ou pela grade do motor
        let esperadas = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/fronteiras.npy")).comoInt64().map(Int.init)
        let fronteiras: [Int]
        if case .objeto(let grade)? = caso["grade"] {
            fronteiras = ContratoEspacial.fronteiras(bpm: try #require(grade["bpm"]?.comoDoublePython),
                                                     totalCompassos: Int(try #require(grade["compassos"]?.comoDoublePython)))
        } else {
            guard case .lista(let itens)? = caso["fronteiras"] else { Issue.record("sem fronteiras"); return }
            fronteiras = itens.compactMap { $0.comoDoublePython.map(Int.init) }
        }
        #expect(fronteiras == esperadas)

        // os buses
        guard case .objeto(let receitas)? = caso["buses"] else { Issue.record("sem buses"); return }
        var buses: [String: AudioNativo] = [:]
        for (bus, receita) in receitas.pares {
            guard case .objeto(let r) = receita, let n = r["n"]?.comoDoublePython.map(Int.init), case .lista(let canais)? = r["canais"] else {
                Issue.record("receita de \(bus) inválida")
                return
            }
            let sinais = try canais.map { c -> [Float] in
                guard case .lista(let componentes) = c else { throw ErroDeModelo("canal sem lista") }
                return try ReceitaDeSinal.canal(componentes, n)
            }
            buses[bus] = try AudioNativo.construir(canais: sinais.count, amostras: n, taxa: 44_100) { c, b in
                for i in 0..<n { b[i] = sinais[c][i] }
            }
        }
        // as seções
        guard case .lista(let itens)? = caso["secoes"] else { Issue.record("sem seções"); return }
        let secoes = try itens.map { item -> SecaoDasFeatures in
            guard case .lista(let s) = item, s.count == 3, case .texto(let papel) = s[1], case .lista(let e) = s[2],
                  let batidas = s[0].comoDoublePython.map(Int.init), let p = PapelEspacial.allCases.first(where: { $0.nome == papel }) else {
                throw ErroDeModelo("seção inválida")
            }
            let v = e.compactMap(\.comoDoublePython)
            return SecaoDasFeatures(batidas: batidas, papel: p, espacial: EspacialResolvido(abertura: v[0], movimento: v[1], altura: v[2]))
        }
        let entrada = try ExtratorDeFeaturesEspaciais.extrair(buses: buses, fronteiras: fronteiras, secoes: secoes,
                                                              kitDenso: caso["kit_denso"] == .booleano(true))

        let slots = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/entrada_slots.npy"))
        #expect(slots.forma == [9, entrada.batidas, 24])
        let python = slots.comoFloat()
        var maior = 0.0, onde = ""
        for (k, (a, b)) in zip(entrada.slots, python).enumerated() where Double(abs(a - b)) > maior {
            maior = Double(abs(a - b))
            onde = "slot \(k / (24 * entrada.batidas)), batida \((k / 24) % entrada.batidas), feature \(k % 24)"
        }
        print("ESPACIAL: paridade de \(nome): maior diferença \(maior) (\(onde))")
        #expect(maior < 1e-4, "\(onde)")
        #expect(entrada.condicao == (try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/condicao.npy")).comoFloat()))
        let energia = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/energia_db.npy")).comoDouble()
        #expect(zip(entrada.energiaDB.flatMap { $0 }, energia).allSatisfy { abs($0 - $1) < 1e-6 })

        // o palco determinístico e a guarda de tools/treino-espacial/fallback.py, para o treino comparar o modelo ao fallback com a régua do app
        let saida = try DiretorEspacialFallback().dirigir(entrada)
        let palco = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/fallback_saida.npy"))
        #expect(palco.forma == [6, entrada.batidas, 5])
        let diferencaDoPalco = zip(saida.valores, palco.comoFloat()).map { Double(abs($0 - $1)) }.max() ?? .infinity
        #expect(diferencaDoPalco < 1e-6)
        func comparar(_ objetos: [[PosicaoNoPalco]], _ arquivo: String, _ tolerancia: Double) throws -> Double {
            let npy = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/\(arquivo)"))
            #expect(npy.forma == [12, entrada.batidas, 4])
            let v = npy.comoDouble()
            var maior = 0.0
            for (o, trajetoria) in objetos.enumerated() {
                for (t, p) in trajetoria.enumerated() {
                    let k = (o * entrada.batidas + t) * 4
                    maior = max(maior, abs(p.x - v[k]), abs(p.y - v[k + 1]), abs(p.z - v[k + 2]), abs(p.tamanho - v[k + 3]))
                }
            }
            #expect(maior < tolerancia, "\(arquivo)")
            return maior
        }
        let guardados = try comparar(GuardaFisicaEspacial.aplicar(saida.objetos, entrada: entrada).objetos, "objetos_guardados.npy", 1e-6)
        // a trajetória que provoca a guarda (fora do palco, no cone da voz, saltos grandes): a mesma conta, a menos do arredondamento
        let bruta = try ArrayNPY(url: Referencias.versionada("espacial-atmos/\(nome)/provocacao.npy")).comoDouble()
        let provocacao = (0..<12).map { o in
            (0..<entrada.batidas).map { t in
                let k = (o * entrada.batidas + t) * 4
                return PosicaoNoPalco(x: bruta[k], y: bruta[k + 1], z: bruta[k + 2], tamanho: bruta[k + 3])
            }
        }
        let (provocada, relatorio) = GuardaFisicaEspacial.aplicar(provocacao, entrada: entrada)
        let diferencaDaProvocacao = try comparar(provocada, "provocacao_guardada.npy", 1e-12)
        #expect(relatorio.empurroesDaVoz > 0 && relatorio.passosEncurtados > 0)
        print("ESPACIAL: \(nome): palco a \(diferencaDoPalco), guarda a \(guardados), provocação a \(diferencaDaProvocacao) "
              + "(\(relatorio.empurroesDaVoz) empurrões, \(relatorio.passosEncurtados) passos encurtados)")
    }
}
