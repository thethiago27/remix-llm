import Accelerate
import Foundation

// Tarefa 48.4 (design de 10/12/2026, seção 5.3 e Apêndice A): as entradas do diretor espacial, batida a batida, dos 9 sub-buses espaciais a
// 44,1 kHz. O contrato exato (as janelas, os pisos, o que o silêncio dá) está no Apêndice A do design; o treino em Python (48.5) segue o mesmo
// texto, e a paridade é conferida pelas fixtures de `Tests/Referencias/espacial-atmos/`. Tudo em Double; os tensores guardados em Float32.

/// O papel musical de uma seção para o diretor espacial (o one-hot das features 18–23, nesta ordem).
public enum PapelEspacial: Int, Sendable, Hashable, CaseIterable {
    case intro, verso, build, drop, breque, outro

    public var nome: String { String(describing: self) }

    /// Do `PapelDaSecao` do lint: a virada é um build, o breakdown é um breque, e uma seção sem papel no nome é um build quando sobe (riser,
    /// filtro abrindo ou rolo de caixa) e um verso quando não.
    public static func da(_ secao: SecaoDoPlano) -> PapelEspacial {
        switch PapelDaSecao.de(secao.nome) {
        case .intro: .intro
        case .build, .virada: .build
        case .drop: .drop
        case .breakdown, .breque: .breque
        case .outro: .outro
        case .outra: secao.fx.contains { [.riser, .filtroAbrindo, .roloDeCaixa].contains($0) } ? .build : .verso
        }
    }
}

/// As constantes do contrato (Apêndice A).
public enum ContratoEspacial {
    public static let taxa = 44_100
    public static let totalDeSlots = 9
    public static let totalDeFeatures = 24
    public static let totalDeCondicoes = 4
    public static let totalDePares = 6
    public static let saidasPorPar = 5
    /// Os slots, na ordem do tensor: o bed (somente leitura) e os 6 pares.
    public static var slots: [String] { PalcoAtmos.busesDoExportador }
    public static let tamanhoDaFFT = 2048
    public static let salto = 1024
    /// Os limites inferiores das 8 bandas, em Hz (a última vai até Nyquist).
    public static let limitesDasBandasHz: [Double] = [0, 80, 160, 350, 800, 2000, 4500, 9000]
    /// O `vocal_seco` está ativo na batida acima disto (o dB de energia do Apêndice A.3).
    public static let limiarDaVozAtivaDB = -36.0
    public static let slotDaVoz = 2

    /// As fronteiras `a_0 … a_T` das batidas em amostras de 44,1 kHz, como a `Grade::amostra` do motor (meio para par, na mesma ordem de
    /// operações): o compasso 0 é a amostra 0 do `remix.wav`.
    public static func fronteiras(bpm: Double, totalCompassos: Int) -> [Int] {
        (0...(4 * totalCompassos)).map { t in Int((Double(t) / 4 * 240.0 / bpm * Double(taxa)).rounded(.toNearestOrEven)) }
    }
}

/// Uma seção vista pelo extrator: quantas batidas tem, o papel e o espacial resolvido.
public struct SecaoDasFeatures: Sendable, Hashable {
    public var batidas: Int
    public var papel: PapelEspacial
    public var espacial: EspacialResolvido
    public init(batidas: Int, papel: PapelEspacial, espacial: EspacialResolvido) {
        self.batidas = batidas
        self.papel = papel
        self.espacial = espacial
    }

    public static func doPlano(_ plano: Plano) -> [SecaoDasFeatures] {
        plano.secoes.enumerated().map { i, s in
            SecaoDasFeatures(batidas: 4 * s.compassos, papel: .da(s), espacial: plano.espacialResolvido(secao: i))
        }
    }
}

/// As entradas do diretor espacial e o que a guarda e as métricas precisam saber de cada batida.
public struct EntradaEspacial: Sendable, Hashable {
    /// `T`.
    public let batidas: Int
    /// `a_0 … a_T`, em amostras de 44,1 kHz.
    public let fronteiras: [Int]
    /// `entrada_slots[0, s, t, f]` em `(s·T + t)·24 + f`.
    public let slots: [Float]
    /// `condicao[0, t, c]` em `t·4 + c`.
    public let condicao: [Float]
    public let mascara: [Float]
    /// O dB de energia de cada slot em cada batida (`[9][T]`), em Double (a voz ativa da guarda e das métricas).
    public let energiaDB: [[Double]]
    /// A seção de cada batida.
    public let secaoDaBatida: [Int]
    public let papeis: [PapelEspacial]

