import Foundation
import Testing
@testable import RemixCore

// Tarefa 41.3, M4 (Requisito 52.1): `REMIX_MEDIR=1` registra o tempo das ferramentas do v2 que usam o motor, pelo mesmo caminho da sessão
// (`MotorDasFerramentasNativo` e `Verificador`), em "Guess" com as entradas de 27/11: uma prévia de até 32 compassos com o cache de compassos frio
// e depois quente, e o `verificar_plano` (o render inteiro e o verificador) com o cache quente. Só imprime: não há asserção sobre os números, como
// nas outras medições. M5 (tokens por sessão, com e sem `store` e áudio) e M6 (a concordância dos vereditos de áudio) saem dos registros das
// sessões reais (41.1) e do áudio experimental (41.2), que são do usuário; não há o que medir aqui sem eles. A suíte fica no alvo do motor, e não
// em `RemixCoreTests` como o texto da 41.3 sugere, porque as músicas reais (`MusicaReal`) só estão aqui.

@Suite("Medição do v2, M4 (REMIX_MEDIR=1)", .serialized, .enabled(if: ProcessInfo.processInfo.environment["REMIX_MEDIR"] == "1"))
struct MedicaoV2Tests {
    @Test("M4: tempo de uma prévia de até 32 compassos (cache frio e quente) e do verificar_plano com o cache quente, em Guess")
    func medirM4() async throws {
        try Referencias.exigirLocais()
        let motor = MotorNativo(threads: ProcessInfo.processInfo.activeProcessorCount, cacheDeCompassosMB: 2048)
        let musica = try #require(MusicaReal.todas.first { $0.chave == "guess" })
        let (analise, planoJSON, stems) = try await musica.carregar(motor: motor)
        let plano = try Plano(json: planoJSON)
        let nativo = MotorDasFerramentasNativo(motor: motor, analise: analise, stems: stems, flags: [], detalhes: nil, limiteDeMemoriaMB: nil)
        let limiares = try Limiares.doBundle()
        let relogio = ContinuousClock()

        let previa = try plano.filtrarSecoes("build_1,drop_1")
        try #require(previa.totalCompassos <= OrcamentoV2.compassosPorPreviaMaximo)
        let tFria = try await relogio.measure { _ = try await nativo.previa(previa, id: "P1", guardarAudio: false) }
        let tQuente = try await relogio.measure { _ = try await nativo.previa(previa, id: "P2", guardarAudio: false) }
        print("MEDIÇÃO M4, prévia de build_1+drop_1 (\(previa.totalCompassos) compassos): cache frio \(tFria), cache quente \(tQuente)")

        _ = try await nativo.renderInteiro(plano)  // aquece o cache de compassos com o plano inteiro, como depois das prévias de uma sessão
        var aprovado = false
        let tVerificar = try await relogio.measure {
            let render = try await nativo.renderInteiro(plano)
            let relatorio = try Verificador().verificar(render.metricas, master: render.master, plano: plano, analise: analise, detalhes: nil,
                                                        limiares: limiares)
            aprovado = relatorio.aprovado
        }
        print("MEDIÇÃO M4, verificar_plano (render inteiro de \(plano.totalCompassos) compassos e o verificador, cache quente): \(tVerificar); aprovado: \(aprovado)")
    }
}
