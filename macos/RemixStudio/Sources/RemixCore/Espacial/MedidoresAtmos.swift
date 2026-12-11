import Accelerate
import Foundation

// Tarefa 48.3: os medidores do exportador Atmos, em streaming (blocos de qualquer tamanho dão o mesmo resultado). O loudness integrado é o da
// BS.1770-4 com a semântica do pyloudnorm 0.2.0, que o motor porta (`metricas/lufs.cpp`): filtro K, blocos de 400 ms com 75% de sobreposição,
// porta absoluta de −70 LUFS e relativa de −10 LU, pesos 1, 1, 1, 1,41, 1,41 para L, R, C, Ls, Rs. O true peak sobreamostra 4× como o do
// motor (`metricas/v2/loudness.hpp`: o FIR de 81 coeficientes do `scipy.signal.resample_poly(x, 4, 1)`, janela de Kaiser com beta 5, borda
// zerada) e é o maior entre esse pico e o das amostras.

/// Biquads em série (float64), com o estado entre as chamadas: o filtro K e o passa-baixa do LFE. Forma direta II transposta, a do
/// `scipy.signal.lfilter`, numa conta escalar amostra a amostra: o `vDSP_biquadD` muda o último bit conforme o tamanho do bloco, e o master
/// tem de sair igual, byte a byte, com qualquer bloco.
final class CadeiaDeBiquads {
    /// `(b0, b1, b2, a1, a2)` de cada seção, já divididos por `a0`.
    private let coeficientes: [(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double)]
    private var estado: [(z1: Double, z2: Double)]

    init(secoes: [(b: [Double], a: [Double])]) {
        coeficientes = secoes.map { s in
            (s.b[0] / s.a[0], s.b[1] / s.a[0], s.b[2] / s.a[0], s.a[1] / s.a[0], s.a[2] / s.a[0])
        }
        estado = [(z1: Double, z2: Double)](repeating: (0, 0), count: secoes.count)
    }

    /// Filtra `x` em `y` (podem ser o mesmo buffer).
    func filtrar(_ x: UnsafePointer<Double>, _ y: UnsafeMutablePointer<Double>, _ n: Int) {
        guard n > 0 else { return }
        for (k, c) in coeficientes.enumerated() {
            var (z1, z2) = estado[k]
            let entrada = k == 0 ? x : UnsafePointer(y)
            for i in 0..<n {
                let v = entrada[i]
                let saida = c.b0 * v + z1
                z1 = c.b1 * v - c.a1 * saida + z2
                z2 = c.b2 * v - c.a2 * saida
                y[i] = saida
            }
            estado[k] = (z1, z2)
        }
    }

    /// `IIRfilter.generate_coefficients` do pyloudnorm, os dois estágios do filtro K (como `iir_high_shelf` e `iir_high_pass` do motor).
    static func filtroK(taxa: Double) -> CadeiaDeBiquads {
        let (gShelf, qShelf, fcShelf) = (4.0, 1.0 / 2.0.squareRoot(), 1500.0)
        let a = pow(10.0, gShelf / 40.0)
        var w0 = 2.0 * Double.pi * (fcShelf / taxa)
        var alpha = sin(w0) / (2.0 * qShelf)
        var c = cos(w0)
        let shelf = (b: [a * ((a + 1) + (a - 1) * c + 2 * a.squareRoot() * alpha), -2 * a * ((a - 1) + (a + 1) * c),
                         a * ((a + 1) + (a - 1) * c - 2 * a.squareRoot() * alpha)],
                     a: [(a + 1) - (a - 1) * c + 2 * a.squareRoot() * alpha, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - 2 * a.squareRoot() * alpha])
        w0 = 2.0 * Double.pi * (38.0 / taxa)
        alpha = sin(w0) / (2.0 * 0.5)
        c = cos(w0)
        let passaAlta = (b: [(1 + c) / 2, -(1 + c), (1 + c) / 2], a: [1 + alpha, -2 * c, 1 - alpha])
        return CadeiaDeBiquads(secoes: [shelf, passaAlta])
    }

    /// Butterworth passa-baixa de 4ª ordem (duas seções RBJ com os Q de Butterworth).
    static func passaBaixaDeQuartaOrdem(corteHz: Double, taxa: Double) -> CadeiaDeBiquads {
        let secoes = [0.541_196_100_146_197, 1.306_562_964_876_376_6].map { q -> (b: [Double], a: [Double]) in
            let w0 = 2 * Double.pi * corteHz / taxa, alpha = sin(w0) / (2 * q), c = cos(w0)
            return (b: [(1 - c) / 2, 1 - c, (1 - c) / 2], a: [1 + alpha, -2 * c, 1 - alpha])
        }
        return CadeiaDeBiquads(secoes: secoes)
    }
}

