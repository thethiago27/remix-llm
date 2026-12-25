import Foundation
import Testing
@testable import RemixCore

// Tarefa 48.4 (design de 10/12/2026, seções 5.3–5.5 e Apêndice A): as features espaciais contra uma segunda implementação do contrato, escrita
// aqui direto do texto (com uma FFT recursiva própria, sem o vDSP), nos casos de canto que o Apêndice A fixa; o fallback determinístico; a guarda,
// com as três propriedades juntas e a zona vocal conferida no caminho que o renderizador toca; as métricas; o sidecar; e o `MasterAtmos` de ponta a
// ponta sem pesos instalados (o "fallback gracioso" da seção 6).

// MARK: Sinais

private struct Ruido {
    var estado: UInt64
    mutating func proximo() -> Double {
        estado = estado &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(estado >> 11) * 0x1p-53 * 2 - 1
    }
}

private func audio(_ canais: Int, _ n: Int, _ valor: (Int, Int) -> Double) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais, amostras: n, taxa: 44_100) { c, b in for i in 0..<n { b[i] = Float(valor(c, i)) } }
}

private func seno(_ f: Double, _ i: Int) -> Double { sin(2 * Double.pi * f * Double(i) / 44_100) }

// MARK: A segunda implementação do contrato (Apêndice A.3)

/// DFT de 2048 pontos por uma FFT recursiva de raiz 2, em Double.
private func fft(_ re: [Double], _ im: [Double]) -> ([Double], [Double]) {
    let n = re.count
    if n == 1 { return (re, im) }
    let pares = stride(from: 0, to: n, by: 2), impares = stride(from: 1, to: n, by: 2)
    let (pr, pi) = fft(pares.map { re[$0] }, pares.map { im[$0] })
    let (ir, ii) = fft(impares.map { re[$0] }, impares.map { im[$0] })
    var sr = [Double](repeating: 0, count: n), si = sr
    for k in 0..<(n / 2) {
        let a = -2 * Double.pi * Double(k) / Double(n)
        let (c, s) = (cos(a), sin(a))
        let tr = c * ir[k] - s * ii[k], ti = c * ii[k] + s * ir[k]
        sr[k] = pr[k] + tr
        si[k] = pi[k] + ti
        sr[k + n / 2] = pr[k] - tr
        si[k + n / 2] = pi[k] - ti
    }
    return (sr, si)
}

/// As 16 features de sinal da batida `[a, b)` do par `l`, `r` (com `total` amostras reais), lidas direto do Apêndice A.3.
private func referencia(_ l: [Double], _ r: [Double], _ a: Int, _ b: Int) -> [Double] {
    let total = l.count, n = 2048, m = b - a
    func amostra(_ x: [Double], _ i: Int) -> Double { i < b && i < total ? x[i] : 0 }
    var v = [Double](repeating: 0, count: 16)
    var sll = 0.0, srr = 0.0, slr = 0.0, smm = 0.0, sdd = 0.0, pico = 0.0
    for i in a..<b {
        let x = amostra(l, i), y = amostra(r, i)
        sll += x * x; srr += y * y; slr += x * y
        smm += (x + y) * (x + y) / 4; sdd += (x - y) * (x - y) / 4
        pico = max(pico, abs(x), abs(y))
    }
    let ms = (sll + srr) / Double(2 * m), db = 10 * log10(ms + 1e-12)
    v[8] = min(max((db + 60) / 60, 0), 1)
    v[9] = 1 / (1 + exp(-(db + 48) / 6))
    v[10] = min(max((20 * log10(pico + 1e-6) - db) / 30, 0), 1)
    v[14] = sdd / (smm + sdd + 1e-12)
    v[15] = ((sll * srr < 1e-24 ? 0 : slr / (sll * srr).squareRoot()) + 1) / 2
    let quadros = m >= n ? 1 + (m - n) / 1024 : 1
    let janela = (0..<n).map { 0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n)) }
    var media = [Double](repeating: 0, count: 1025)
    var anterior: [Double] = []
    var fluxo = 0.0
    for j in 0..<quadros {
        let x = (0..<n).map { i in janela[i] * (amostra(l, a + 1024 * j + i) + amostra(r, a + 1024 * j + i)) / 2 }
        let (re, im) = fft(x, [Double](repeating: 0, count: n))
        let amplitude = (0...1024).map { (re[$0] * re[$0] + im[$0] * im[$0]).squareRoot() }
        for k in 0...1024 { media[k] += amplitude[k] * amplitude[k] / Double(quadros) }
        if j > 0 { fluxo += zip(amplitude, anterior).reduce(0) { $0 + max(0, $1.0 - $1.1) } / (amplitude.reduce(0, +) + 1e-9) }
        anterior = amplitude
    }
    let limites: [Double] = [0, 80, 160, 350, 800, 2000, 4500, 9000, .infinity]
    let f = (0...1024).map { Double($0) * 44_100 / 2048 }
    let c = (0...1024).map { $0 == 0 || $0 == 1024 ? 1.0 : 2.0 }
    for banda in 0..<8 {
        let ms = (0...1024).filter { f[$0] >= limites[banda] && f[$0] < limites[banda + 1] }.reduce(0) { $0 + c[$1] * media[$1] } / (2048 * 768)
        v[banda] = min(max((10 * log10(ms + 1e-12) + 60) / 60, 0), 1)
    }
    v[11] = quadros > 1 ? fluxo / Double(quadros - 1) : 0
    if (0...1024).reduce(0, { $0 + c[$1] * media[$1] }) / (2048 * 768) >= 1e-12 {
        let centroide = (0...1024).reduce(0) { $0 + f[$1] * media[$1] } / media.reduce(0, +)
        v[12] = min(max(log(max(centroide, 20) / 20) / log(1000), 0), 1)
        let miolo = media[1..<1024]
        v[13] = min(max(exp(miolo.reduce(0) { $0 + log($1 + 1e-20) } / 1023) / (miolo.reduce(0, +) / 1023 + 1e-20), 0), 1)
    }
    return v
}

