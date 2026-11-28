import Foundation

extension AudioNativo {
    /// Um trecho do áudio, de `inicio` a `fim` em segundos, com um ganho em dB (negativo atenua). Um áudio novo e selado; o original não muda.
    /// O recorte vai de `round(inicio·taxa)` a `round(fim·taxa)`, limitado ao tamanho do áudio.
    public func recorte(inicio: Double, fim: Double, ganhoDB: Double = 0) throws -> AudioNativo {
        let taxa = self.taxa
        let primeira = max(0, min(amostras, Int((inicio * taxa).rounded())))
        let ultima = max(primeira, min(amostras, Int((fim * taxa).rounded())))
        let ganho = Float(pow(10.0, ganhoDB / 20.0))
        return try AudioNativo.construir(canais: canais, amostras: ultima - primeira, taxa: taxa) { canal, destino in
            comCanal(canal) { origem in
                for i in 0..<destino.count { destino[i] = origem[primeira + i] * ganho }
            }
        }
    }
}