/// O loudness integrado de `canais` canais em streaming. O total de amostras é dado antes, porque os blocos de 400 ms do pyloudnorm dependem
/// dele; abaixo de 0,4 s, ou em silêncio, não há valor (o `-inf` do Python).
final class MedidorDeLoudness {
    /// L, R, C, Ls, Rs.
    static let pesos51: [Double] = [1, 1, 1, 1.41, 1.41]

    private let pesos: [Double]
    private let taxa: Double
    private let total: Int
    private let filtros: [CadeiaDeBiquads]
    /// As fronteiras de todos os blocos, ordenadas e sem repetição: a energia é somada entre fronteiras vizinhas.
    private let fronteiras: [Int]
    /// Os segmentos `[primeiro, ultimo)` de cada bloco.
    private let segmentosDoBloco: [Range<Int>]
    private var energias: [[Double]]
    private var posicao = 0
    private var segmento = 0
    private var filtrado: [Double] = []

    init(pesos: [Double], taxa: Double, total: Int) {
        self.pesos = pesos
        self.taxa = taxa
        self.total = total
        filtros = pesos.map { _ in CadeiaDeBiquads.filtroK(taxa: taxa) }
        let tamanhoDoBloco = 0.400, passo = 1.0 - 0.75
        var limites: [(Int, Int)] = []
        if Double(total) >= tamanhoDoBloco * taxa {
            let t = Double(total) / taxa
            let n = Int(((t - tamanhoDoBloco) / (tamanhoDoBloco * passo)).rounded(.toNearestOrEven)) + 1
            for j in 0..<max(n, 0) {
                let inf = Int(tamanhoDoBloco * (Double(j) * passo) * taxa)
                let sup = min(Int(tamanhoDoBloco * (Double(j) * passo + 1) * taxa), total)
                limites.append((inf, max(inf, sup)))
            }
        }
        let todas = Array(Set(limites.flatMap { [$0.0, $0.1] } + [0, total])).sorted()
        fronteiras = todas
        var indice: [Int: Int] = [:]
        for (i, f) in todas.enumerated() { indice[f] = i }
        segmentosDoBloco = limites.map { indice[$0.0]!..<indice[$0.1]! }
        energias = pesos.map { _ in [Double](repeating: 0, count: max(todas.count - 1, 0)) }
    }

    /// Acrescenta `n` amostras de cada canal (na ordem dos pesos).
    func adicionar(_ canais: [UnsafePointer<Double>], n: Int) {
        let n = min(n, total - posicao)
        guard n > 0 else { return }
        if filtrado.count < n { filtrado = [Double](repeating: 0, count: n) }
        for (c, x) in canais.enumerated() {
            filtrado.withUnsafeMutableBufferPointer { y in
                filtros[c].filtrar(x, y.baseAddress!, n)
                var i = 0, s = segmento
                while i < n {
                    while s + 1 < fronteiras.count - 1 && posicao + i >= fronteiras[s + 1] { s += 1 }
                    let ate = min(n, fronteiras[s + 1] - posicao)
                    // a soma em ordem, uma amostra por vez: o mesmo resultado, bit a bit, com qualquer tamanho de bloco
                    var soma = energias[c][s]
                    for k in i..<ate { soma += y[k] * y[k] }
                    energias[c][s] = soma
                    i = ate
                }
            }
        }
        posicao += n
        while segmento + 1 < fronteiras.count - 1 && posicao >= fronteiras[segmento + 1] { segmento += 1 }
    }

    /// `Meter.integrated_loudness`, ou `nil` (curto demais ou silêncio).
    func integrado() -> Double? {
        guard !segmentosDoBloco.isEmpty else { return nil }
        let escala = 1.0 / (0.400 * taxa)
        let z: [[Double]] = energias.map { e in segmentosDoBloco.map { faixa in escala * e[faixa].reduce(0, +) } }
        func ponderada(_ valor: (Int) -> Double) -> Double { pesos.indices.reduce(0) { $0 + pesos[$1] * valor($1) } }
        let l = segmentosDoBloco.indices.map { j in -0.691 + 10 * log10(ponderada { z[$0][j] }) }
        func media(_ blocos: [Int]) -> [Double] {
            z.map { zc in blocos.isEmpty ? .nan : blocos.reduce(0) { $0 + zc[$1] } / Double(blocos.count) }
        }
        let absoluto = l.indices.filter { l[$0] >= -70 }
        let mAbs = media(absoluto)
        let relativo = -0.691 + 10 * log10(ponderada { mAbs[$0] }) - 10
        let mRel = media(l.indices.filter { l[$0] > relativo && l[$0] > -70 }).map { $0.isNaN ? 0 : $0 }
        let final = -0.691 + 10 * log10(ponderada { mRel[$0] })
        return final.isFinite ? final : nil
    }
}

