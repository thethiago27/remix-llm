import Accelerate
import Foundation

/// O ritmo médio de um compasso em 16 passos: a força dos ataques e quanto o som está presente em cada um, de 0 a 1.
public struct ClaveRitmica: Sendable, Hashable {
    public static let passos = 16
    public let ataques: [Double]
    public let presenca: [Double]

    public init(ataques: [Double], presenca: [Double]? = nil) {
        self.ataques = Self.normalizar(ataques)
        self.presenca = Self.normalizar(presenca ?? ataques)
    }

    private static func normalizar(_ x: [Double]) -> [Double] {
        let completo = (0..<passos).map { i in i < x.count && x[i].isFinite ? max(0, x[i]) : 0 }
        let maior = completo.max() ?? 0
        return maior > 0 ? completo.map { $0 / maior } : completo
    }

    /// Sem nenhum ataque: a voz calada, o stem mudo.
    public var vazia: Bool { ataques.allSatisfy { $0 == 0 } }

    /// De -1 (um toca onde o outro descansa) a 1 (o mesmo desenho). Centrada na média: o cosseno de dois vetores sem negativos é sempre alto e
    /// não separa nada. É 0 quando um dos dois não tem desenho.
    public func correlacao(com outros: [Double]) -> Double { Self.correlacao(ataques, outros) }

    static func correlacao(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let n = Double(a.count), ma = a.reduce(0, +) / n, mb = b.reduce(0, +) / n
        var ab = 0.0, aa = 0.0, bb = 0.0
        for (x, y) in zip(a, b) {
            ab += (x - ma) * (y - mb)
            aa += (x - ma) * (x - ma)
            bb += (y - mb) * (y - mb)
        }
        return aa > 1e-12 && bb > 1e-12 ? ab / (aa * bb).squareRoot() : 0
    }

    /// Quanto dos toques de `acentos` cai onde este som descansa, de 0 a 1; 0,5 sem toques ou sem som.
    public func espacoLivre(para acentos: [Double]) -> Double {
        let total = acentos.reduce(0, +)
        guard total > 0, acentos.count == Self.passos, !vazia else { return 0.5 }
        return zip(acentos, presenca).reduce(0) { $0 + $1.0 * (1 - $1.1) } / total
    }

    /// Mede o áudio nos compassos `compassos` da grade `inicios` (em segundos), somando todos num compasso só. O ataque é a subida da energia, em
    /// decibéis, em janelas de 5 ms; conta a partir de 25 ms antes do passo, porque a voz adianta e o ataque sobe antes do pico.
    public static func medir(_ audio: AudioNativo, inicios: [Double], compassos: Range<Int>) -> ClaveRitmica {
        let vazio = ClaveRitmica(ataques: [])
        let validos = compassos.clamped(to: 0..<max(0, inicios.count - 1))
        guard !validos.isEmpty, audio.taxa > 0 else { return vazio }
        let salto = max(1, Int(audio.taxa * 0.005))
        let de = max(0, Int(inicios[validos.lowerBound] * audio.taxa) - 8 * salto), ate = min(audio.amostras, Int(inicios[validos.upperBound] * audio.taxa))
        let blocos = (ate - de) / salto
        guard blocos > 4 else { return vazio }
        var energia = [Float](repeating: 0, count: blocos)
        for canal in 0..<audio.canais {
            audio.comCanal(canal) { x in
                guard let base = x.baseAddress else { return }
                for b in 0..<blocos {
                    var e: Float = 0
                    vDSP_svesq(base + de + b * salto, 1, &e, vDSP_Length(salto))
                    energia[b] += e / Float(salto * audio.canais)
                }
            }
        }
        // o piso fica 45 dB abaixo do bloco mais forte: o chiado do stem separado não vira ataque
        let piso = (energia.max() ?? 0) * 3e-5
        guard piso > 1e-12 else { return vazio }
        let db = energia.map { 10 * log10(Double(max($0, piso) / piso)) }
        var ataques = [Double](repeating: 0, count: passos), presenca = ataques
        for k in validos {
            let inicio = inicios[k], passo = (inicios[k + 1] - inicio) / Double(passos)
            guard passo > 0 else { continue }
            for i in 0..<passos {
                let t = inicio + Double(i) * passo
                let b0 = max(2, Int(((t - 0.025) * audio.taxa - Double(de)) / Double(salto)))
                let b1 = min(blocos, Int(((t + passo - 0.025) * audio.taxa - Double(de)) / Double(salto)))
                guard b1 > b0 else { continue }
                var subida = 0.0, soma = 0.0
                for b in b0..<b1 {
                    subida = max(subida, db[b] - db[b - 2])
                    soma += db[b]
                }
                ataques[i] += subida
                presenca[i] += soma / Double(b1 - b0)
            }
        }
        // a respiração da linha entre dois ataques sobe alguns decibéis em todo passo: só conta o que passa da média
        let media = ataques.reduce(0, +) / Double(passos)
        return ClaveRitmica(ataques: ataques.map { max(0, $0 - media * 0.6) }, presenca: presenca)
    }
}

/// O ritmo da música original, por seção da análise, para o groove, o baixo e as viradas travarem com ele.
public struct ClavesDaMusica: Sendable, Hashable {
    public struct DaSecao: Sendable, Hashable {
        public var voz: ClaveRitmica?
        public var bateria: ClaveRitmica?

        public init(voz: ClaveRitmica? = nil, bateria: ClaveRitmica? = nil) {
            self.voz = voz
            self.bateria = bateria
        }
    }

    public var porSecao: [String: DaSecao]

    public init(porSecao: [String: DaSecao] = [:]) { self.porSecao = porSecao }

    public static func medir(voz: AudioNativo?, bateria: AudioNativo?, analise: Analise) -> ClavesDaMusica {
        ClavesDaMusica(porSecao: Dictionary(analise.secoes.map { secao in
            let compassos = secao.compassoInicio..<max(secao.compassoInicio, secao.compassoInicio + secao.compassos)
            func medida(_ audio: AudioNativo?) -> ClaveRitmica? {
                audio.map { ClaveRitmica.medir($0, inicios: analise.iniciosCompasso, compassos: compassos) }.flatMap { $0.vazia ? nil : $0 }
            }
            return (secao.id, DaSecao(voz: medida(voz), bateria: medida(bateria)))
        }) { primeira, _ in primeira })
    }
}
