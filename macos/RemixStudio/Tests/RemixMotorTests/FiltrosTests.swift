import Foundation
import PropertyBased
import Testing

// Tarefa 6.2 e Property 16 (filtros): as rotinas pequenas do SciPy 1.17.1 / NumPy 2.4.6, com valores calculados à mão (em bits).

@Suite("Filtros do SciPy")
struct FiltrosTests {
    @Test("sosfilt_zi e a entrada curta demais do sosfiltfilt")
    func zi() throws {
        let r = try diagnosticar("scipy_sosfilt_zi", #"{"sos": [[0.2, 0.4, 0.2, 1.0, -0.5, 0.25]]}"#)
        let zi = (r["zi"] as! [[Any]])[0].map(numero)
        // lfilter_zi: zi = (I - companion(a).T)^-1 (b[1:] - a[1:] b[0]), calculado à mão: det = 1 + a1 + a2 = 0,75
        #expect(abs(zi[0] - ((0.4 + 0.5 * 0.2) + (0.2 - 0.25 * 0.2)) / 0.75) < 1e-15)
        #expect(abs(zi[1] - ((0.5) * (0.2 - 0.25 * 0.2) - 0.25 * (0.4 + 0.5 * 0.2)) / 0.75) < 1e-12)
        var erro: OpaquePointer?
        let status = rm_diagnostico_para_teste("scipy_sosfiltfilt", #"{"sos": [[0.2, 0.4, 0.2, 1.0, -0.5, 0.25]], "x": [1, 2, 3]}"#, &erro)
        #expect(status == 2)  // RM_ERRO_ENTRADA
        #expect(consumir(erro).contains("padlen"))
    }

    private static let x40: [Double] = [-0.5, 0.41900000000000004, 0.33799999999999997, 0.257, 0.17600000000000005, 0.09499999999999997, 0.014000000000000012,
        -0.067, -0.14800000000000002, -0.22899999999999998, -0.31, -0.391, -0.472, 0.44699999999999995, 0.366, 0.28500000000000003, 0.20399999999999996,
        0.123, 0.04200000000000004, -0.03899999999999998, -0.12, -0.201, -0.28200000000000003, -0.363, -0.444, 0.475, 0.394, 0.31299999999999994,
        0.23199999999999998, 0.15100000000000002, 0.06999999999999995, -0.01100000000000001, -0.09200000000000003, -0.173, -0.254, -0.33499999999999996,
        -0.416, -0.497, 0.42200000000000004, 0.34099999999999997]

    @Test("lfilter de ordem 3, com a0 diferente de 1 e com estado inicial, como o SciPy")
    func lfilter() throws {
        let b = [0.2, 0.3, -0.1, 0.05], a = [1.0, -0.5, 0.25, -0.1]
        let y = valores(try diagnosticar("scipy_lfilter", #"{"b": \#(listaJSON(b)), "a": \#(listaJSON(a)), "x": \#(listaJSON(Self.x40))}"#), "y")
        let inicio: [UInt64] = [0xBFB999999999999A, 0xBFBDBF487FCB923A, 0x3FCAE7D566CF41F2, 0x3FCAE2EB1C432CA4, 0x3FC1F583A53B8E4C, 0x3FBA0663C74FB54B]
        let fim: [UInt64] = [0xBFD25FAA0C33262A, 0xBFC251F437DF8094, 0x3FC9B4052AE3D0BB]
        for (obtido, bits) in zip(y.prefix(6) + y.suffix(3), inicio + fim) {
            #expect(abs(obtido - Double(bitPattern: bits)) <= 1e-15 * max(1, abs(obtido)), "\(obtido)")
        }
        let ziBits: [UInt64] = [0xBFCF81F81F81F820, 0x3FB3B13B13B13B14, 0xBFAE85E85E85E85F]
        let zi = ziBits.map { Double(bitPattern: $0) }
        let r = try diagnosticar("scipy_lfilter", #"{"b": \#(listaJSON(b)), "a": \#(listaJSON(a)), "x": \#(listaJSON(Self.x40)), "zi": \#(listaJSON(zi))}"#)
        let zf = valores(r, "zf")
        let zfBits: [UInt64] = [0x3FC244D675F71A8D, 0xBFB3D7F809114D0F, 0x3FA302C921F31797]
        for (obtido, bits) in zip(zf, zfBits) {
            #expect(abs(obtido - Double(bitPattern: bits)) <= 1e-14, "estado final \(obtido)")
        }
        let y2 = valores(try diagnosticar("scipy_lfilter", #"{"b": [2.0, 1.0], "a": [2.0, -1.0], "x": \#(listaJSON(Self.x40))}"#), "y")
        let y2Bits: [UInt64] = [0xBFE0000000000000, 0xBFB4BC6A7EF9DB20, 0x3FE0395810624DD3, 0x3FE5BE76C8B43958, 0x3FE49DB22D0E5604]
        for (obtido, bits) in zip(y2.prefix(5), y2Bits) {
            #expect(abs(obtido - Double(bitPattern: bits)) <= 1e-15, "a0 = 2: \(obtido)")
        }
    }

    @Test("filtro de mediana com mode=reflect, para janelas ímpares e pares")
    func mediana() throws {
        func mediana(_ w: Int) throws -> [Double] { valores(try diagnosticar("scipy_mediana_reflect", #"{"x": \#(listaJSON(Self.x40)), "tamanho": \#(w)}"#), "y") }
        let esperado: [Int: ([UInt64], [UInt64])] = [
            3: ([0xBFE0000000000000, 0x3FD5A1CAC083126E, 0x3FD5A1CAC083126E, 0x3FD072B020C49BA6, 0x3FC6872B020C49BC, 0x3FB851EB851EB850],
                [0xBFDA9FBE76C8B439, 0xBFDA9FBE76C8B439, 0x3FD5D2F1A9FBE76C, 0x3FD5D2F1A9FBE76C]),
            5: ([0x3FD5A1CAC083126E, 0x3FD072B020C49BA6, 0x3FD072B020C49BA6, 0x3FD072B020C49BA6, 0x3FC6872B020C49BC, 0x3FB851EB851EB850],
                [0xBFD570A3D70A3D70, 0xBFD570A3D70A3D70, 0x3FD5D2F1A9FBE76C, 0x3FD5D2F1A9FBE76C]),
            4: ([0x3FDAD0E560418938, 0x3FD5A1CAC083126E, 0x3FD5A1CAC083126E, 0x3FD5A1CAC083126E, 0x3FD072B020C49BA6, 0x3FC6872B020C49BC],
                [0xBFD570A3D70A3D70, 0xBFD570A3D70A3D70, 0x3FD5D2F1A9FBE76C, 0x3FD5D2F1A9FBE76C]),
        ]
        for (w, (inicio, fim)) in esperado {
            let y = try mediana(w)
            #expect(y.prefix(6).map(\.bitPattern) == inicio, "janela \(w), início")
            #expect(y.suffix(4).map(\.bitPattern) == fim, "janela \(w), fim")
        }
    }

    @Test("find_peaks: máximos locais com platôs, pelo ponto médio")
    func picos() throws {
        let casos: [([Double], [Int])] = [([0, 1, 0, 2, 2, 0], [1, 3]), ([0, 1, 1, 1, 0, 3, 0], [2, 5]), ([1, 2, 3], []),
                                          ([0, 3, 1, 1, 5, 0, 5, 5, 5, 1], [1, 4, 7]), ([0, 1, 0, 1, 0, 1, 0], [1, 3, 5])]
        for (x, esperado) in casos {
            let r = try diagnosticar("scipy_find_peaks", #"{"x": \#(listaJSON(x))}"#)
            #expect((r["picos"] as! [Any]).map(inteiro) == esperado, "\(x)")
        }
    }

    @Test("np.convolve: full, same e valid, com o vetor curto em qualquer posição")
    func convolucao() throws {
        func conv(_ a: [Double], _ v: [Double], _ modo: String) throws -> [Double] {
            valores(try diagnosticar("np_convolve", #"{"a": \#(listaJSON(a)), "v": \#(listaJSON(v)), "modo": "\#(modo)"}"#), "y")
        }
        let a = [1.0, 2, 3, 4, 5], v = [0.5, 1, 0.5], v4 = [1.0, 1, 1, 1]
        #expect(try conv(a, v, "full") == [0.5, 2, 4, 6, 8, 7, 2.5])
        #expect(try conv(a, v, "same") == [2, 4, 6, 8, 7])
        #expect(try conv(a, v, "valid") == [4, 6, 8])
        #expect(try conv(a, v4, "full") == [1, 3, 6, 10, 14, 12, 9, 5])
        #expect(try conv(a, v4, "same") == [3, 6, 10, 14, 12])
        #expect(try conv(a, v4, "valid") == [10, 14])
        #expect(try conv(v, a, "same") == [2, 4, 6, 8, 7])
    }
}

