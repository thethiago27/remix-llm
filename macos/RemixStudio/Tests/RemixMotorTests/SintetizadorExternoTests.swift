import Foundation
import RemixMotor
import Testing
@testable import RemixCore

private final class SintetizadorDeTeste: SintetizadorExterno, @unchecked Sendable {
    private let lock = NSLock()
    private var chamadasPorInstrumento: [String: Int] = [:]
    let comportamento: @Sendable (String, [Double], Int, Double, Double, Bool) -> AudioNativo?

    init(_ comportamento: @escaping @Sendable (String, [Double], Int, Double, Double, Bool) -> AudioNativo?) {
        self.comportamento = comportamento
    }

    func sintetizar(instrumento: String, notasMIDI: [Double], duracaoAmostras: Int,
                    taxa: Double, desvioSemitons: Double, acento: Bool) -> AudioNativo? {
        lock.withLock { chamadasPorInstrumento[instrumento, default: 0] += 1 }
        return comportamento(instrumento, notasMIDI, duracaoAmostras, taxa, desvioSemitons, acento)
    }

    func procedenciaAtual() -> [String: FonteDeTimbre] {
        lock.withLock { Dictionary(uniqueKeysWithValues: chamadasPorInstrumento.keys.map { ($0, .bancoLivre("teste")) }) }
    }

    func chamadas(_ instrumento: String) -> Int {
        lock.withLock { chamadasPorInstrumento[instrumento, default: 0] }
    }
}

