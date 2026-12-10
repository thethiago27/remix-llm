import Accelerate
import Foundation

// Tarefa 47.8 (design de 09/12/2026, Frente C2): a entrada do modelo de beat e downbeat, o log-mel do `LogMelSpect` do Beat This!: o áudio
// mono a 22.050 Hz, STFT de 1024 pontos com janela de Hann periódica e hop de 441 (50 quadros por segundo), centrada com reflexão nas
// bordas, a magnitude dividida pela raiz do tamanho do quadro, 128 bandas mel (escala slaney, sem normalização da área) de 30 a 11.000 Hz e
// log1p(1000 x). É o `torchaudio.transforms.MelSpectrogram` com esses parâmetros; o teste confere contra ele (Tests/Referencias/grade-neural).

public enum LogMelDoBeatThis {
    public static let taxa = 22_050
    public static let nFFT = 1024
    public static let hop = 441
    public static let bandas = 128
    static let fMin = 30.0
    static let fMax = 11_000.0
    static let caixas = nFFT / 2 + 1

    static let janela: [Float] = (0..<nFFT).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(nFFT))) }

    // a escala mel slaney do torchaudio: linear até 1 kHz (200/3 Hz por mel), logarítmica depois
    static func mel(_ hz: Double) -> Double {
        let porMel = 200.0 / 3
        if hz < 1000 { return hz / porMel }
        return 1000 / porMel + log(hz / 1000) / (log(6.4) / 27)
    }

    static func hz(_ mel: Double) -> Double {
        let porMel = 200.0 / 3
        let minimo = 1000 / porMel
        if mel < minimo { return mel * porMel }
        return 1000 * exp(log(6.4) / 27 * (mel - minimo))
    }

    /// O banco de filtros triangulares, [banda][caixa], como o `melscale_fbanks` do torchaudio (norm nenhuma).
    static let filtros: [[Float]] = {
        let frequencias = (0..<caixas).map { Double(taxa / 2) * Double($0) / Double(caixas - 1) }
        let (mMin, mMax) = (mel(fMin), mel(fMax))
        let pontos = (0..<(bandas + 2)).map { hz(mMin + (mMax - mMin) * Double($0) / Double(bandas + 1)) }
        return (0..<bandas).map { b in
            frequencias.map { f in
                let desce = (pontos[b + 2] - f) / (pontos[b + 2] - pontos[b + 1])
                let sobe = (f - pontos[b]) / (pontos[b + 1] - pontos[b])
                return Float(max(0, min(sobe, desce)))
            }
        }
    }()

    /// O número de quadros de um sinal de `amostras` amostras: 1 + amostras / hop (a STFT centrada).
    public static func quadros(amostras: Int) -> Int { 1 + amostras / hop }

    /// O log-mel de um sinal mono a 22.050 Hz: `quadros` linhas de 128 bandas, em ordem (linha a linha). Um sinal com menos de 513 amostras
    /// não tem a reflexão da STFT centrada e sai vazio.
    public static func calcular(_ sinal: [Float]) -> [Float] {
        let borda = nFFT / 2
        guard sinal.count > borda else { return [] }
        // a reflexão do torch: [a b c d] com 2 vira [c b a b c d c b]
        var estendido = [Float](repeating: 0, count: sinal.count + 2 * borda)
        for j in 0..<borda { estendido[j] = sinal[borda - j] }
        estendido.replaceSubrange(borda..<(borda + sinal.count), with: sinal)
        for j in 0..<borda { estendido[borda + sinal.count + j] = sinal[sinal.count - 2 - j] }

        guard let dft = try? vDSP.DiscreteFourierTransform(previous: nil, count: nFFT, direction: .forward, transformType: .complexComplex,
                                                           ofType: Float.self) else { return [] }
        let n = quadros(amostras: sinal.count)
        let escala = 1 / Float(nFFT).squareRoot()
        let zeros = [Float](repeating: 0, count: nFFT)
        var saida = [Float](repeating: 0, count: n * bandas)
        var trecho = [Float](repeating: 0, count: nFFT)
        var magnitude = [Float](repeating: 0, count: caixas)
        for q in 0..<n {
            let inicio = q * hop
            estendido.withUnsafeBufferPointer { e in
                vDSP.multiply(UnsafeBufferPointer(rebasing: e[inicio..<(inicio + nFFT)]), janela, result: &trecho)
            }
            let (re, im) = dft.transform(real: trecho, imaginary: zeros)
            for k in 0..<caixas { magnitude[k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() * escala }
            for b in 0..<bandas {
                let energia = vDSP.dot(filtros[b], magnitude)
                saida[q * bandas + b] = log1p(1000 * energia)
            }
        }
        return saida
    }
}
