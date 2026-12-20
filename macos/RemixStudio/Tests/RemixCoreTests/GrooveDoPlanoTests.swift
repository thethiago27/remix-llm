import Foundation
import Testing
@testable import RemixCore

// Tarefa 47.1 (design de 09/12/2026, Frente B): o campo `secoes[].groove` do formato 2, que só a F-GROOVE-SIMBOLICO honra, entra no
// `CampoDoFormato2.catalogo` depois do breque. `variacao` e `humanizar` de 0 a 1, `fills` nenhum, sutil ou frase, `transicoes_baixo` booleano;
// todos opcionais. O schema de obter_schema_plano só o mostra com a flag.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo groove do formato 2 (tarefa 47.1)")
struct GrooveDoPlanoTests {
    @Test("o catálogo do formato 2 tem o groove, honrado pela F-GROOVE-SIMBOLICO, depois do breque")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb", "loops", "timbres"])  // saturacao, master, reverb e timbres na raiz
        #expect(CampoDoFormato2.catalogo.first { $0.nome == "groove" }?.flag == "F-GROOVE-SIMBOLICO")
    }
}
