import Foundation

// Tarefa 48.4 (design de 10/12/2026, seções 5.3 e 5.4, Apêndice A.4): o diretor espacial. A saída é a da rede, `[6, T, 5]` (x_centro,
// spread_x, y, z, size por par e batida), e vira as 12 trajetórias dos objetos; a guarda física vem depois. Sem o `.mlmodelc`, o
// `DiretorEspacialFallback` gera a mesma saída de forma determinística, dos priors de engenharia Atmos modulados pela seção, pelo
// condicionamento e pela energia.

/// A saída do diretor: `valores[(p·T + t)·5 + k]`, com `k` = x_centro, spread_x, y, z, size.
public struct SaidaDoDiretorEspacial: Sendable, Hashable {
    public let batidas: Int
    public var valores: [Float]

    public init(batidas: Int, valores: [Float]) {
        precondition(valores.count == ContratoEspacial.totalDePares * batidas * ContratoEspacial.saidasPorPar)
        self.batidas = batidas
        self.valores = valores
    }

    public func valor(par p: Int, batida t: Int, _ k: Int) -> Double { Double(valores[(p * batidas + t) * ContratoEspacial.saidasPorPar + k]) }

    /// As 12 trajetórias, na ordem de `PalcoAtmos.nomesDosObjetos` (o L e o R de cada par).
    public var objetos: [[PosicaoNoPalco]] {
        (0..<ContratoEspacial.totalDePares).flatMap { p -> [[PosicaoNoPalco]] in
            let lados = (0..<batidas).map { t -> (PosicaoNoPalco, PosicaoNoPalco) in
                let centro = valor(par: p, batida: t, 0), abertura = valor(par: p, batida: t, 1)
                let y = valor(par: p, batida: t, 2), z = valor(par: p, batida: t, 3), tamanho = valor(par: p, batida: t, 4)
                return (PosicaoNoPalco(x: min(max(centro - abertura, -1), 1), y: y, z: z, tamanho: tamanho),
                        PosicaoNoPalco(x: min(max(centro + abertura, -1), 1), y: y, z: z, tamanho: tamanho))
            }
            return [lados.map(\.0), lados.map(\.1)]
        }
    }
}

/// O diretor espacial: a rede (`DiretorEspacialCoreML`, 48.7) ou o fallback determinístico.
public protocol DiretorEspacial: Sendable {
    /// `"espacial-atmos-v1-<sha12>"` ou `"fallback-deterministico"`, o `modelo` do `atmos.json`.
    var identificador: String { get }
    func dirigir(_ entrada: EntradaEspacial) throws -> SaidaDoDiretorEspacial
}

/// O palco determinístico: o centro das faixas do `L_prior` de cada papel, aberto pela `abertura`, erguido pela `altura`, com um balanço lento
/// pela `movimento` (cada par com a sua fase, para o palco ficar equilibrado), e o papel da seção dando a forma (o verso contido, o drop amplo, o
/// build subindo, a intro, o breque e o outro mais fundos).
public struct DiretorEspacialFallback: DiretorEspacial {
    public let identificador = "fallback-deterministico"

    /// spread_x, y, z e size de cada par, no meio das faixas do `L_prior` (design, seção 5.3, perda 6).
    static let priors: [(spread: Double, y: Double, z: Double, tamanho: Double)] = [
        (0.70, 0.40, 0.40, 0.20),  // bateria_aereos
        (0.80, 0.15, 0.35, 0.35),  // harmonia_espacial
        (0.75, 0.10, 0.45, 0.30),  // sintes_espacial
        (0.60, 0.30, 0.55, 0.15),  // chops_espacial
        (0.80, -0.25, 0.65, 0.50),  // vocal_ambiencia
        (0.70, 0.00, 0.70, 0.30),  // fx
    ]

    public init() {}

