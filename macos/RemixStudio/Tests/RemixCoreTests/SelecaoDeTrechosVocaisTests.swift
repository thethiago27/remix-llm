import Foundation
import Testing
@testable import RemixCore

// Tarefa A2 do plano de 26/12/2026 (separação vocal seletiva): os trechos em que as duas estimativas da voz discordam, em ordem.

private let n = 4 * 44_100

private func voz(_ ganho: Double = 0.3, amostras: Int = n) -> [Float] {
    (0..<amostras).map { Float(ganho * sin(2 * .pi * 440 * Double($0) / 44_100)) }
}

private func audio(_ esquerdo: [Float], _ direito: [Float]? = nil, taxa: Double = 44_100) throws -> AudioNativo {
    try AudioNativo.construir(canais: 2, amostras: esquerdo.count, taxa: taxa) { canal, buffer in
        _ = buffer.update(fromContentsOf: canal == 0 ? esquerdo : direito ?? esquerdo)
    }
}

/// `x` com um tom de outra frequência somado no intervalo: o que sobrou de outro instrumento numa das vozes.
private func comVazamento(_ x: [Float], _ trecho: Range<Int>, _ ganho: Double = 0.2) -> [Float] {
    var y = x
    for i in trecho { y[i] += Float(ganho * sin(2 * .pi * 1700 * Double(i) / 44_100)) }
    return y
}

private func ordenar(_ demucs: [Float], _ roformer: [Float], tamanho: Int = 44_100) throws -> [Range<Int>] {
    try SelecaoDeTrechosVocais.ordenar(demucs: try audio(demucs), roformer: try audio(roformer), tamanho: tamanho)
}

@Suite("Seleção dos trechos vocais em que os modelos discordam (A2)")
struct SelecaoDeTrechosVocaisTests {
    @Test("duas estimativas iguais não têm trecho nenhum")
    func estimativasIguais() throws {
        let trechos = try ordenar(voz(), voz())
        #expect(trechos.isEmpty)
    }

    @Test("a diferença entre 1 e 2 s dá só esse segundo, venha de que estimativa e de que canal vier")
    func desacordoLocalizado() throws {
        let com = comVazamento(voz(), 44_100..<88_200)
        let trechos = try ordenar(com, voz())
        #expect(trechos.first == (44_100..<88_200))
        #expect(trechos.count == 1)
        #expect(try ordenar(voz(), com) == trechos)
        #expect(try SelecaoDeTrechosVocais.ordenar(demucs: try audio(voz(), com), roformer: try audio(voz()), tamanho: 44_100) == trechos)
    }

    @Test("o maior desacordo relativo vem primeiro: o mesmo vazamento pesa mais onde a voz é baixa")
    func relativoAEnergia() throws {
        var base = voz()
        for i in 132_300..<n { base[i] *= 0.1 }
        let com = comVazamento(comVazamento(base, 0..<44_100, 0.03), 132_300..<n, 0.03)
        #expect(try ordenar(com, base) == [132_300..<n, 0..<44_100])
    }

    @Test("empate mantém a ordem da música, e a mesma entrada dá sempre a mesma lista")
    func empateMantemOrdem() throws {
        // cada segundo tem as mesmas amostras: 440 e 1.700 Hz dão ciclos inteiros em 1 s
        let segundo = voz(amostras: 44_100), sujo = comVazamento(segundo, 0..<44_100)
        let limpa = Array([[Float]](repeating: segundo, count: 4).joined())
        let suja = Array([segundo, sujo, sujo, sujo].joined())
        let trechos = try ordenar(suja, limpa)
        #expect(trechos == [44_100..<88_200, 88_200..<132_300, 132_300..<176_400])
        #expect(try ordenar(suja, limpa) == trechos)
    }

    @Test("silêncio nas duas não conta, nem com chiado abaixo de -60 dBFS")
    func silencio() throws {
        let mudo = [Float](repeating: 0, count: n)
        #expect(try ordenar(mudo, mudo).isEmpty)
        #expect(try ordenar(comVazamento(mudo, 0..<n, 0.0005), mudo).isEmpty)
    }

    @Test("percussão sem voz: a batida que só uma das estimativas deixou passar é candidata, e o resto mudo não")
    func percussaoSemVoz() throws {
        let mudo = [Float](repeating: 0, count: n)
        var batida = mudo
        for i in 0..<4_410 { batida[88_200 + i] = Float(0.5 * exp(-Double(i) / 600) * sin(2 * .pi * 180 * Double(i) / 44_100)) }
        #expect(try ordenar(batida, mudo) == [88_200..<132_300])
    }

    @Test("o fim da música forma um trecho mais curto")
    func fimIncompleto() throws {
        let m = 2 * 44_100 + 1_000
        #expect(try ordenar(comVazamento(voz(amostras: m), 88_200..<m), voz(amostras: m)) == [88_200..<m])
    }

    @Test("NaN, infinito, tamanhos diferentes, outra taxa ou janela vazia são erro, e não uma ordem inventada")
    func entradaInvalida() throws {
        var comNaN = voz(), comInfinito = voz()
        comNaN[70_000] = .nan
        comInfinito[70_000] = .infinity
        for ruim in [comNaN, comInfinito] {
            #expect(throws: ErroDaSeparacaoCoreML.self) { try ordenar(ruim, voz()) }
            #expect(throws: ErroDaSeparacaoCoreML.self) { try ordenar(voz(), ruim) }
        }
        #expect(throws: ErroDaSeparacaoCoreML.self) { try ordenar(voz(), voz(amostras: n - 1)) }
        #expect(throws: ErroDaSeparacaoCoreML.self) { try ordenar(voz(), voz(), tamanho: 0) }
        #expect(throws: ErroDaSeparacaoCoreML.self) {
            try SelecaoDeTrechosVocais.ordenar(demucs: try audio(voz(), taxa: 48_000), roformer: try audio(voz(), taxa: 48_000), tamanho: 48_000)
        }
    }

    @Test("a cobertura pega os primeiros da ordem sem passar da fração da música")
    func cobertura() {
        let ordenados = [30..<40, 0..<10, 90..<95, 10..<20]
        #expect(SelecaoDeTrechosVocais.cobrir(ordenados, fracao: 0.25, amostras: 100) == [30..<40, 0..<10, 90..<95])
        #expect(SelecaoDeTrechosVocais.cobrir(ordenados, fracao: 0.1, amostras: 100) == [30..<40])
        #expect(SelecaoDeTrechosVocais.cobrir(ordenados, fracao: 0.05, amostras: 100).isEmpty)
        #expect(SelecaoDeTrechosVocais.cobrir(ordenados, fracao: 1, amostras: 100) == ordenados)
    }
}