    public init(batidas: Int, fronteiras: [Int], slots: [Float], condicao: [Float], mascara: [Float], energiaDB: [[Double]],
                secaoDaBatida: [Int], papeis: [PapelEspacial]) {
        self.batidas = batidas
        self.fronteiras = fronteiras
        self.slots = slots
        self.condicao = condicao
        self.mascara = mascara
        self.energiaDB = energiaDB
        self.secaoDaBatida = secaoDaBatida
        self.papeis = papeis
    }

    public func feature(slot s: Int, batida t: Int, _ f: Int) -> Float { slots[(s * batidas + t) * ContratoEspacial.totalDeFeatures + f] }
    public func abertura(_ t: Int) -> Double { Double(condicao[t * 4]) }
    public func movimento(_ t: Int) -> Double { Double(condicao[t * 4 + 1]) }
    public func altura(_ t: Int) -> Double { Double(condicao[t * 4 + 2]) }
    public func kitDenso(_ t: Int) -> Bool { condicao[t * 4 + 3] >= 0.5 }
    /// A feature 17: a batida abre uma seção.
    public func abreSecao(_ t: Int) -> Bool { feature(slot: 0, batida: t, 17) >= 0.5 }
    /// A feature 16: o progresso dentro da seção.
    public func progresso(_ t: Int) -> Double { Double(feature(slot: 0, batida: t, 16)) }
    public func vozAtiva(_ t: Int) -> Bool { energiaDB[ContratoEspacial.slotDaVoz][t] > ContratoEspacial.limiarDaVozAtivaDB }
    public var inicioDasBatidasS: [Double] { fronteiras.dropLast().map { Double($0) / Double(ContratoEspacial.taxa) } }
}

public enum ErroDoExtratorEspacial: Error, LocalizedError, Equatable {
    case taxa(String, Double)
    case grade(String)

    public var errorDescription: String? {
        switch self {
        case .taxa(let bus, let taxa): "O bus \(bus) está a \(taxa) Hz; as features espaciais pedem 44.100 Hz."
        case .grade(let m): "Grade das features espaciais inválida: \(m)"
        }
    }
}

public enum ExtratorDeFeaturesEspaciais {
    /// As features do plano: as batidas da grade do motor, as seções, os papéis e o espacial resolvido.
    public static func extrair(buses: [String: AudioNativo], plano: Plano) throws -> EntradaEspacial {
        try extrair(buses: buses, fronteiras: ContratoEspacial.fronteiras(bpm: plano.bpm, totalCompassos: plano.totalCompassos),
                    secoes: SecaoDasFeatures.doPlano(plano), kitDenso: plano.kit == .funk)
    }

    /// As features com as fronteiras dadas (`T + 1` valores crescentes, o primeiro 0) e as seções somando `T` batidas.
    public static func extrair(buses: [String: AudioNativo], fronteiras: [Int], secoes: [SecaoDasFeatures], kitDenso: Bool) throws -> EntradaEspacial {
        let t = fronteiras.count - 1
        guard t >= 1, fronteiras.first == 0, zip(fronteiras, fronteiras.dropFirst()).allSatisfy({ $0 < $1 }) else {
            throw ErroDoExtratorEspacial.grade("as fronteiras não são crescentes a partir de 0")
        }
        guard secoes.reduce(0, { $0 + $1.batidas }) == t, secoes.allSatisfy({ $0.batidas > 0 }) else {
            throw ErroDoExtratorEspacial.grade("as seções somam \(secoes.reduce(0) { $0 + $1.batidas }) batidas para \(t)")
        }
        for (nome, audio) in buses where ContratoEspacial.slots.contains(nome) && audio.taxa != Double(ContratoEspacial.taxa) {
            throw ErroDoExtratorEspacial.taxa(nome, audio.taxa)
        }
        let f = ContratoEspacial.totalDeFeatures
        var slots = [Float](repeating: 0, count: ContratoEspacial.totalDeSlots * t * f)
        var energia = [[Double]](repeating: [Double](repeating: -120, count: t), count: ContratoEspacial.totalDeSlots)

        // as features da seção e a condição, iguais em todos os slots
        var secaoDaBatida = [Int](repeating: 0, count: t), papeis = [PapelEspacial](repeating: .verso, count: t)
        var contexto = [[Double]](repeating: [Double](repeating: 0, count: 8), count: t)
        var condicao = [Float](repeating: 0, count: t * 4)
        var k = 0
        for (i, secao) in secoes.enumerated() {
            for u in 0..<secao.batidas {
                secaoDaBatida[k] = i
                papeis[k] = secao.papel
                contexto[k][0] = Double(u) / Double(max(1, secao.batidas - 1))
                contexto[k][1] = u == 0 ? 1 : 0
                contexto[k][2 + secao.papel.rawValue] = 1
                condicao[4 * k] = Float(secao.espacial.abertura)
                condicao[4 * k + 1] = Float(secao.espacial.movimento)
                condicao[4 * k + 2] = Float(secao.espacial.altura)
                condicao[4 * k + 3] = kitDenso ? 1 : 0
                k += 1
            }
        }

        let analisador = AnalisadorDeBatidas()
        for (s, nome) in ContratoEspacial.slots.enumerated() {
            let valores: [[Double]]
            if let audio = buses[nome] {
                valores = audio.comCanal(0) { l in
                    audio.comCanal(min(1, audio.canais - 1)) { r in analisador.analisar(l, r, fronteiras: fronteiras) }
                }
            } else {
                valores = (0..<t).map { _ in AnalisadorDeBatidas.doSilencio }
            }
            for b in 0..<t {
                let base = (s * t + b) * f
                for j in 0..<16 { slots[base + j] = Float(valores[b][j]) }
                for j in 0..<8 { slots[base + 16 + j] = Float(contexto[b][j]) }
                energia[s][b] = valores[b][16]
            }
        }
        return EntradaEspacial(batidas: t, fronteiras: fronteiras, slots: slots, condicao: condicao, mascara: [Float](repeating: 1, count: t),
                               energiaDB: energia, secaoDaBatida: secaoDaBatida, papeis: papeis)
    }
}