    public func dirigir(_ entrada: EntradaEspacial) throws -> SaidaDoDiretorEspacial {
        let t = entrada.batidas, k = ContratoEspacial.saidasPorPar
        var valores = [Float](repeating: 0, count: ContratoEspacial.totalDePares * t * k)
        for (p, prior) in Self.priors.enumerated() {
            let periodo = p % 2 == 0 ? 16.0 : 32.0
            let fase = Double(p) * Double.pi / 3
            let sobe = p == 2 || p == 5  // sintes e fx sobem no build
            for b in 0..<t {
                let abertura = entrada.abertura(b), movimento = entrada.movimento(b), altura = entrada.altura(b)
                let u = entrada.progresso(b)
                let energia = Double(entrada.feature(slot: 3 + p, batida: b, 8))
                let (largura, dy, dz, dTamanho): (Double, Double, Double, Double) = switch entrada.papeis[b] {
                case .intro: (0.90, -0.15, 0.05, 0.05)
                case .verso: (0.80, 0.10, -0.05, -0.05)
                case .build: (0.90 + 0.20 * u, 0, (sobe ? 0.25 : 0.10) * u, 0)
                case .drop: (1.15, -0.05, 0.05, 0.05)
                case .breque: (1.00, -0.25, 0.10, 0.10)
                case .outro: (0.90, -0.20, 0.05, 0.05)
                }
                let amplitude = 0.25 * movimento * (entrada.papeis[b] == .drop ? 1.5 : 1)
                let angulo = 2 * Double.pi * Double(b) / periodo + fase
                let centro = min(max(amplitude * sin(angulo), -0.85), 0.85)
                let spread = min(max(prior.spread * largura * (0.55 + 0.9 * abertura) * (0.8 + 0.2 * energia), 0.05), 1)
                let y = min(max(prior.y + dy - 0.3 * (abertura - 0.5) + 0.1 * movimento * sin(angulo / 2), -1), 1)
                let z = min(max((prior.z + dz) * (0.4 + 1.2 * altura), 0), 1)
                let tamanho = min(max(prior.tamanho + dTamanho + 0.1 * (abertura - 0.5), 0), GuardaFisicaEspacial.tamanhoMaximo)
                let base = (p * t + b) * k
                valores[base] = Float(centro)
                valores[base + 1] = Float(spread)
                valores[base + 2] = Float(y)
                valores[base + 3] = Float(z)
                valores[base + 4] = Float(tamanho)
            }
        }
        return SaidaDoDiretorEspacial(batidas: t, valores: valores)
    }
}

/// O que a guarda mudou.
public struct RelatorioDaGuarda: Sendable, Hashable {
    /// Batidas em que o passo foi encurtado para `Δ`, somadas sobre os objetos.
    public var passosEncurtados = 0
    /// Pontos empurrados para fora da zona vocal (pelo ponto ou pelo segmento), somados sobre os objetos.
    public var empurroesDaVoz = 0
    /// `[objeto][batida]`: a zona vocal mexeu nesta posição (o passo até ela pode passar de `Δ`).
    public var empurrados: [[Bool]] = []
}

/// A guarda física (design, seção 5.3, e Apêndice A.5), por objeto e batida a batida: o clamp do ADM, o passo máximo fora das bordas de seção
/// e a zona vocal com margem, pelo ponto e pelo segmento que o renderizador toca. A zona vence o passo máximo.
public enum GuardaFisicaEspacial {
    public static let tamanhoMaximo = 0.65
    /// A margem da zona vocal: maior que o limiar de fusão dos blocos, para o bloco tocado (a 0,005 da batida) nunca cair no cone.
    public static let margem = 0.01
    public static let zonaX = 0.25, zonaY = 0.7, zonaZ = 0.25

    public static func passoMaximo(movimento: Double) -> Double { 0.20 + 0.35 * movimento }

    /// O cone frontal da voz, sem margem (`margem` 0) ou com ela.
    public static func naZona(_ p: PosicaoNoPalco, margem m: Double = margem) -> Bool {
        abs(p.x) < zonaX + m && p.y > zonaY - m && p.z < zonaZ + m
    }

