import Foundation
import Testing

// Tarefa 6.1: FFT real e complexa, janelas, STFT e ISTFT contra librosa 0.11.0 / NumPy 2.4.6 (stft/*.npy e stft/janelas.json, grupo "stft").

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

private func erroPorQuadro(_ obtido: [Double], _ obtidoIm: [Double], _ ref: [Double], _ refIm: [Double], frequencias: Int, quadros: Int) -> Double {
    var pior = 0.0
    for t in 0..<quadros {
        var d2 = 0.0, r2 = 0.0
        for f in 0..<frequencias {
            let i = f * quadros + t
            d2 += (obtido[i] - ref[i]) * (obtido[i] - ref[i]) + (obtidoIm[i] - refIm[i]) * (obtidoIm[i] - refIm[i])
            r2 += ref[i] * ref[i] + refIm[i] * refIm[i]
        }
        pior = max(pior, r2 > 1e-20 ? (d2 / r2).squareRoot() : d2.squareRoot())  // quadro de silêncio: erro absoluto
    }
    return pior
}

@Suite("FFT, janelas e STFT")
struct FFTTests {
    @Test("np.hanning e a Hann periódica batem com NumPy e SciPy (erro relativo até 1e-14)")
    func janelas() throws {
        let ref = try lerJSONExato(Referencias.versionada("stft/janelas.json")) as! [String: [Any]]
        for m in [1, 2, 3, 5, 64, 512, 1024, 2048] {
            let r = try diagnosticar("janela_hanning", #"{"m": \#(m)}"#)
            let simetrica = valores(r, "simetrica"), periodica = valores(r, "periodica")
            #expect(simetrica.count == m && periodica.count == m)
            for (a, b) in zip(simetrica, ref["hanning_\(m)"]!.map(numero)) { #expect(abs(a - b) <= 1e-14, "hanning \(m)") }
            for (a, b) in zip(periodica, ref["hann_periodica_\(m)"]!.map(numero)) { #expect(abs(a - b) <= 1e-14, "hann periódica \(m)") }
        }
    }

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

    @Test("STFT: o erro relativo por quadro contra o librosa.stft fica dentro da tolerância do manifesto")
    func stftContraOLibrosa() throws {
        let tolerancia = try toleranciaDefinitiva("stft")
        var maior = 0.0
        for nome in ["ruido", "tons_e_impulso"] {
            let y = try ArrayNPY(url: Referencias.versionada("stft/\(nome).npy")).comoDouble()
            for nFFT in [512, 1024, 2048, 4096] {
                let ref = try ArrayNPY(url: Referencias.versionada("stft/\(nome)_stft_\(nFFT).npy"))
                let (frequencias, quadros) = (ref.forma[0], ref.forma[1])
                let r = try diagnosticar("stft", #"{"y": \#(listaJSON(y)), "n_fft": \#(nFFT), "hop": \#(nFFT / 4)}"#)
                #expect(inteiro(r["frequencias"]) == frequencias && inteiro(r["quadros"]) == quadros, "\(nome) \(nFFT): forma")
                let dados = ref.comoDouble()
                let (refRe, refIm) = (stride(from: 0, to: dados.count, by: 2).map { dados[$0] }, stride(from: 1, to: dados.count, by: 2).map { dados[$0] })
                let erro = erroPorQuadro(valores(r, "re"), valores(r, "im"), refRe, refIm, frequencias: frequencias, quadros: quadros)
                maior = max(maior, erro)
                #expect(erro <= tolerancia, "\(nome), n_fft \(nFFT): erro por quadro \(erro)")
            }
        }
        print("erro relativo máximo por quadro da STFT (tarefa 6.1): \(maior)")
    }

    @Test("ISTFT: a do motor, alimentada com a STFT do librosa, devolve o que o librosa.istft devolve; e stft + istft recupera o sinal")
    func istftContraOLibrosa() throws {
        for nome in ["ruido", "tons_e_impulso"] {
            let y = try ArrayNPY(url: Referencias.versionada("stft/\(nome).npy")).comoDouble()
            for nFFT in [512, 2048] {
                let ref = try ArrayNPY(url: Referencias.versionada("stft/\(nome)_stft_\(nFFT).npy"))
                let dados = ref.comoDouble()
                let re = stride(from: 0, to: dados.count, by: 2).map { dados[$0] }, im = stride(from: 1, to: dados.count, by: 2).map { dados[$0] }
                let parametros = #"{"re": \#(listaJSON(re)), "im": \#(listaJSON(im)), "frequencias": \#(ref.forma[0]), "quadros": \#(ref.forma[1]), "n_fft": \#(nFFT), "hop": \#(nFFT / 4), "comprimento": \#(y.count)}"#
                let obtido = valores(try diagnosticar("istft", parametros), "y")
                let esperado = try ArrayNPY(url: Referencias.versionada("stft/\(nome)_istft_\(nFFT).npy")).comoDouble()
                #expect(erroRelativoMaximo(obtido, esperado) <= 1e-5, "\(nome) \(nFFT): \(erroRelativoMaximo(obtido, esperado))")
                // a nossa STFT seguida da nossa ISTFT recupera o sinal
                let s = try diagnosticar("stft", #"{"y": \#(listaJSON(y)), "n_fft": \#(nFFT), "hop": \#(nFFT / 4)}"#)
                let volta = valores(try diagnosticar("istft", #"{"re": \#(listaJSON(valores(s, "re"))), "im": \#(listaJSON(valores(s, "im"))), "frequencias": \#(inteiro(s["frequencias"])), "quadros": \#(inteiro(s["quadros"])), "n_fft": \#(nFFT), "hop": \#(nFFT / 4), "comprimento": \#(y.count)}"#), "y")
                #expect(erroRelativoMaximo(volta, y) <= 1e-5, "ida e volta \(nome) \(nFFT)")
            }
        }
    }
}
