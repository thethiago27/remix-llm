import Foundation
import PropertyBased
import Testing
@testable import RemixCore

// Tarefa 46.1 (design de 08/12/2026, seção 5.1): a partitura no núcleo, a orquestração lida do plano.

@Suite("Partitura (46.1)")
struct PartituraTests {
    @Test("a orquestração lê o que toca: cada loop pelo papel, sem repetir, os stems originais, os chops como voz e os efeitos")
    func orquestracao() throws {
        let secao = try #require(Plano(json: [
            "bpm": 118, "secoes": [[
                "nome": "drop", "compassos": 8, "fonte": "S3", "vocal": "nenhum", "bateria_original": true, "harmonia_original": true,
                "chops": ["padrao": "x.x.x.x.x.x.x.x.", "graus": [1]],
                "loops": [["id": "loop:a/1", "volume": 0.7, "papel": "percussao"], ["id": "loop:a/2", "volume": 0.7, "papel": "percussao"],
                          ["id": "loop:a/3", "volume": 0.7, "papel": "harmonico"]],
                "fx": ["filtro_fechando", "pausa_antes_do_drop"],
            ]],
        ]).secoes.first)
        let naipes = Partitura.orquestracao(de: secao)
        #expect(naipes[.bateria] == ["loop_percussao", "bateria_original"])
        #expect(naipes[.grave] == [])
        #expect(naipes[.harmonia] == ["loop_harmonico", "harmonia_original"])
        #expect(naipes[.voz] == ["chops"])
        #expect(naipes[.transicao] == ["filtro_fechando", "pausa_antes_do_drop"])
    }
}