private func analiseEPlanoDeTeste() throws -> (Analise, Plano) {
    let n = 4
    let analise = try Analise(json: [
        "bpm": 120.0,
        "tonalidade": ["tonica": 0, "modo": "maior"],
        "inicios_compasso": .lista((0...n).map { .real(Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(Double(n) * 2),
        "notas_baixo": .lista((0..<n).map { _ in .inteiro(0) }),
        "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
    var secao = SecaoDoPlano(nome: "drop", compassos: n)
    secao.fonte = "S1"
    secao.kick = "x...x...x...x..."
    secao.baixo.padrao = "x.......x......."
    secao.baixo.timbre = .baixoEletrico
    secao.baixo.seguirOriginal = true
    var piano = Sinte(instrumento: .piano)
    piano.papel = .acordes
    piano.padrao = "x.......x......."
    piano.oitava = 0
    piano.voicing = .triade
    piano.seguirOriginal = true
    piano.volume = 0.8
    piano.graus = [1]
    secao.sintes = [piano]
    return (analise, Plano(bpm: 120, secoes: [secao]))
}

private func vocalSilencio(segundos: Double = 8.0) throws -> AudioNativo {
    let amostras = Int(segundos * 44100.0)
    return try AudioNativo.construir(canais: 2, amostras: amostras, taxa: 44100.0) { _, buf in
        buf.initialize(repeating: 0)
    }
}

private func senoide(canais: Int, amostras: Int, taxa: Double, freq: Double = 220.0, amp: Float = 0.25) throws -> AudioNativo {
    try AudioNativo.construir(canais: canais, amostras: amostras, taxa: taxa) { _, buf in
        for i in 0..<amostras {
            buf[i] = amp * Float(sin(2.0 * .pi * freq * Double(i) / taxa))
        }
    }
}

@Suite("Sintetizador Externo (ABI 8)", .serialized)
struct SintetizadorExternoTests {
    @Test("rm_versao_abi está na versão 10")
    func versaoABI() {
        #expect(rm_versao_abi() == 10)
        #expect(VersaoDoMotor.abi == 10)
    }

    @Test("callback retornando nil é bit-a-bit idêntico a sem callback")
    func fallbackIdenticoSemCallback() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlanoDeTeste()
        let vocal = try vocalSilencio()
        let flags: Set<FlagDoMotor.ID> = ["F-PALETA-2"]
        let opcoes = OpcoesDeRender(buses: ["baixo", "sintes"], flags: flags)

        let base = try await motor.renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal), opcoes: opcoes)
        let nulo = SintetizadorDeTeste { _, _, _, _, _, _ in nil }
        let comFallback = try await motor.renderizar(analise: analise, plano: plano,
                                                     stems: StemsDoRender(vocal: vocal, sintetizadorExterno: nulo), opcoes: opcoes)

        #expect(nulo.chamadas("piano") > 0)
        #expect(nulo.chamadas("baixo_eletrico") > 0)
        for bus in ["baixo", "sintes"] {
            let a = try #require(base.buses[bus])
            let b = try #require(comFallback.buses[bus])
            #expect(a.copiarCanal(0) == b.copiarCanal(0))
            if a.canais > 1 { #expect(a.copiarCanal(1) == b.copiarCanal(1)) }
        }
        #expect(base.master.copiarCanal(0) == comFallback.master.copiarCanal(0))
    }

    @Test("callback substituindo piano e baixo_eletrico altera buses e reutiliza cache")
    func substituicaoECache() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlanoDeTeste()
        let vocal = try vocalSilencio()
        let flags: Set<FlagDoMotor.ID> = ["F-PALETA-2"]
        let opcoes = OpcoesDeRender(buses: ["baixo", "sintes"], flags: flags)

        let base = try await motor.renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal), opcoes: opcoes)
        let synth = SintetizadorDeTeste { instrumento, _, duracao, taxa, _, _ in
            if instrumento == "baixo_eletrico" {
                return try? senoide(canais: 1, amostras: duracao, taxa: taxa, freq: 55.0, amp: 0.4)
            }
            if instrumento == "piano" {
                return try? senoide(canais: 2, amostras: duracao, taxa: taxa, freq: 440.0, amp: 0.3)
            }
            return nil
        }
        let externo = try await motor.renderizar(analise: analise, plano: plano,
                                                 stems: StemsDoRender(vocal: vocal, sintetizadorExterno: synth), opcoes: opcoes)

        // 4 compassos × 2 notas idênticas = 8 batidas, mas o cache deve reusar após a primeira chamada (<= 2 misses)
        #expect(synth.chamadas("piano") >= 1 && synth.chamadas("piano") < 8)
        #expect(synth.chamadas("baixo_eletrico") >= 1 && synth.chamadas("baixo_eletrico") < 8)
        #expect(externo.procedenciaDosTimbres["piano"] == .bancoLivre("teste"))
        #expect(externo.procedenciaDosTimbres["baixo_eletrico"] == .bancoLivre("teste"))
        #expect(externo.buses["baixo"]?.copiarCanal(0) != base.buses["baixo"]?.copiarCanal(0))
        #expect(externo.buses["sintes"]?.copiarCanal(0) != base.buses["sintes"]?.copiarCanal(0))
    }

    @Test("callback com taxa ou canais inválidos cai silenciosamente para síntese C++20")
    func formatoInvalidoCaiParaFallback() async throws {
        let motor = MotorNativo(threads: 1, cacheDeCompassosMB: 16)
        let (analise, plano) = try analiseEPlanoDeTeste()
        let vocal = try vocalSilencio()
        let flags: Set<FlagDoMotor.ID> = ["F-PALETA-2"]
        let opcoes = OpcoesDeRender(buses: ["baixo", "sintes"], flags: flags)

        let base = try await motor.renderizar(analise: analise, plano: plano, stems: StemsDoRender(vocal: vocal), opcoes: opcoes)
        let ruim = SintetizadorDeTeste { instrumento, _, duracao, taxa, _, _ in
            if instrumento == "baixo_eletrico" {
                return try? senoide(canais: 2, amostras: duracao, taxa: taxa)  // esperado 1 canal
            }
            if instrumento == "piano" {
                return try? senoide(canais: 2, amostras: duracao, taxa: 48000.0)  // taxa errada
            }
            return nil
        }
        let comRuim = try await motor.renderizar(analise: analise, plano: plano,
                                                 stems: StemsDoRender(vocal: vocal, sintetizadorExterno: ruim), opcoes: opcoes)

        #expect(comRuim.buses["baixo"]?.copiarCanal(0) == base.buses["baixo"]?.copiarCanal(0))
        #expect(comRuim.buses["sintes"]?.copiarCanal(0) == base.buses["sintes"]?.copiarCanal(0))
    }
}