/// O true peak de um canal em streaming (linear): o pico do sinal sobreamostrado 4× e o das amostras, o maior.
final class MedidorDeTruePeak {
    /// `firwin(81, 1/4, window=("kaiser", 5.0)) * 4`, partido nas 4 fases, cada uma já na ordem da correlação do `vDSP_convD`.
    static let fases: [[Double]] = {
        let n = 81, centro = 40.0, corte = 0.25, beta = 5.0
        func i0(_ x: Double) -> Double {
            var soma = 1.0, termo = 1.0, k = 1.0
            while termo > 1e-17 * soma {
                termo *= (x / 2) * (x / 2) / (k * k)
                soma += termo
                k += 1
            }
            return soma
        }
        var h = (0..<n).map { i -> Double in
            let m = Double(i) - centro
            let sinc = m == 0 ? 1.0 : sin(Double.pi * corte * m) / (Double.pi * corte * m)
            let r = (Double(i) - centro) / centro
            return corte * sinc * i0(beta * max(0, 1 - r * r).squareRoot()) / i0(beta)
        }
        let soma = h.reduce(0, +)
        h = h.map { $0 / soma * 4 }
        // y[4n] = Σ_j h[4(20 − j)] x[n − 10 + j] (21 coeficientes); y[4n + p] = Σ_j h[4(19 − j) + p] x[n − 9 + j] (20), p = 1, 2, 3
        return [(0...20).map { h[4 * (20 - $0)] }] + (1...3).map { p in (0...19).map { h[4 * (19 - $0) + p] } }
    }()

    private var historico = [Double](repeating: 0, count: 20)
    private var vistos = 0
    private var buffer: [Double] = []
    private var saida: [Double] = []
    private(set) var pico = 0.0

    func adicionar(_ x: UnsafePointer<Double>, _ n: Int) {
        guard n > 0 else { return }
        var maior = 0.0
        vDSP_maxmgvD(x, 1, &maior, vDSP_Length(n))
        pico = max(pico, maior)
        processar(x, n, validas: n)
    }

    /// Os últimos 10 pontos de cada fase, com a borda de zeros depois do fim. Devolve o pico (linear).
    func finalizar() -> Double {
        let zeros = [Double](repeating: 0, count: 10)
        zeros.withUnsafeBufferPointer { processar($0.baseAddress!, 10, validas: 0) }
        return pico
    }

    /// As saídas `o` deste trecho são as do índice `n = vistos − 10 + o`; só contam as de `n` entre 0 e o fim do sinal.
    private func processar(_ x: UnsafePointer<Double>, _ n: Int, validas: Int) {
        if buffer.count < n + 20 { buffer = [Double](repeating: 0, count: n + 20) }
        if saida.count < n { saida = [Double](repeating: 0, count: n) }
        buffer.withUnsafeMutableBufferPointer { b in
            for i in 0..<20 { b[i] = historico[i] }
            (b.baseAddress! + 20).update(from: x, count: n)
        }
        // as saídas de índice negativo não existem no resample_poly; as do fim (com `validas` 0) são as 10 últimas do sinal, todas reais
        let primeira = max(0, 10 - vistos)
        let limite = n
        if primeira < limite {
            for (p, fase) in Self.fases.enumerated() {
                buffer.withUnsafeBufferPointer { b in
                    saida.withUnsafeMutableBufferPointer { s in
                        fase.withUnsafeBufferPointer { f in
                            vDSP_convD(b.baseAddress! + (p == 0 ? 0 : 1), 1, f.baseAddress!, 1, s.baseAddress!, 1, vDSP_Length(n), vDSP_Length(f.count))
                        }
                        var maior = 0.0
                        vDSP_maxmgvD(s.baseAddress! + primeira, 1, &maior, vDSP_Length(limite - primeira))
                        pico = max(pico, maior)
                    }
                }
            }
        }
        buffer.withUnsafeBufferPointer { b in for i in 0..<20 { historico[i] = b[n + i] } }
        vistos += validas
    }
}