private let condicaoPadrao = EspacialResolvido(abertura: 0.6, movimento: 0.5, altura: 0.5)

/// Uma entrada com `t` batidas de `tamanho` amostras, numa seção só (ou nas dadas), com os buses dados.
private func entrada(_ buses: [String: AudioNativo] = [:], batidas t: Int, tamanho: Int = 22_050,
                     secoes: [SecaoDasFeatures]? = nil) throws -> EntradaEspacial {
    try ExtratorDeFeaturesEspaciais.extrair(buses: buses, fronteiras: (0...t).map { $0 * tamanho },
                                            secoes: secoes ?? [SecaoDasFeatures(batidas: t, papel: .verso, espacial: condicaoPadrao)],
                                            kitDenso: false)
}

@Suite("O palco Atmos: features, diretor, guarda, métricas e sidecar (tarefa 48.4)", .serialized)
struct EspacialAtmosTests {
    // MARK: As batidas e as features

    @Test("as fronteiras das batidas são as da grade do motor: compasso 0 na amostra 0, meio para par")
    func fronteiras() {
        let a = ContratoEspacial.fronteiras(bpm: 120, totalCompassos: 2)
        #expect(a.count == 9 && a[0] == 0 && a[1] == 22_050 && a[4] == 88_200 && a[8] == 176_400)
        let b = ContratoEspacial.fronteiras(bpm: 127.3, totalCompassos: 3)
        for (t, v) in b.enumerated() { #expect(v == Int((Double(t) / 4 * 240.0 / 127.3 * 44_100).rounded(.toNearestOrEven))) }
    }

    @Test("as 24 features batem com uma segunda implementação do Apêndice A (FFT própria) nos casos de canto: silêncio, ausente, mono, só um lado, polaridade invertida, batida curta e batida depois do fim")
    func featuresContraOContrato() throws {
        let n = 15_000
        var ruido = Ruido(estado: 4_848)
        let tabela = (0..<(2 * n)).map { _ in ruido.proximo() }
        var buses: [String: AudioNativo] = [:]
        buses["bateria_chao"] = try audio(2, n) { c, i in 0.3 * tabela[c * n + i] + 0.4 * seno(c == 0 ? 220 : 330, i) }
        buses["vocal_seco"] = try audio(1, n) { _, i in 0.5 * seno(440, i) + 0.05 * tabela[i] }  // mono: L == R
        buses["bateria_aereos"] = try audio(2, n) { c, i in c == 0 ? 0.6 * tabela[i] : 0 }  // só um lado
        buses["harmonia_espacial"] = try audio(2, n) { c, i in (c == 0 ? 1 : -1) * 0.4 * seno(1_000, i) }  // polaridade invertida
        buses["sintes_espacial"] = try audio(2, n) { _, _ in 0 }  // silêncio presente
        buses["chops_espacial"] = try audio(2, n) { c, i in (2_500..<3_000).contains(i) ? 0.8 * tabela[c * n + i] : 0 }  // um estalo no meio da batida 0
        buses["fx"] = try audio(2, 9_000) { c, i in 0.2 + 0.1 * tabela[c * n + i] }  // mais curto, com DC
        // baixo_espacial e vocal_ambiencia ausentes
        let fronteiras = [0, 4_096, 5_596, 9_000, 13_000, 20_000]  // a batida 1 é curta; a 4 passa do fim
        let secoes = [SecaoDasFeatures(batidas: 2, papel: .intro, espacial: EspacialResolvido(abertura: 0.3, movimento: 0.4, altura: 0.5)),
                      SecaoDasFeatures(batidas: 3, papel: .drop, espacial: EspacialResolvido(abertura: 0.9, movimento: 0.8, altura: 0.7))]
        let e = try ExtratorDeFeaturesEspaciais.extrair(buses: buses, fronteiras: fronteiras, secoes: secoes, kitDenso: true)
        #expect(e.batidas == 5 && e.slots.count == 9 * 5 * 24 && e.condicao.count == 20 && e.mascara == [1, 1, 1, 1, 1])
        var maior = 0.0
        for (s, nome) in ContratoEspacial.slots.enumerated() {
            let (l, r): ([Double], [Double])
            if let bus = buses[nome] {
                l = bus.comCanal(0) { $0.map(Double.init) }
                r = bus.comCanal(min(1, bus.canais - 1)) { $0.map(Double.init) }
            } else {
                (l, r) = ([], [])
            }
            for t in 0..<5 {
                let esperado = referencia(l, r, fronteiras[t], fronteiras[t + 1])
                for f in 0..<16 {
                    let erro = abs(Double(e.feature(slot: s, batida: t, f)) - esperado[f])
                    maior = max(maior, erro)
                    #expect(erro < 2e-6, "slot \(nome), batida \(t), feature \(f): \(e.feature(slot: s, batida: t, f)) contra \(esperado[f])")
                }
            }
        }
        print("ESPACIAL: maior diferença contra a segunda implementação: \(maior)")
        // os casos de canto, pelo valor
        let silencio = [Float](AnalisadorDeBatidas.doSilencio.prefix(16).map(Float.init))
        for (slot, nome) in [(1, "ausente"), (5, "silêncio presente"), (7, "ausente")] {
            for t in 0..<5 { #expect((0..<16).map { e.feature(slot: slot, batida: t, $0) } == silencio, "\(nome), batida \(t)") }
        }
        #expect((0..<16).map { e.feature(slot: 6, batida: 4, $0) } == silencio)  // depois do fim
        #expect(e.feature(slot: 2, batida: 0, 14) == 0 && e.feature(slot: 2, batida: 0, 15) == 1)  // mono
        #expect(abs(e.feature(slot: 3, batida: 0, 14) - 0.5) < 1e-6 && e.feature(slot: 3, batida: 0, 15) == 0.5)  // só um lado
        #expect(abs(e.feature(slot: 4, batida: 0, 14) - 1) < 1e-6 && abs(e.feature(slot: 4, batida: 0, 15)) < 1e-6)  // polaridade invertida
        #expect(e.feature(slot: 0, batida: 1, 11) == 0)  // batida curta: um quadro, sem fluxo
        #expect(e.feature(slot: 6, batida: 0, 11) > 0.1)  // o estalo dá fluxo
        // a seção e a condição
        let contexto = (0..<5).map { t in (16..<24).map { e.feature(slot: 4, batida: t, $0) } }
        #expect(contexto[0] == [0, 1, 1, 0, 0, 0, 0, 0] && contexto[1] == [1, 0, 1, 0, 0, 0, 0, 0])
        #expect(contexto[2] == [0, 1, 0, 0, 0, 1, 0, 0] && contexto[3] == [0.5, 0, 0, 0, 0, 1, 0, 0] && contexto[4] == [1, 0, 0, 0, 0, 1, 0, 0])
        #expect(e.condicao == [0.3, 0.4, 0.5, 1, 0.3, 0.4, 0.5, 1, 0.9, 0.8, 0.7, 1, 0.9, 0.8, 0.7, 1, 0.9, 0.8, 0.7, 1].map(Float.init))
        #expect((0..<5).map(e.abreSecao) == [true, false, true, false, false])
    }

    @Test("um seno de 1 kHz de amplitude 1 nos dois lados: −3,01 dB na banda de 800–2000 Hz e na energia, nada nas outras bandas, largura 0, correlação 1, centroide em 1 kHz")
    func senoConhecido() throws {
        let e = try entrada(["harmonia_espacial": try audio(2, 22_050) { _, i in seno(1_000, i) }], batidas: 1)
        let esperado = (-3.0103 + 60) / 60
        #expect(abs(Double(e.feature(slot: 4, batida: 0, 4)) - esperado) < 1e-3)
        #expect(abs(Double(e.feature(slot: 4, batida: 0, 8)) - esperado) < 1e-4)
        for banda in [0, 1, 2, 6, 7] { #expect(e.feature(slot: 4, batida: 0, banda) < 0.1, "banda \(banda)") }
        #expect(e.feature(slot: 4, batida: 0, 14) < 1e-6 && abs(e.feature(slot: 4, batida: 0, 15) - 1) < 1e-6)
        #expect(abs(Double(e.feature(slot: 4, batida: 0, 12)) - log(1_000.0 / 20) / log(1_000)) < 0.01)
        #expect(e.feature(slot: 4, batida: 0, 13) < 0.01)  // tonal
        #expect(abs(e.energiaDB[4][0] + 3.0103) < 1e-3)
        #expect(throws: ErroDoExtratorEspacial.self) {
            try ExtratorDeFeaturesEspaciais.extrair(buses: ["fx": try AudioNativo.construir(canais: 2, amostras: 10, taxa: 48_000) { _, _ in }],
                                                    fronteiras: [0, 100], secoes: [SecaoDasFeatures(batidas: 1, papel: .verso, espacial: condicaoPadrao)],
                                                    kitDenso: false)
        }
    }

    @Test("o plano dá as seções, os papéis e o espacial resolvido: o nome manda, a virada é build, o break é breque, uma seção sem papel com filtro_abrindo sobe")
    func secoesDoPlano() throws {
        func secao(_ nome: String, fx: [Efeito] = [], espacial: EspacialDoPlano? = nil) -> SecaoDoPlano {
            var s = SecaoDoPlano(nome: nome, compassos: 1)
            s.fx = fx
            s.espacial = espacial
            return s
        }
        var plano = Plano(bpm: 128, secoes: [secao("intro"), secao("verso 1"), secao("virada"), secao("drop", espacial: EspacialDoPlano(abertura: 0.95)),
                                             secao("break"), secao("respiro", fx: [.filtroAbrindo]), secao("respiro"), secao("outro")])
        plano.kit = .funk
        plano.espacial = EspacialDoPlano(altura: 0.2)
        let e = try ExtratorDeFeaturesEspaciais.extrair(buses: [:], plano: plano)
        #expect(e.batidas == 32 && e.fronteiras == ContratoEspacial.fronteiras(bpm: 128, totalCompassos: 8))
        #expect(stride(from: 0, to: 32, by: 4).map { e.papeis[$0] } == [.intro, .verso, .build, .drop, .breque, .build, .verso, .outro])
        #expect(abs(e.abertura(12) - 0.95) < 1e-6 && abs(e.abertura(0) - 0.55) < 1e-6 && abs(e.altura(0) - 0.2) < 1e-6)
        #expect(abs(e.movimento(0) - 0.4) < 1e-6 && e.kitDenso(0))
        #expect((0..<32).map(e.abreSecao) == (0..<32).map { $0 % 4 == 0 })
        #expect((0..<4).map(e.progresso).map { ($0 * 3).rounded() } == [0, 1, 2, 3])
    }

    // MARK: O diretor

    @Test("o fallback é determinístico, fica nas faixas da saída da rede, abre com a abertura, sobe com a altura e leva o fx para cima no build")
    func fallback() throws {
        func media(_ abertura: Double, _ altura: Double, papel: PapelEspacial = .verso) throws -> (spread: Double, z: Double, saida: SaidaDoDiretorEspacial) {
            let e = try entrada(batidas: 32, tamanho: 2_000,
                                secoes: [SecaoDasFeatures(batidas: 32, papel: papel, espacial: EspacialResolvido(abertura: abertura, movimento: 0.5, altura: altura))])
            let s = try DiretorEspacialFallback().dirigir(e)
            #expect(try DiretorEspacialFallback().dirigir(e) == s)
            var spread = 0.0, z = 0.0
            for p in 0..<6 {
                for t in 0..<32 {
                    let v = (0..<5).map { s.valor(par: p, batida: t, $0) }
                    #expect(abs(v[0]) <= 0.85 + 1e-6 && v[1] >= 0.05 - 1e-6 && v[1] <= 1 + 1e-6 && abs(v[2]) <= 1 && (0...1).contains(v[3]))
                    #expect((0...0.65 + 1e-6).contains(v[4]))
                    spread += v[1]
                    z += v[3]
                }
            }
            return (spread / 192, z / 192, s)
        }
        let fechado = try media(0.2, 0.5), aberto = try media(0.9, 0.5), baixo = try media(0.5, 0.1), alto = try media(0.5, 0.9)
        print("ESPACIAL: spread \(fechado.spread) → \(aberto.spread) com a abertura; z \(baixo.z) → \(alto.z) com a altura")
        #expect(aberto.spread > fechado.spread + 0.2)
        #expect(alto.z > baixo.z + 0.2)
        let build = try media(0.5, 0.5, papel: .build).saida
        #expect(build.valor(par: 5, batida: 31, 3) > build.valor(par: 5, batida: 0, 3) + 0.1)  // o fx sobe
        // os objetos: L à esquerda do R, mesmo y, z e tamanho no par
        let objetos = aberto.saida.objetos
        #expect(objetos.count == 12 && objetos.allSatisfy { $0.count == 32 })
        for p in 0..<6 {
            for t in 0..<32 {
                let (l, r) = (objetos[2 * p][t], objetos[2 * p + 1][t])
                #expect(l.x < r.x && l.y == r.y && l.z == r.z && l.tamanho == r.tamanho)
            }
        }
    }

    // MARK: A guarda

    @Test("a guarda: o clamp, o passo máximo fora das bordas de seção e a zona vocal vazia, também no caminho que o renderizador toca entre as batidas")
    func guarda() throws {
        let t = 40, tamanho = 4_410
        // a voz ativa na batida 0 (sem segmento antes: só o empurrão do ponto) e nas batidas 10–29 (−3 dB), muda no resto
        let ativa = { (b: Int) in b == 0 || (10..<30).contains(b) }
        let voz = try audio(2, t * tamanho) { _, i in ativa(i / tamanho) ? seno(300, i) : 0 }
        let e = try entrada(["vocal_seco": voz], batidas: t, tamanho: tamanho,
                            secoes: [SecaoDasFeatures(batidas: 20, papel: .verso, espacial: EspacialResolvido(abertura: 0.5, movimento: 0.2, altura: 0.5)),
                                     SecaoDasFeatures(batidas: 20, papel: .drop, espacial: EspacialResolvido(abertura: 0.5, movimento: 0.9, altura: 0.5))])
        #expect((0..<t).map(e.vozAtiva) == (0..<t).map(ativa))
        var ruido = Ruido(estado: 77)
        var objetos = (0..<12).map { _ in
            (0..<t).map { _ in PosicaoNoPalco(x: 1.4 * ruido.proximo(), y: 1.4 * ruido.proximo(), z: 0.6 + 0.7 * ruido.proximo(), tamanho: ruido.proximo()) }
        }
        // o contraexemplo do segmento: os dois pontos fora do cone, o caminho entre eles dentro
        objetos[0] = (0..<t).map { b in PosicaoNoPalco(x: b % 2 == 0 ? -0.3 : 0.3, y: 0.8, z: 0.1, tamanho: 0.1) }
        // um objeto parado dentro do cone o tempo todo
        objetos[1] = [PosicaoNoPalco](repeating: PosicaoNoPalco(x: 0.05, y: 0.95, z: 0.05, tamanho: 0.2), count: t)
        // um objeto que entra logo abaixo do teto do cone sem a voz (um bloco novo na batida 8; a 9, a 0,001 dele, é fundida) e fica lá quando a
        // voz chega na 10: sem a margem, o empurrão e a subida do segmento (2 milésimos) seriam fundidos no bloco da batida 8, dentro do cone
        objetos[2] = (0..<t).map { b in
            b < 8 ? PosicaoNoPalco(x: 0.05, y: 0.99, z: 0.3, tamanho: 0.1) : PosicaoNoPalco(x: 0, y: 0.99, z: b == 9 ? 0.249 : 0.248, tamanho: 0.1)
        }
        let (guardados, relatorio) = GuardaFisicaEspacial.aplicar(objetos, entrada: e)
        print("ESPACIAL: guarda com \(relatorio.passosEncurtados) passos encurtados e \(relatorio.empurroesDaVoz) empurrões")
        #expect(relatorio.passosEncurtados > 0 && relatorio.empurroesDaVoz > 0)
        for (o, trajetoria) in guardados.enumerated() {
            for (b, p) in trajetoria.enumerated() {
                #expect((-1...1).contains(p.x) && (-1...1).contains(p.y) && (0...1).contains(p.z) && (0...0.65).contains(p.tamanho))
                if e.vozAtiva(b) { #expect(!GuardaFisicaEspacial.naZona(p), "objeto \(o), batida \(b): \(p)") }
                guard b > 0, !e.abreSecao(b), !relatorio.empurrados[o][b], !relatorio.empurrados[o][b - 1] else { continue }
                let q = trajetoria[b - 1], delta = GuardaFisicaEspacial.passoMaximo(movimento: e.movimento(b))
                let passo = ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y) + (p.z - q.z) * (p.z - q.z)).squareRoot()
                #expect(passo <= delta + 1e-9 && abs(p.tamanho - q.tamanho) <= delta + 1e-9, "objeto \(o), batida \(b): passo \(passo) > \(delta)")
            }
        }
        // o caminho tocado: os blocos do ADM (a mesma lista do axml e da medição), amostra a amostra nas batidas com a voz
        let cena = CenaEspacialAtmos(inicioDasBatidasS: e.inicioDasBatidasS, abreSecao: (0..<t).map(e.abreSecao), objetos: guardados)
        let total = Int((Double(t * tamanho) * 48_000 / 44_100).rounded())
        let blocos = BlocosDoADM.blocos(cena, total: total, mudos: [Bool](repeating: false, count: 12))
        let inicio48 = BlocosDoADM.batidas(cena, total: total).map(\.amostra) + [total]
        var conferidas = 0
        for (o, lista) in blocos.enumerated() {
            for b in 0..<t where e.vozAtiva(b) {
                for amostra in stride(from: inicio48[b], to: inicio48[b + 1], by: 7) {
                    let p = posicaoTocada(lista, amostra)
                    conferidas += 1
                    if GuardaFisicaEspacial.naZona(p, margem: 0) {
                        Issue.record("objeto \(o) no cone da voz na amostra \(amostra) (batida \(b)): \(p)")
                        break
                    }
                }
            }
        }
        #expect(conferidas > 100_000)
        // sem a voz, a guarda deixa o cone em paz
        #expect(guardados[1][5] == PosicaoNoPalco(x: 0.05, y: 0.95, z: 0.05, tamanho: 0.2))
        #expect(guardados[2][5] == PosicaoNoPalco(x: 0.05, y: 0.99, z: 0.3, tamanho: 0.1) && guardados[2][8].z == 0.248)
    }

    // MARK: As métricas

    @Test("as métricas: tudo em cima da voz não desmascara nada, tudo longe desmascara quase tudo; o palco todo de um lado desequilibra; a distância classifica")
    func metricas() throws {
        let t = 8
        var buses: [String: AudioNativo] = [:]
        for nome in ContratoEspacial.slots where nome != "bateria_chao" && nome != "baixo_espacial" {
            buses[nome] = try audio(2, t * 4_410) { _, i in 0.3 * seno(1_500, i) + 0.2 * seno(3_000, i) }
        }
        let e = try entrada(buses, batidas: t, tamanho: 4_410)
        func todos(_ p: PosicaoNoPalco) -> [[PosicaoNoPalco]] { [[PosicaoNoPalco]](repeating: [PosicaoNoPalco](repeating: p, count: t), count: 12) }
        let naVoz = MetricasEspaciais.calcular(entrada: e, objetos: todos(PosicaoNoPalco(x: 0, y: 1, z: 0)), nomesDasSecoes: ["verso"])
        let longe = MetricasEspaciais.calcular(entrada: e, objetos: todos(PosicaoNoPalco(x: 1, y: -1, z: 1, tamanho: 0.4)), nomesDasSecoes: ["verso"])
        print("ESPACIAL: desmascaramento \(String(describing: naVoz.desmascaramentoVocalMedio)) em cima da voz, \(String(describing: longe.desmascaramentoVocalMedio)) longe")
        #expect(try #require(naVoz.desmascaramentoVocalMedio) < 1e-9)
        #expect(try #require(longe.desmascaramentoVocalMedio) > 0.999)
        // de um lado só: 6 pares com a mesma energia em x = +1 e 7 slots com energia (a voz no bed, em x = 0)
        let energia = Double(e.feature(slot: 3, batida: 0, 8))
        #expect(abs(longe.desequilibrioLRMedio - 6 * energia / (7 * energia)) < 1e-6)
        #expect(naVoz.desequilibrioLRMedio < 1e-12)
        #expect(longe.distanciaPorObjeto.allSatisfy { $0.classe == "far" } && naVoz.distanciaPorObjeto.allSatisfy { $0.classe == "far" && $0.distancia == 1 })
        let meio = MetricasEspaciais.calcular(entrada: e, objetos: todos(PosicaoNoPalco(x: 0, y: 0.7, z: 0, tamanho: 0.2)), nomesDasSecoes: ["verso"])
        #expect(meio.distanciaPorObjeto.allSatisfy { $0.classe == "mid" })  // 0,7 − 0,1
        #expect(longe.alturaMediaPorObjeto == [Double](repeating: 1, count: 12))
        #expect(longe.resumoPorSecao.count == 1 && longe.resumoPorSecao[0].batidas == t && longe.resumoPorSecao[0].nome == "verso")
        // sem a voz, sem desmascaramento
        let semVoz = MetricasEspaciais.calcular(entrada: try entrada(batidas: 4, tamanho: 4_410), objetos: [[PosicaoNoPalco]](repeating: [PosicaoNoPalco](repeating: PosicaoNoPalco(x: 0, y: 0, z: 0), count: 4), count: 12),
                                                nomesDasSecoes: ["intro"])
        #expect(semVoz.desmascaramentoVocalMedio == nil && semVoz.distanciaPorObjeto.allSatisfy { $0.classe == "near" })
    }

    // MARK: O sidecar e o master inteiro

    @Test("o atmos_features.bin volta igual pelo leitor, e um arquivo truncado é recusado")
    func sidecar() throws {
        let e = try entrada(["fx": try audio(2, 30_000) { c, i in 0.3 * seno(500 + 200 * Double(c), i) }], batidas: 3, tamanho: 10_000)
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("sidecar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        let url = pasta.appendingPathComponent("atmos_features.bin")
        let dados = SidecarDeFeaturesEspaciais.dados(e)
        #expect(dados.count == 28 + 16 * 4 + 4 * (9 * 3 * 24 + 3 * 4 + 3))
        try dados.write(to: url)
        let lido = try SidecarDeFeaturesEspaciais.ler(url)
        #expect(lido.batidas == 3 && lido.taxa == 44_100 && lido.fronteiras == e.fronteiras && lido.slots == e.slots)
        #expect(lido.condicao == e.condicao && lido.mascara == e.mascara && lido.segundos == e.fronteiras.map { Double($0) / 44_100 })
        try dados.prefix(dados.count - 1).write(to: url)
        #expect(throws: ErroDoExportadorAtmos.self) { try SidecarDeFeaturesEspaciais.ler(url) }
    }

    @Test("sem pesos instalados, o master sai válido pelo fallback: o atmos_adm.wav passa no validador estrito, o atmos.json traz o aviso, o modelo e o motivo do limite, e o sidecar volta igual")
    func fallbackGracioso() throws {
        var plano = Plano(bpm: 160, secoes: ["intro", "verso", "build", "drop"].map { SecaoDoPlano(nome: $0, compassos: 1) })
        plano.espacial = EspacialDoPlano(abertura: 0.8)
        let n = Int(6.5 * 44_100)  // os 4 compassos e meio segundo de cauda
        var ruido = Ruido(estado: 160)
        var buses: [String: AudioNativo] = [:]
        for (k, nome) in ContratoEspacial.slots.enumerated() {
            let tabela = (0..<(2 * n)).map { _ in ruido.proximo() }
            buses[nome] = try audio(2, n) { c, i in 0.2 * seno(110 * Double(k + 1), i) + 0.05 * tabela[c * n + i] }
        }
        let pasta = FileManager.default.temporaryDirectory.appendingPathComponent("master-atmos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: pasta) }
        var opcoes = OpcoesDoExportadorAtmos()
        opcoes.dataDeOrigem = Date(timeIntervalSince1970: 1_797_000_000)
        let r = try MasterAtmos.exportar(buses: buses, plano: plano, diretor: nil, pasta: pasta, opcoes: opcoes)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: pasta.path)) == ["atmos_adm.wav", "atmos.json", "atmos_features.bin"])
        #expect(r.modelo == "fallback-deterministico" && r.avisos == [MasterAtmos.avisoDoFallback])
        // um master de verdade para `tools/treino-espacial/adm_ref.py --conferir`: REMIX_ESPACIAL_COPIAR_PARA=<pasta> swift test --filter fallbackGracioso
        if let copia = ProcessInfo.processInfo.environment["REMIX_ESPACIAL_COPIAR_PARA"] {
            let destino = URL(fileURLWithPath: copia)
            try? FileManager.default.removeItem(at: destino)
            try FileManager.default.copyItem(at: pasta, to: destino)
        }

        let texto = try String(contentsOf: pasta.appendingPathComponent("atmos.json"), encoding: .utf8)
        guard case .objeto(let json) = try LeitorJSON.ler(texto) else { Issue.record("atmos.json sem objeto"); return }
        #expect(json["modelo"] == .texto("fallback-deterministico"))
        #expect(json["avisos"] == .lista([.texto(MasterAtmos.avisoDoFallback)]))
        #expect(json["taxa"] == .inteiro(48_000) && json["bits"] == .inteiro(24) && json["canais"] == .inteiro(22) && json["batidas"] == .inteiro(16))
        let limitado = try #require(json["limitado_por"])
        #expect(limitado == (r.exportacao.limitadoPor.map { .texto($0.rawValue) } ?? .nulo))
        guard case .objeto(let metricas)? = json["metricas_espaciais"] else { Issue.record("sem metricas_espaciais"); return }
        for chave in ["desmascaramento_vocal_medio", "desequilibrio_lr_medio", "altura_media_por_objeto", "distancia_binaural_estimada_por_objeto",
                      "resumo_por_secao"] { #expect(metricas[chave] != nil, "\(chave)") }

        // o validador, com o limite lido do atmos.json
        let v = try ValidadorADMBWF.validar(pasta.appendingPathComponent("atmos_adm.wav"), ganhoLimitado: limitado != .nulo)
        #expect(v.ok, "\(v.problemas)")
        print("ESPACIAL: master do fallback com \(String(describing: v.lufsIntegrado51)) LUFS e \(String(describing: v.truePeakDBTP)) dBTP, limite \(limitado)")
        // a voz nunca no cone, no caminho lido do axml
        let entrada = try ExtratorDeFeaturesEspaciais.extrair(buses: buses, plano: plano)
        let inicio48 = BlocosDoADM.batidas(r.cena, total: v.quadros).map(\.amostra) + [v.quadros]
        for (o, lista) in v.blocos.enumerated() {
            for b in 0..<entrada.batidas where entrada.vozAtiva(b) {
                for amostra in stride(from: inicio48[b], to: inicio48[b + 1], by: 11) where GuardaFisicaEspacial.naZona(posicaoTocada(lista, amostra), margem: 0) {
                    Issue.record("objeto \(o) no cone da voz na amostra \(amostra)")
                    break
                }
            }
        }
        // a cauda depois da grade (meio segundo) não alonga a última batida: no fim da grade, todo objeto já está na posição do último bloco
        let fimDaGrade = Double(entrada.fronteiras[entrada.batidas]) / 44_100
        #expect(r.cena.fimDaUltimaBatidaS == fimDaGrade)
        let maiorDiferencaNoFim = v.blocos.map { lista in
            posicaoTocada(lista, Int((fimDaGrade * 48_000).rounded())).diferencaMaxima(lista[lista.count - 1].posicao)
        }.max() ?? .infinity
        #expect(maiorDiferencaNoFim < 1e-3)
        // o sidecar
        let lido = try SidecarDeFeaturesEspaciais.ler(pasta.appendingPathComponent("atmos_features.bin"))
        #expect(lido.slots == entrada.slots && lido.condicao == entrada.condicao && lido.fronteiras == entrada.fronteiras)

        // um diretor que falha cai no fallback, com o aviso da falha
        struct Quebrado: DiretorEspacial {
            let identificador = "espacial-atmos-v1-000000000000"
            func dirigir(_ entrada: EntradaEspacial) throws -> SaidaDoDiretorEspacial { throw ErroDoExtratorEspacial.grade("de propósito") }
        }
        let q = try MasterAtmos.exportar(buses: buses, plano: plano, diretor: Quebrado(), pasta: pasta, opcoes: opcoes)
        #expect(q.modelo == "fallback-deterministico" && q.avisos.count == 1 && q.avisos[0].contains("falhou"))
        #expect(q.cena == r.cena)
    }
}

/// A posição que o renderizador toca na amostra (48 kHz): a do bloco, ou a interpolada desde o bloco anterior durante a interpolação.
private func posicaoTocada(_ blocos: [BlocoDoObjeto], _ amostra: Int) -> PosicaoNoPalco {
    let k = blocos.lastIndex { $0.inicio <= amostra } ?? 0
    let bloco = blocos[k]
    guard k > 0, bloco.interpolacao > 0, amostra - bloco.inicio < bloco.interpolacao else { return bloco.posicao }
    return PosicaoNoPalco.interpolada(de: blocos[k - 1].posicao, para: bloco.posicao, fracao: Double(amostra - bloco.inicio) / Double(bloco.interpolacao))
}
