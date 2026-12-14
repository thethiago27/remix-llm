import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 46.1 (design de 08/12/2026, seção 5.1): a partitura no núcleo, a orquestração lida do plano.

@Suite("Partitura (46.1)")
struct PartituraTests {
    @Test("a orquestração lê o que toca: padrão sem batida não toca, arpejo é melodia, acordes e harmonia original são harmonia, chops é voz")
    func orquestracao() throws {
        let secao = try #require(Plano(json: [
            "bpm": 118, "secoes": [[
                "nome": "drop", "compassos": 8, "fonte": "S3", "vocal": "nenhum", "kick": "................", "hat": "..x...x...x...x.",
                "perc": "", "bateria_original": true, "harmonia_original": true, "chops": ["padrao": "x.x.x.x.x.x.x.x.", "graus": [1]],
                "baixo": ["padrao": "................", "timbre": "slap"],
                "sintes": [["instrumento": "pluck", "papel": "arpejo", "padrao": "x.x.x.x.x.x.x.x."],
                           ["instrumento": "piano", "papel": "acordes", "padrao": "x...x...x...x..."],
                           ["instrumento": "supersaw", "papel": "melodia", "padrao": "................", "graus": [1]],
                           ["instrumento": "orgao", "papel": "melodia", "padrao": "..o...o...o...o.", "graus": [1]]],
                "fx": ["riser", "impacto"],
            ]],
        ]).secoes.first)
        let naipes = Partitura.orquestracao(de: secao)
        #expect(naipes[.bateria] == ["hat", "bateria_original"])
        #expect(naipes[.grave] == [])
        #expect(naipes[.harmonia] == ["piano", "harmonia_original"])
        #expect(naipes[.melodia] == ["pluck", "orgao"])
        #expect(naipes[.voz] == ["chops"])
        #expect(naipes[.transicao] == ["riser", "impacto"])
    }
}