/// As 16 features de sinal (0–15) de cada batida de um bus estéreo, mais o dB de energia (índice 16), pelo Apêndice A.3.
final class AnalisadorDeBatidas {
    static let n = ContratoEspacial.tamanhoDaFFT
    static let metade = n / 2
    /// `Σ w² = 768` para a Hann periódica de 2048.
    static let somaDosQuadradosDaJanela = 768.0
    /// As features de uma batida em silêncio (também a de um bus ausente).
    static let doSilencio: [Double] = {
        var v = [Double](repeating: 0, count: 17)
        v[9] = 1 / (1 + exp(-(-120.0 + 48) / 6))
        v[15] = 0.5
        v[16] = -120
        return v
    }()

    private let janela: [Double]
    private let bandaDoBin: [Int]
    private let frequencia: [Double]
    private let setup: FFTSetupD
    private var quadro: [Double]
    private var real: [Double]
    private var imaginario: [Double]
    private var potenciaMedia: [Double]
    private var magnitude: [Double]
    private var magnitudeAnterior: [Double]

    init() {
        let n = Self.n
        janela = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
        frequencia = (0...Self.metade).map { Double($0) * Double(ContratoEspacial.taxa) / Double(n) }
        bandaDoBin = frequencia.map { f in ContratoEspacial.limitesDasBandasHz.lastIndex { f >= $0 } ?? 0 }
        setup = vDSP_create_fftsetupD(vDSP_Length(11), FFTRadix(kFFTRadix2))!
        quadro = [Double](repeating: 0, count: n)
        real = [Double](repeating: 0, count: Self.metade)
        imaginario = [Double](repeating: 0, count: Self.metade)
        potenciaMedia = [Double](repeating: 0, count: Self.metade + 1)
        magnitude = [Double](repeating: 0, count: Self.metade + 1)
        magnitudeAnterior = [Double](repeating: 0, count: Self.metade + 1)
    }

    deinit { vDSP_destroy_fftsetupD(setup) }

    /// Uma linha de 17 valores por batida.
    func analisar(_ l: UnsafeBufferPointer<Float>, _ r: UnsafeBufferPointer<Float>, fronteiras: [Int]) -> [[Double]] {
        let total = min(l.count, r.count)
        return (0..<(fronteiras.count - 1)).map { t in batida(l, r, total: total, de: fronteiras[t], ate: fronteiras[t + 1]) }
    }

