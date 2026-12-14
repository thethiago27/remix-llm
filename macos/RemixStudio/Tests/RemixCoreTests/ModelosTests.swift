import Foundation
import Testing
@testable import RemixCore

// Tarefa 10.1: a leitura do Plano em Swift.

@Suite("Modelos Analise e Plano")
struct ModelosTests {
    @Test("a semântica do `or` na leitura do plano: fonte nula, baixo nulo, graus vazios, tom por classeDaNota, bpm inteiro, chaves desconhecidas")
    func semanticaDoOr() throws {
        let texto = #"""
        {"bpm": 124, "chave_nova": 1, "tom": {"tonica": "Réb", "modo": "menor"}, "secoes": [
          {"nome": "a", "compassos": 8, "fonte": null, "vocal": "nenhum", "baixo": null, "fx": null, "chops": {}, "sintes": null, "extra": true},
          {"nome": "b", "compassos": 4, "fonte": "S2", "vocal": "loop", "baixo": {"padrao": "", "graus": []},
           "chops": {"padrao": "x...x...x...x...", "graus": [], "fonte": null},
           "sintes": [{"instrumento": "piano", "graus": null, "seguir_original": false}]}
        ]}
        """#
        let plano = try Plano(json: LeitorJSON.ler(texto))
        #expect(plano.bpm == 124 && plano.tom == Tonalidade(tonica: 1, modo: .menor) && plano.totalCompassos == 12)
        let a = plano.secoes[0], b = plano.secoes[1]
        #expect(a.fonte == "" && a.baixo == Baixo() && a.fx.isEmpty && a.chops == nil && a.sintes.isEmpty)  // `{}` é falso: `if s.get("chops")`
        #expect(b.baixo.graus == [1] && b.chops?.graus == [1] && b.chops?.fonte == "" && b.sintes[0].graus == [] && !b.sintes[0].seguirOriginal)
        #expect(b.vocal == .loop && b.loopCompassos == 2)
        // a forma normalizada: todos os campos, numa ordem fixa, bpm sempre real
        #expect(EscritorJSON.escrever(plano.paraDict(), indentacao: nil).hasPrefix(#"{"bpm": 124.0, "transpor_semitons": 0, "secoes": [{"nome": "a", "compassos": 8, "fonte": "", "vocal": "nenhum", "loop_compassos": 2"#))
        #expect(throws: ErroDeModelo.self) { try Plano(json: .lista([])) }
        #expect(throws: ErroDeModelo.self) { try Plano(json: LeitorJSON.ler(#"{"secoes": []}"#)) }
    }
}