    /// O segmento de `a` a `b` passa pela zona com margem (as três faixas abertas se cruzam num trecho de `[0, 1]`).
    static func segmentoCruzaAZona(_ a: PosicaoNoPalco, _ b: PosicaoNoPalco) -> Bool {
        var de = 0.0, ate = 1.0
        func restringir(_ p0: Double, _ p1: Double, _ minimo: Double, _ maximo: Double) -> Bool {
            let d = p1 - p0
            if abs(d) < 1e-15 { return p0 > minimo && p0 < maximo }
            var t0 = (minimo - p0) / d, t1 = (maximo - p0) / d
            if t0 > t1 { swap(&t0, &t1) }
            de = max(de, t0)
            ate = min(ate, t1)
            return de < ate
        }
        return restringir(a.x, b.x, -(zonaX + margem), zonaX + margem) && restringir(a.y, b.y, zonaY - margem, .infinity)
            && restringir(a.z, b.z, -.infinity, zonaZ + margem)
    }

    public static func aplicar(_ objetos: [[PosicaoNoPalco]], entrada: EntradaEspacial) -> (objetos: [[PosicaoNoPalco]], relatorio: RelatorioDaGuarda) {
        var relatorio = RelatorioDaGuarda()
        relatorio.empurrados = objetos.map { [Bool](repeating: false, count: $0.count) }
        var saida: [[PosicaoNoPalco]] = []
        for (o, trajetoria) in objetos.enumerated() {
            var guardada: [PosicaoNoPalco] = []
            guardada.reserveCapacity(trajetoria.count)
            for (t, bruta) in trajetoria.enumerated() {
                var q = bruta.limitada
                q.tamanho = min(q.tamanho, tamanhoMaximo)
                // o passo máximo, fora das bordas de seção
                if t > 0 && !entrada.abreSecao(t) {
                    let anterior = guardada[t - 1]
                    let delta = passoMaximo(movimento: entrada.movimento(t))
                    let dx = q.x - anterior.x, dy = q.y - anterior.y, dz = q.z - anterior.z
                    let norma = (dx * dx + dy * dy + dz * dz).squareRoot()
                    if norma > delta {
                        let f = delta / norma
                        q.x = anterior.x + dx * f
                        q.y = anterior.y + dy * f
                        q.z = anterior.z + dz * f
                        relatorio.passosEncurtados += 1
                    }
                    q.tamanho = min(max(q.tamanho, anterior.tamanho - delta), anterior.tamanho + delta)
                }
                // a zona vocal: o ponto sai pelo eixo mais curto; o segmento desde a batida anterior sobe para fora dela
                if entrada.vozAtiva(t) {
                    if naZona(q) {
                        let paraX = zonaX + margem - abs(q.x), paraY = q.y - (zonaY - margem), paraZ = zonaZ + margem - q.z
                        if paraX <= paraY && paraX <= paraZ {
                            q.x = q.x < 0 ? -(zonaX + margem) : zonaX + margem
                        } else if paraY <= paraZ {
                            q.y = zonaY - margem
                        } else {
                            q.z = zonaZ + margem
                        }
                        relatorio.empurroesDaVoz += 1
                        relatorio.empurrados[o][t] = true
                    }
                    if t > 0 && segmentoCruzaAZona(guardada[t - 1], q) {
                        q.z = max(q.z, zonaZ + margem)
                        if guardada[t - 1].z < zonaZ + margem {
                            guardada[t - 1].z = zonaZ + margem
                            relatorio.empurrados[o][t - 1] = true
                        }
                        relatorio.empurroesDaVoz += 1
                        relatorio.empurrados[o][t] = true
                    }
                }
                guardada.append(q)
            }
            saida.append(guardada)
        }
        return (saida, relatorio)
    }
}