    private func batida(_ l: UnsafeBufferPointer<Float>, _ r: UnsafeBufferPointer<Float>, total: Int, de a: Int, ate b: Int) -> [Double] {
        let m = b - a
        // energia, pico, largura e correlação, no tempo
        var sll = 0.0, srr = 0.0, slr = 0.0, smm = 0.0, sdd = 0.0, pico = 0.0
        if a < total {
            for i in a..<min(b, total) {
                let x = Double(l[i]), y = Double(r[i])
                sll += x * x
                srr += y * y
                slr += x * y
                let meio = (x + y) / 2, lado = (x - y) / 2
                smm += meio * meio
                sdd += lado * lado
                pico = max(pico, abs(x), abs(y))
            }
        }
        var v = [Double](repeating: 0, count: 17)
        let ms = (sll + srr) / Double(2 * m)
        let db = 10 * log10(ms + 1e-12)
        v[8] = min(max((db + 60) / 60, 0), 1)
        v[9] = 1 / (1 + exp(-(db + 48) / 6))
        v[10] = min(max((20 * log10(pico + 1e-6) - db) / 30, 0), 1)
        v[14] = sdd / (smm + sdd + 1e-12)
        let denominador = sll * srr
        let rho = denominador < 1e-24 ? 0 : slr / denominador.squareRoot()
        v[15] = (rho + 1) / 2
        v[16] = db

        // o espectro do meio, em quadros de 2048 com salto de 1024
        let n = Self.n, h = Self.metade
        let quadros = m >= n ? 1 + (m - n) / ContratoEspacial.salto : 1
        for k in 0...h { potenciaMedia[k] = 0 }
        var fluxo = 0.0
        for j in 0..<quadros {
            let inicio = a + ContratoEspacial.salto * j
            for i in 0..<n {
                let p = inicio + i
                quadro[i] = p < b && p < total ? janela[i] * (Double(l[p]) + Double(r[p])) / 2 : 0
            }
            transformar()
            var somaDaMagnitude = 0.0, subida = 0.0
            for k in 0...h {
                let re: Double, im: Double
                if k == 0 {
                    (re, im) = (real[0] / 2, 0)
                } else if k == h {
                    (re, im) = (imaginario[0] / 2, 0)
                } else {
                    (re, im) = (real[k] / 2, imaginario[k] / 2)
                }
                let p = re * re + im * im
                potenciaMedia[k] += p
                let amplitude = p.squareRoot()
                magnitude[k] = amplitude
                somaDaMagnitude += amplitude
                if j > 0 { subida += max(0, amplitude - magnitudeAnterior[k]) }
            }
            if j > 0 { fluxo += subida / (somaDaMagnitude + 1e-9) }
            swap(&magnitude, &magnitudeAnterior)
        }
        var bandas = [Double](repeating: 0, count: 8)
        var somaPonderada = 0.0, somaDaPotencia = 0.0, somaDasFrequencias = 0.0
        for k in 0...h {
            potenciaMedia[k] /= Double(quadros)
            let c: Double = k == 0 || k == h ? 1 : 2
            bandas[bandaDoBin[k]] += c * potenciaMedia[k]
            somaPonderada += c * potenciaMedia[k]
            somaDaPotencia += potenciaMedia[k]
            somaDasFrequencias += frequencia[k] * potenciaMedia[k]
        }
        let escala = 1 / (Double(n) * Self.somaDosQuadradosDaJanela)
        for banda in 0..<8 { v[banda] = min(max((10 * log10(bandas[banda] * escala + 1e-12) + 60) / 60, 0), 1) }
        v[11] = quadros > 1 ? fluxo / Double(quadros - 1) : 0
        if somaPonderada * escala >= 1e-12 {
            let centroide = somaDasFrequencias / somaDaPotencia
            v[12] = min(max(log(max(centroide, 20) / 20) / log(1000), 0), 1)
            var somaDosLogs = 0.0, soma = 0.0
            for k in 1..<h {
                somaDosLogs += log(potenciaMedia[k] + 1e-20)
                soma += potenciaMedia[k]
            }
            let quantos = Double(h - 1)
            v[13] = min(max(exp(somaDosLogs / quantos) / (soma / quantos + 1e-20), 0), 1)
        }
        return v
    }

    /// A FFT real do `quadro` (vDSP, que devolve o dobro da DFT, com o DC em `real[0]` e Nyquist em `imaginario[0]`).
    private func transformar() {
        real.withUnsafeMutableBufferPointer { re in
            imaginario.withUnsafeMutableBufferPointer { im in
                var dividido = DSPDoubleSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                quadro.withUnsafeBufferPointer { q in
                    q.baseAddress!.withMemoryRebound(to: DSPDoubleComplex.self, capacity: Self.metade) {
                        vDSP_ctozD($0, 2, &dividido, 1, vDSP_Length(Self.metade))
                    }
                }
                vDSP_fft_zripD(setup, &dividido, 1, vDSP_Length(11), FFTDirection(kFFTDirection_Forward))
            }
        }
    }
}