/// A medição do master inteiro, a mesma no exportador e no validador: o loudness integrado no fold-down 5.1 (L, R e C do bed direto, os
/// surrounds do bed nos de trás, cada objeto pela potência constante da posição no instante, que sai dos blocos ADM; o LFE e os de cima fora) e o
/// true peak de cada um dos 22 canais e do LoRo (`L + 0,7071·C + 0,7071·Ls`, `R + 0,7071·C + 0,7071·Rs`).
final class MedicaoDoPalco {
    private let blocos: [[BlocoDoObjeto]]
    private let ignorar: [Bool]
    private let loudness: MedidorDeLoudness
    private let picos = (0..<(PalcoAtmos.totalDeCanais + 2)).map { _ in MedidorDeTruePeak() }
    private var cursores = [Int](repeating: 0, count: PalcoAtmos.totalDeObjetos)
    private var cinco: [[Double]] = []
    private var loRo: [[Double]] = []
    private var px: [Double] = []
    private var py: [Double] = []
    private var posicao = 0

    /// `ignorar[o]`: o objeto `o` é mudo e não entra na projeção (só poupa conta; o canal dele é zero).
    init(blocos: [[BlocoDoObjeto]], total: Int, ignorar: [Bool]) {
        self.blocos = blocos
        self.ignorar = ignorar
        loudness = MedidorDeLoudness(pesos: MedidorDeLoudness.pesos51, taxa: Double(PalcoAtmos.taxa), total: total)
    }

    /// Os próximos `m` quadros dos 22 canais (cada `canais[c]` com pelo menos `m` amostras).
    func adicionar(_ canais: [[Double]], _ m: Int) {
        guard m > 0 else { return }
        if cinco.isEmpty || cinco[0].count < m {
            cinco = [[Double]](repeating: [Double](repeating: 0, count: m), count: 5)
            loRo = [[Double]](repeating: [Double](repeating: 0, count: m), count: 2)
            px = [Double](repeating: 0, count: m)
            py = [Double](repeating: 0, count: m)
        }
        for i in 0..<m {
            cinco[0][i] = canais[0][i]
            cinco[1][i] = canais[1][i]
            cinco[2][i] = canais[2][i]
            cinco[3][i] = canais[4][i] + canais[6][i]
            cinco[4][i] = canais[5][i] + canais[7][i]
        }
        for o in 0..<PalcoAtmos.totalDeObjetos where !ignorar[o] {
            BlocosDoADM.posicoes(blocos[o], de: posicao, n: m, cursor: &cursores[o], x: &px, y: &py)
            let s = canais[PalcoAtmos.canaisDoBed + o]
            for i in 0..<m where s[i] != 0 {
                let wl = ((1 - px[i]) / 2).squareRoot(), wr = ((1 + px[i]) / 2).squareRoot()
                let wf = ((1 + py[i]) / 2).squareRoot(), wt = ((1 - py[i]) / 2).squareRoot()
                cinco[0][i] += wl * wf * s[i]
                cinco[1][i] += wr * wf * s[i]
                cinco[3][i] += wl * wt * s[i]
                cinco[4][i] += wr * wt * s[i]
            }
        }
        let meio = 0.5.squareRoot()
        for i in 0..<m {
            loRo[0][i] = cinco[0][i] + meio * cinco[2][i] + meio * cinco[3][i]
            loRo[1][i] = cinco[1][i] + meio * cinco[2][i] + meio * cinco[4][i]
        }
        cinco[0].withUnsafeBufferPointer { l in
            cinco[1].withUnsafeBufferPointer { r in
                cinco[2].withUnsafeBufferPointer { c in
                    cinco[3].withUnsafeBufferPointer { ls in
                        cinco[4].withUnsafeBufferPointer { rs in
                            loudness.adicionar([l.baseAddress!, r.baseAddress!, c.baseAddress!, ls.baseAddress!, rs.baseAddress!], n: m)
                        }
                    }
                }
            }
        }
        for c in 0..<PalcoAtmos.totalDeCanais { canais[c].withUnsafeBufferPointer { picos[c].adicionar($0.baseAddress!, m) } }
        for l in 0..<2 { loRo[l].withUnsafeBufferPointer { picos[PalcoAtmos.totalDeCanais + l].adicionar($0.baseAddress!, m) } }
        posicao += m
    }

    /// O loudness integrado (`nil` em silêncio ou abaixo de 0,4 s) e o maior true peak (linear).
    func finalizar() -> (lufs: Double?, truePeak: Double) {
        (loudness.integrado(), picos.map { $0.finalizar() }.max() ?? 0)
    }
}
