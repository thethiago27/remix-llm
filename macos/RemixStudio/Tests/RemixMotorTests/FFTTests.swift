import Foundation
import Testing

// Tarefa 6.1: FFT real e complexa contra a DFT por definição, e a ida e volta.

private func dftDireta(_ re: [Double], _ im: [Double]) -> ([Double], [Double]) {
    let n = re.count
    var saidaRe = [Double](repeating: 0, count: n), saidaIm = saidaRe
    for k in 0..<n {
        for j in 0..<n {
            let ang = -2 * Double.pi * Double(k * j % n) / Double(n)
            saidaRe[k] += re[j] * cos(ang) - im[j] * sin(ang)
            saidaIm[k] += re[j] * sin(ang) + im[j] * cos(ang)
        }
    }
    return (saidaRe, saidaIm)
}

@Suite("FFT, janelas e STFT")
struct FFTTests {
    @Test("FFT real direta e inversa: bate com a DFT por definição e a ida e volta devolve o sinal")
    func fftReal() throws {
        for n in [8, 16, 64, 256] {
            let x = (0..<n).map { Double(Float(sin(Double($0) * 0.7) + 0.3 * cos(Double($0 * $0) * 0.01))) }
            let r = try diagnosticar("fft_real", #"{"x": \#(listaJSON(x))}"#)
            let (re, im) = (valores(r, "re"), valores(r, "im"))
            #expect(re.count == n / 2 + 1)
            let (dre, dim) = dftDireta(x, [Double](repeating: 0, count: n))
            for k in 0...(n / 2) {
                #expect(abs(re[k] - dre[k]) <= 1e-4 && abs(im[k] - dim[k]) <= 1e-4, "n = \(n), bin \(k): (\(re[k]), \(im[k])) contra (\(dre[k]), \(dim[k]))")
            }
            #expect(im[0] == 0 && im[n / 2] == 0, "DC e Nyquist são reais")
            let volta = valores(try diagnosticar("fft_real", #"{"inversa": true, "re": \#(listaJSON(re)), "im": \#(listaJSON(im))}"#), "x")
            for (a, b) in zip(volta, x) { #expect(abs(a - b) <= 1e-5, "ida e volta, n = \(n)") }
        }
    }

    @Test("FFT complexa direta e inversa: bate com a DFT por definição e a ida e volta devolve o sinal")
    func fftComplexa() throws {
        for n in [8, 32, 128] {
            let re = (0..<n).map { Double(Float(sin(Double($0) * 0.3))) }, im = (0..<n).map { Double(Float(cos(Double($0) * 0.11) * 0.5)) }
            let r = try diagnosticar("fft_complexa", #"{"re": \#(listaJSON(re)), "im": \#(listaJSON(im))}"#)
            let (dre, dim) = dftDireta(re, im)
            for (a, b) in zip(valores(r, "re"), dre) { #expect(abs(a - b) <= 1e-4, "n = \(n)") }
            for (a, b) in zip(valores(r, "im"), dim) { #expect(abs(a - b) <= 1e-4, "n = \(n)") }
            let volta = try diagnosticar("fft_complexa", #"{"inversa": true, "re": \#(listaJSON(valores(r, "re"))), "im": \#(listaJSON(valores(r, "im")))}"#)
            for (a, b) in zip(valores(volta, "re"), re) { #expect(abs(a - b) <= 1e-5) }
            for (a, b) in zip(valores(volta, "im"), im) { #expect(abs(a - b) <= 1e-5) }
        }
    }
}
