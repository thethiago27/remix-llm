import Foundation
import RemixMotor
import Testing

// Valores esperados: NumPy 2.4.6, como padrões de bits de Double (os float32 viajam alargados para Double, sem perda).
// Entradas só com aritmética exata, para serem reproduzíveis aqui sem libm:
//   a(n) = (i % 17) * 0.1            em float32 e em float64
//   g(n) = ((i * 37) % 101) * 0.01   em float32 e em float64
private func a32(_ n: Int) -> [Double] { (0..<n).map { Double(Float($0 % 17) * Float(0.1)) } }
private func a64(_ n: Int) -> [Double] { (0..<n).map { Double($0 % 17) * 0.1 } }
private func g32(_ n: Int) -> [Double] { (0..<n).map { Double(Float(($0 * 37) % 101) * Float(0.01)) } }
private func g64(_ n: Int) -> [Double] { (0..<n).map { Double(($0 * 37) % 101) * 0.01 } }

private func soma(_ tipo: String, _ x: [Double], _ primitiva: String = "np_soma") throws -> UInt64 {
    valor(try diagnosticar(primitiva, #"{"tipo": "\#(tipo)", "valores": \#(listaJSON(x))}"#)).bitPattern
}

@Suite("Base numérica (porta do NumPy)")
struct ComumTests {
    @Test("soma pareada: float32 e float64 batem bit a bit com o np.sum")
    func somaPareada() throws {
        let esperado32: [(Int, UInt64)] = [(7, 0x4000CCCCC0000000), (100, 0x4053A00000000000), (129, 0x4058ECCCE0000000),
                                           (1000, 0x4088EF3340000000), (5000, 0x40AF3D0000000000)]
        for (n, bits) in esperado32 { #expect(try soma("f32", a32(n)) == bits, "float32, n = \(n)") }
        let esperado64: [(Int, UInt64)] = [(7, 0x4000CCCCCCCCCCCD), (100, 0x4053A00000000000), (129, 0x4058ECCCCCCCCCCD),
                                           (1000, 0x4088EF3333333334), (5000, 0x40AF3D0000000001)]
        for (n, bits) in esperado64 { #expect(try soma("f64", a64(n)) == bits, "float64, n = \(n)") }
    }

    @Test("a soma ingênua em float32 difere da pareada, e o motor segue a pareada")
    func ingenuaDifere() throws {
        for (n, ingenua) in [(100, UInt64(0x40539FFFE0000000)), (129, 0x4058ECCCA0000000), (1000, 0x4088EF3280000000), (5000, 0x40AF3D05E0000000)] {
            var acumulado: Float = 0
            for x in a32(n) { acumulado += Float(x) }
            #expect(Double(acumulado).bitPattern == ingenua, "a ingênua do NumPy-referência, n = \(n)")
            #expect(try soma("f32", a32(n)) != ingenua, "o motor não pode ser ingênuo, n = \(n)")
        }
    }

    @Test("média: float32 e float64")
    func media() throws {
        #expect(try soma("f32", a32(100), "np_media") == 0x3FE91EB860000000)
        #expect(try soma("f64", a64(100), "np_media") == 0x3FE91EB851EB851F)
        #expect(try soma("f32", a32(5000), "np_media") == 0x3FE9972480000000)
        #expect(try soma("f64", a64(5000), "np_media") == 0x3FE9972474538EF4)
    }

    @Test("mediana: n ímpar pega o do meio, n par faz (a + b) / 2 no tipo do vetor")
    func mediana() throws {
        #expect(try soma("f32", g32(9), "np_mediana") == 0x3FDE147AE0000000)
        #expect(try soma("f64", g64(9), "np_mediana") == 0x3FDE147AE147AE15)
        #expect(try soma("f32", g32(10), "np_mediana") == 0x3FDAE147C0000000)
        #expect(try soma("f64", g64(10), "np_mediana") == 0x3FDAE147AE147AE2)
        #expect(try soma("f32", g32(50), "np_mediana") == 0x3FDFAE1480000000)
    }

    @Test("percentil linear, com a interpolação em float32 do NumPy 2.4 (q escalar)")
    func percentil() throws {
        func pct(_ tipo: String, _ x: [Double], _ q: Double) throws -> UInt64 {
            valor(try diagnosticar("np_percentil", #"{"tipo": "\#(tipo)", "valores": \#(listaJSON(x)), "q": \#(q)}"#)).bitPattern
        }
        let casos32: [(Double, UInt64)] = [(0, 0), (33.3, 0x3FD5BA8820000000), (50, 0x3FDFAE1480000000), (90, 0x3FECE56040000000),
                                           (95, 0x3FEE6E9780000000), (99, 0x3FEF8793E0000000), (100, 0x3FF0000000000000)]
        for (q, bits) in casos32 { #expect(try pct("f32", g32(50), q) == bits, "float32, q = \(q)") }
        let casos64: [(Double, UInt64)] = [(33.3, 0x3FD5BA8826AA8EB3), (90, 0x3FECE5604189374C), (95, 0x3FEE6E978D4FDF3B), (99, 0x3FEF8793DD97F62B)]
        for (q, bits) in casos64 { #expect(try pct("f64", g64(50), q) == bits, "float64, q = \(q)") }
        #expect(try pct("f32", g32(10), 33.3) == 0x3FD32E48E0000000)
        #expect(try pct("f32", g32(9), 99) == 0x3FEDD2F1A0000000)
        #expect(try pct("f64", g64(9), 95) == 0x3FECCCCCCCCCCCCD)
    }

    @Test("linspace como o np.linspace, inclusive passo zero, n = 1 e endpoint falso")
    func linspace() throws {
        func ls(_ a: Double, _ b: Double, _ n: Int, _ ep: Bool = true) throws -> [UInt64] {
            valores(try diagnosticar("np_linspace", #"{"inicio": \#(a), "fim": \#(b), "n": \#(n), "endpoint": \#(ep)}"#)).map(\.bitPattern)
        }
        #expect(try ls(0, 1, 7) == [0x0, 0x3FC5555555555555, 0x3FD5555555555555, 0x3FE0000000000000, 0x3FE5555555555555, 0x3FEAAAAAAAAAAAAA, 0x3FF0000000000000])
        #expect(try ls(0.1, 0.7, 5) == [0x3FB999999999999A, 0x3FD0000000000000, 0x3FD999999999999A, 0x3FE1999999999999, 0x3FE6666666666666])
        #expect(try ls(-1, 1, 3, false) == [0xBFF0000000000000, 0xBFD5555555555556, 0x3FD5555555555554])
        #expect(try ls(2, 2, 4) == Array(repeating: 0x4000000000000000, count: 4))
        #expect(try ls(0, 1, 1) == [0x0])
        #expect(try ls(5, -5, 6) == [0x4014000000000000, 0x4008000000000000, 0x3FF0000000000000, 0xBFF0000000000000, 0xC008000000000000, 0xC014000000000000])
    }

    @Test("round é meio-para-par e int() trunca em direção ao zero")
    func arredondamento() throws {
        let meios = [0.5, 1.5, 2.5, 3.5, -0.5, -1.5, -2.5, 2.4999999999999996, 0.5000000000000001, 1e15 + 0.5]
        let arredondados = valores(try diagnosticar("np_arredondar", #"{"valores": \#(listaJSON(meios))}"#))
        #expect(arredondados == [0, 2, 2, 4, -0.0, -2, -2, 2, 1, 1e15])
        #expect(arredondados[4].sign == .minus)
        let truncados = valores(try diagnosticar("np_truncar", #"{"valores": [2.9, -2.9, 0.999999, -0.999999, 7.0]}"#))
        #expect(truncados == [2, -2, 0, 0, 7])
    }
}

@Suite("Pool de threads e progresso")
struct PoolTests {
    @Test("a soma na ordem dos índices não depende do número de threads", arguments: [1, 2, 3, 4, 8, 16])
    func somaIndependenteDasThreads(threads: Int) throws {
        let r = try diagnosticar("pool_executar", #"{"threads": \#(threads), "tarefas": 1000}"#)
        #expect(Int64(inteiro(r["soma"])) == (0..<1000).reduce(Int64(0)) { $0 + Int64($1 * $1 + 1) })
        #expect(r["excecao"] == nil)
    }

    @Test("quando várias tarefas falham, vale a exceção da de menor índice")
    func excecaoDeterministica() throws {
        for threads in [1, 4, 8] {
            let r = try diagnosticar("pool_executar", #"{"threads": \#(threads), "tarefas": 500, "falhas": [400, 120, 300]}"#)
            #expect(r["excecao"] as? String == "falha na tarefa 120", "threads = \(threads)")
        }
    }

    @Test("chamadas concorrentes a executar no mesmo pool: cada chamada soma o seu lote, sem corromper o lote da outra")
    func chamadasConcorrentes() throws {
        let esperado = Double((0..<200).reduce(Int64(0)) { $0 + Int64($1 * $1 + 1) })
        for _ in 0..<20 {
            let r = try diagnosticar("pool_executar", #"{"threads": 4, "tarefas": 200, "chamadas": 4}"#)
            #expect(valores(r, "somas") == [Double](repeating: esperado, count: 4), "\(r)")
            #expect(r["excecao"] == nil)
        }
        // com falha em todas: cada chamada relança a sua exceção de menor índice, sem travar nem misturar lotes
        let r = try diagnosticar("pool_executar", #"{"threads": 4, "tarefas": 100, "falhas": [30, 10], "chamadas": 3}"#)
        #expect(r["excecao"] as? String == "falha na tarefa 10")
        #expect(valores(r, "somas").count == 3)
    }

    @Test("executar de dentro de uma tarefa do próprio pool não trava: cada lote aninhado sai inteiro, também com chamadores concorrentes")
    func chamadasAninhadas() throws {
        let esperado = Double((0..<64).reduce(Int64(0)) { $0 + Int64($1 * $1 + 1) })
        for threads in [1, 2, 4, 8] {
            let r = try diagnosticar("pool_executar", #"{"threads": \#(threads), "tarefas": 64, "aninhar": true}"#)
            #expect(Int64(inteiro(r["soma"])) == Int64(esperado), "threads = \(threads): \(r)")
            #expect(r["excecao"] == nil, "threads = \(threads)")
        }
        let r = try diagnosticar("pool_executar", #"{"threads": 4, "tarefas": 64, "aninhar": true, "chamadas": 3}"#)
        #expect(valores(r, "somas") == [Double](repeating: esperado, count: 3), "\(r)")
        #expect(r["excecao"] == nil)
    }

    @Test("o pool serve lotes seguidos sem estado vazado entre eles")
    func lotesSeguidos() throws {
        for _ in 0..<50 {
            let r = try diagnosticar("pool_executar", #"{"threads": 6, "tarefas": 37}"#)
            #expect(Int64(inteiro(r["soma"])) == (0..<37).reduce(Int64(0)) { $0 + Int64($1 * $1 + 1) })
        }
    }
}
