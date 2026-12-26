import Accelerate
import Foundation

/// Onde as duas estimativas da voz de uma faixa, a do HTDemucs e a do Mel-Band RoFormer, mais discordam (plano da separação vocal, tarefa A2). A
/// diferença não diz qual das duas errou: o trecho é só candidato à segunda passagem, e a coincidência com vazamento de verdade se mede à parte.
public enum SelecaoDeTrechosVocais {
    /// Abaixo de -60 dBFS de RMS nas duas estimativas, o trecho é silêncio: a razão entre dois ruídos seria alta e o ouvido não ouviria a troca.
    static let potenciaDoSilencio = 1e-6

    /// Os intervalos de `tamanho` amostras em que há desacordo, do maior para o menor; empate fica na ordem da música. A medida é o erro quadrático
    /// entre as vozes dividido pela soma das energias delas, nos dois canais. O fim da música forma um intervalo mais curto. As duas vozes são da
    /// mesma decodificação, estéreo a 44.100 Hz.
    public static func ordenar(demucs: AudioNativo, roformer: AudioNativo, tamanho: Int) throws -> [Range<Int>] {
        guard tamanho > 0, demucs.canais == 2, roformer.canais == 2, demucs.taxa == SeparacaoEmBlocos.taxa, roformer.taxa == SeparacaoEmBlocos.taxa,
              demucs.amostras == roformer.amostras
        else { throw ErroDaSeparacaoCoreML.modelo("as duas estimativas da voz precisam ser estéreo a 44.100 Hz e ter o mesmo tamanho") }
        let n = demucs.amostras
        var medidas = [(trecho: Range<Int>, erro: Double, energia: Double)]()
        for inicio in stride(from: 0, to: n, by: tamanho) { medidas.append((inicio..<min(inicio + tamanho, n), 0, 0)) }
        for canal in 0..<2 {
            try demucs.comCanal(canal) { a in
                try roformer.comCanal(canal) { b in
                    guard MotorDeBlocos.finitos(a), MotorDeBlocos.finitos(b) else {
                        throw ErroDaSeparacaoCoreML.modelo("uma estimativa da voz tem valores inválidos (NaN ou infinito)")
                    }
                    for i in medidas.indices {
                        let trecho = medidas[i].trecho
                        let x = UnsafeBufferPointer(rebasing: a[trecho]), y = UnsafeBufferPointer(rebasing: b[trecho])
                        var erro: Float = 0
                        vDSP_distancesq(x.baseAddress!, 1, y.baseAddress!, 1, &erro, vDSP_Length(trecho.count))
                        medidas[i].erro += Double(erro)
                        medidas[i].energia += Double(vDSP.sumOfSquares(x)) + Double(vDSP.sumOfSquares(y))
                    }
                }
            }
        }
        return medidas.enumerated()
            .filter { $0.element.erro > 0 && $0.element.energia > potenciaDoSilencio * Double(4 * $0.element.trecho.count) }
            .map { (ordem: $0.offset, trecho: $0.element.trecho, desacordo: $0.element.erro / $0.element.energia) }
            .sorted { ($1.desacordo, $0.ordem) < ($0.desacordo, $1.ordem) }
            .map(\.trecho)
    }

    /// Os primeiros de `ordenados` até cobrir `fracao` da música, sem passar dela.
    static func cobrir(_ ordenados: [Range<Int>], fracao: Double, amostras: Int) -> [Range<Int>] {
        var sobra = Int((min(max(fracao, 0), 1) * Double(amostras)).rounded())
        return Array(ordenados.prefix { trecho in
            sobra -= trecho.count
            return sobra >= 0
        })
    }
}
