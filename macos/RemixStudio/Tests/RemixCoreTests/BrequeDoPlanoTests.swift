import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.12 (Modelo 9, Requisitos 37.2 e 37.3): o campo `secoes[].breque` do formato 2, que só a F-BREQUE-COM-CAUDA honra, entra no
// `CampoDoFormato2.catalogo`. `breque.tempos` é 1, 2 ou 4 e `breque.cauda` é booleano; os dois são opcionais (sem eles, 1 tempo e com cauda).
// `breque` e `pausa_antes_do_drop` na mesma seção são erro: o equivalente de `pausa_antes_do_drop` é `{"tempos": 1, "cauda": false}`.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo breque do formato 2 (tarefa 34.12)")
struct BrequeDoPlanoTests {
    @Test("o catálogo do formato 2 tem o breque, honrado pela F-BREQUE-COM-CAUDA, depois do grave")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb", "loops", "timbres"])
        #expect(CampoDoFormato2.catalogo.first { $0.nome == "breque" }?.flag == "F-BREQUE-COM-CAUDA")
    }
}
