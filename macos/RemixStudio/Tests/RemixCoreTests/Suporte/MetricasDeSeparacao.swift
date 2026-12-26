import Accelerate
import Foundation
@testable import RemixCore

// Tarefa A1 do plano de 26/12/2026: as medidas da separação contra stems conhecidos. Tudo por canal, com o pior canal no resultado, e nada de
// infinito: a separação perfeita dá o teto do SDR e o piso do vazamento, e uma medida sem alvo fica nula.

struct MedidasDeSeparacao: Codable, Equatable, Sendable {
    /// Em dB, no pior canal. Um stem mudo na referência fica de fora.
    var sdrPorStem: [String: Double]
    /// Quanto da voz de referência está em `other` além do que a referência dele já tem, em dB (−20 é um décimo da voz). Nulo sem voz na referência.
    var vazamentoDB: Double?
    /// O maior desvio absoluto entre a soma dos quatro stems e o mix.
    var erroDeSoma: Double
    var pico: Double
    /// Amostras dos stems em ±1 ou além.
    var amostrasLimitadas: Int
    /// A potência média da voz estimada onde a referência cala. Nula se a voz nunca cala.
    var energiaVocalEmSilencio: Double?
}

enum ErroDaMedicaoDeSeparacao: Error, Equatable {
    case stemAusente(String)
    case formaDiferente(String)
    case valorInvalido(String)
}

enum MetricasDeSeparacao {
    static let tetoDoSDR = 120.0
    static let pisoDoVazamento = -120.0
    /// Um trecho de 0,1 s cala com RMS até −60 dBFS.
    static let janela = 4410
    static let potenciaDeSilencio = 1e-6

    static func medir(mix: AudioNativo, referencia: [String: AudioNativo], estimativa: [String: AudioNativo]) throws -> MedidasDeSeparacao {
        func canais(_ audio: AudioNativo, _ nome: String) throws -> [[Double]] {
            guard audio.canais == 2, audio.canais == mix.canais, audio.taxa == mix.taxa, audio.amostras == mix.amostras else {
                throw ErroDaMedicaoDeSeparacao.formaDiferente(nome)
            }
            return try (0..<2).map { canal in
                try audio.comCanal(canal) {
                    guard MotorDeBlocos.finitos($0) else { throw ErroDaMedicaoDeSeparacao.valorInvalido(nome) }
                    return vDSP.floatToDouble($0)
                }
            }
        }
        func stems(_ audios: [String: AudioNativo]) throws -> [String: [[Double]]] {
            try Dictionary(uniqueKeysWithValues: Stems.doDemucs.map { nome in
                guard let audio = audios[nome] else { throw ErroDaMedicaoDeSeparacao.stemAusente(nome) }
                return (nome, try canais(audio, nome))
            })
        }
        let original = try canais(mix, "mix"), alvo = try stems(referencia), obtido = try stems(estimativa)

        var medidas = MedidasDeSeparacao(sdrPorStem: [:], vazamentoDB: nil, erroDeSoma: 0, pico: 0, amostrasLimitadas: 0, energiaVocalEmSilencio: nil)
        for canal in 0..<2 {
            var resto = original[canal]
            for nome in Stems.doDemucs {
                let r = alvo[nome]![canal], e = obtido[nome]![canal]
                resto = vDSP.subtract(resto, e)
                medidas.pico = max(medidas.pico, e.isEmpty ? 0 : vDSP.maximumMagnitude(e))
                medidas.amostrasLimitadas += e.count { abs($0) >= 1 }
                if temSinal(r) {
                    let valor = decibeis(vDSP.sumOfSquares(r), vDSP.sumOfSquares(vDSP.subtract(e, r)))
                    medidas.sdrPorStem[nome] = min(medidas.sdrPorStem[nome] ?? tetoDoSDR, valor)
                }
            }
            medidas.erroDeSoma = max(medidas.erroDeSoma, resto.isEmpty ? 0 : vDSP.maximumMagnitude(resto))

            let voz = alvo["vocals"]![canal]
            if temSinal(voz) {
                let coeficiente = vDSP.dot(vDSP.subtract(obtido["other"]![canal], alvo["other"]![canal]), voz) / vDSP.sumOfSquares(voz)
                let valor = max(20 * log10(max(abs(coeficiente), 1e-30)), pisoDoVazamento)
                medidas.vazamentoDB = max(medidas.vazamentoDB ?? pisoDoVazamento, valor)
            }
            if let energia = energiaNoSilencio(da: voz, em: obtido["vocals"]![canal]) {
                medidas.energiaVocalEmSilencio = max(medidas.energiaVocalEmSilencio ?? 0, energia)
            }
        }
        return medidas
    }

    private static func decibeis(_ sinal: Double, _ erro: Double) -> Double {
        min(max(10 * log10(sinal / max(erro, 1e-30)), -tetoDoSDR), tetoDoSDR)
    }

    private static func trechos(_ n: Int) -> [Range<Int>] { stride(from: 0, to: n, by: janela).map { $0..<min($0 + janela, n) } }

    private static func calado(_ x: [Double], _ trecho: Range<Int>) -> Bool {
        vDSP.sumOfSquares(x[trecho]) / Double(trecho.count) <= potenciaDeSilencio
    }

    private static func temSinal(_ x: [Double]) -> Bool { trechos(x.count).contains { !calado(x, $0) } }

    private static func energiaNoSilencio(da referencia: [Double], em estimado: [Double]) -> Double? {
        let calados = trechos(referencia.count).filter { calado(referencia, $0) }
        guard !calados.isEmpty else { return nil }
        return calados.reduce(0) { $0 + vDSP.sumOfSquares(estimado[$1]) } / Double(calados.reduce(0) { $0 + $1.count })
    }
}

extension AudioNativo {
    /// As amostras do intervalo, com os mesmos canais e a mesma taxa.
    func recorte(_ intervalo: Range<Int>) throws -> AudioNativo {
        try .construir(canais: canais, amostras: intervalo.count, taxa: taxa) { canal, buffer in
            comCanal(canal) { _ = buffer.update(fromContentsOf: $0[intervalo]) }
        }
    }
}
