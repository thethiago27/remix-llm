import Foundation
import Testing
@testable import RemixCore

// 26/12/2026, remix de "Housewife": a frase do break acabava logo antes da virada e a seguinte começava 30 ms antes dela. O corte da voz só
// procurava uma pausa dali para a frente, e 1,5 s da frase seguinte entrava no build sem voz e parava no meio. A voz que começou menos de um
// tempo antes do fim da seção e segue mais de um tempo depois já é a frase seguinte; a que para antes disso é a última palavra, no tempo 1.
@Suite("Corte da voz no fim da seção", .serialized)
struct CorteDaVozTests {
    /// O fim da primeira seção, em segundos: 4 compassos a 120 BPM (um tempo tem 0,5 s).
    private static let fim = 8.0

    private func analise() throws -> Analise {
        try Analise(json: [
            "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"],
            "inicios_compasso": .lista((0...8).map { .real(Double($0) * 2) }),
            "secoes": [
                ["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": 4, "energia": 0.5, "vocal": 1.0],
                ["id": "S2", "rotulo": "b", "compasso_inicio": 4, "compassos": 4, "energia": 0.5, "vocal": 1.0],
            ],
            "duracao": 16.0, "notas_baixo": .lista((0..<8).map { _ in 0 }), "acordes": .lista((0..<8).map { _ in [0, "maior"] }),
        ])
    }

    private func tom(_ freq: Double, pausas: [ClosedRange<Double>] = []) throws -> AudioNativo {
        let amostras = 16 * 44100
        return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100) { _, buf in
            for i in 0..<amostras {
                let t = Double(i) / 44100
                buf[i] = pausas.contains { $0.contains(t) } ? 0 : 0.3 * Float(sin(2 * .pi * freq * t))
            }
        }
    }

    /// O nível da voz em cada trecho, contra o do meio da seção cantada (1 é a voz inteira).
    private func voz(pausas: [ClosedRange<Double>], flags: Set<FlagDoMotor.ID>, em trechos: [Range<Double>]) async throws -> [Double] {
        let plano = try Plano(json: ["bpm": 120.0, "secoes": [
            ["nome": "break", "compassos": 4, "fonte": "S1", "vocal": "normal"],
            ["nome": "build", "compassos": 4, "fonte": "S2", "vocal": "nenhum", "harmonia_original": true],
        ]])
        let stems = StemsDoRender(vocal: try tom(440, pausas: pausas), harmonia: try tom(520))
        let r = try await MotorNativo(threads: 1, cacheDeCompassosMB: 32)
            .renderizar(analise: try analise(), plano: plano, stems: stems, opcoes: OpcoesDeRender(buses: ["vocal"], flags: flags))
        let bus = try #require(r.buses["vocal"]).copiarCanal(0)
        func rms(_ t: Range<Double>) -> Double {
            let x = bus[Int(t.lowerBound * 44100)..<Int(t.upperBound * 44100)]
            return (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot()
        }
        let cheia = rms(4..<6)
        return trechos.map { rms($0) / cheia }
    }

    private static let conjuntos: [Set<FlagDoMotor.ID>] = [[], ["F-ESTICAR-CONTINUO"]]

    @Test("a frase que começa logo antes da virada e segue por mais de um tempo não entra na seção sem voz", arguments: conjuntos)
    func fraseSeguinte(flags: Set<FlagDoMotor.ID>) async throws {
        let niveis = try await voz(pausas: [7.86...7.97, 9.5...9.6], flags: flags, em: [7.0..<7.8, 8.6..<9.4])
        #expect(niveis[0] > 0.8, "a frase do break sumiu: \(niveis)")
        #expect(niveis[1] < 0.1, "a frase seguinte entrou no build: \(niveis)")
    }

    @Test("a última palavra, que começa na virada e para em menos de um tempo, toca inteira", arguments: conjuntos)
    func ultimaPalavra(flags: Set<FlagDoMotor.ID>) async throws {
        let niveis = try await voz(pausas: [7.86...7.97, 8.4...16], flags: flags, em: [8.05..<8.35])
        #expect(niveis[0] > 0.8, "a última palavra foi cortada: \(niveis)")
    }

    @Test("a frase que vem de antes e atravessa a virada termina na pausa dela", arguments: conjuntos)
    func fraseQueAtravessa(flags: Set<FlagDoMotor.ID>) async throws {
        let niveis = try await voz(pausas: [6.86...6.97, 9.5...9.7], flags: flags, em: [8.6..<9.4, 10.5..<12])
        #expect(niveis[0] > 0.8, "a frase foi cortada na virada: \(niveis)")
        #expect(niveis[1] < 0.1, "a voz passou da pausa: \(niveis)")
    }
}
