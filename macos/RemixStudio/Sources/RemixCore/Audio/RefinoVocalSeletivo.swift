import Accelerate
import Foundation

/// A segunda passagem do Mel-Band RoFormer só nos trechos escolhidos (plano da separação vocal, tarefa A3). O modelo ouve o mix original com a grade
/// de blocos deslocada em meio avanço, então o que caía na borda de um bloco cai no miolo de outro, e as duas estimativas se misturam. Fora dos
/// trechos, a voz fica bit a bit como estava.
public enum RefinoVocalSeletivo {
    /// A maior subida (e descida) do peso da segunda estimativa: um trecho de 1 s chega a 50% no centro, e num mais longo o meio fica em 50%.
    static let rampaMaxima = 22_050
    static let pesoNoCentro: Float = 0.5

    /// `vocal`: os dois canais em sequência, do tamanho do mix, da primeira passagem. Devolve a voz recomposta no mesmo formato.
    public static func aplicar(mix: AudioNativo, vocal: [Float], trechos: [Range<Int>], modelo: any ModeloDeRefinoVocal) async throws -> [Float] {
        let n = mix.amostras, bloco = modelo.bloco
        guard mix.canais == 2, mix.taxa == RefinoVocalEmBlocos.taxa, vocal.count == 2 * n, bloco > 0 else {
            throw ErroDaSeparacaoCoreML.modelo("o mix e a voz da segunda passagem precisam ser estéreo a 44.100 Hz e ter o mesmo tamanho")
        }
        guard trechos.allSatisfy({ $0.lowerBound >= 0 && $0.upperBound <= n }) else {
            throw ErroDaSeparacaoCoreML.modelo("há um trecho da segunda passagem fora da música")
        }
        guard MotorDeBlocos.finitos(vocal) else { throw ErroDaSeparacaoCoreML.modelo("a voz da primeira passagem tem valores inválidos (NaN ou infinito)") }
        var saida = vocal
        for trecho in unir(trechos) {
            let janela = janelaDeBlocos(trecho, bloco: bloco, amostras: n)
            // zeros antes e depois da música; o que cai neles é descartado ao realinhar
            let pedaco = try AudioNativo.construir(canais: 2, amostras: janela.count, taxa: mix.taxa) { canal, destino in
                mix.comCanal(canal) { copiar($0, janela, destino) }
            }
            var anterior = [Float](repeating: 0, count: 2 * janela.count)
            anterior.withUnsafeMutableBufferPointer { destino in
                vocal.withUnsafeBufferPointer { origem in
                    for canal in 0..<2 {
                        copiar(UnsafeBufferPointer(rebasing: origem[(canal * n)..<((canal + 1) * n)]), janela,
                               UnsafeMutableBufferPointer(rebasing: destino[(canal * janela.count)..<((canal + 1) * janela.count)]))
                    }
                }
            }
            let contrato = MotorDeBlocos.Contrato(bloco: bloco, faixas: 2, faixasUteis: 2, nome: "o modelo de refino vocal", referencia: anterior)
            let diferenca = try await MotorDeBlocos.processar(pedaco, contrato: contrato, simultaneas: 1, progresso: { _ in },
                                                              cancelado: { Task.isCancelled }, prever: { try await modelo.separarVocal(mix: $0) })
            let pesos = curva(trecho.count), deslocamento = trecho.lowerBound - janela.lowerBound
            saida.withUnsafeMutableBufferPointer { destino in
                diferenca.withUnsafeBufferPointer { d in
                    for canal in 0..<2 {
                        let alvo = destino.baseAddress! + canal * n + trecho.lowerBound
                        vDSP_vma(d.baseAddress! + canal * janela.count + deslocamento, 1, pesos, 1, alvo, 1, alvo, 1, vDSP_Length(trecho.count))
                    }
                }
            }
        }
        guard saida.count == vocal.count, MotorDeBlocos.finitos(saida) else {
            throw ErroDaSeparacaoCoreML.modelo("a segunda passagem devolveu valores inválidos (NaN ou infinito)")
        }
        return saida
    }

    /// Os trechos em ordem, com os que se encostam ou se cruzam num só: a emenda entre dois vizinhos não desce a zero no meio.
    static func unir(_ trechos: [Range<Int>]) -> [Range<Int>] {
        trechos.filter { !$0.isEmpty }.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { unidos, trecho in
            if let ultimo = unidos.last, trecho.lowerBound <= ultimo.upperBound {
                unidos[unidos.count - 1] = ultimo.lowerBound..<max(ultimo.upperBound, trecho.upperBound)
            } else {
                unidos.append(trecho)
            }
        }
    }

    /// Os blocos inteiros da grade deslocada que cobrem o trecho com a sobreposição de contexto dos dois lados. Pode começar antes da música e
    /// acabar depois dela.
    static func janelaDeBlocos(_ trecho: Range<Int>, bloco: Int, amostras: Int) -> Range<Int> {
        let cruzamento = RefinoVocalEmBlocos.sobreposicao(bloco: bloco), avanco = max(bloco - cruzamento, 1), meio = avanco / 2
        let de = max(trecho.lowerBound - cruzamento, 0), ate = min(trecho.upperBound + cruzamento, amostras)
        let inicio = (de + meio) / avanco * avanco - meio
        let blocos = max((ate - inicio - cruzamento + avanco - 1) / avanco, 1)
        return inicio..<(inicio + blocos * avanco + cruzamento)
    }

    /// O peso da segunda estimativa em cada amostra: sobe de zero em seno², fica em 50% e desce de novo a zero. O da primeira é o que falta para 1.
    static func curva(_ amostras: Int) -> [Float] {
        let rampa = max(min(amostras / 2, rampaMaxima), 1)
        return (0..<amostras).map { i in
            let daBorda = min(i, amostras - 1 - i)
            guard daBorda < rampa else { return pesoNoCentro }
            return pesoNoCentro * Float(pow(sin(Double.pi / 2 * (Double(daBorda) + 0.5) / Double(rampa)), 2))
        }
    }

    /// `origem[janela]` em `destino`, sem tocar no que cai fora da origem.
    private static func copiar(_ origem: UnsafeBufferPointer<Float>, _ janela: Range<Int>, _ destino: UnsafeMutableBufferPointer<Float>) {
        let dentro = janela.clamped(to: 0..<origem.count)
        guard !dentro.isEmpty, let de = origem.baseAddress, let para = destino.baseAddress else { return }
        (para + dentro.lowerBound - janela.lowerBound).update(from: de + dentro.lowerBound, count: dentro.count)
    }
}
