import Foundation
import Testing
@testable import RemixCore

// Frente 1 (`F-MASTER-ESTUDIO` v2): o campo `master` do formato 2 na raiz do plano:
// `perfil` (house, rave, brazilian_bass, piano_house, funk, garage, transparente), `largura` (0 a 1) e `cola` (0 a 1), todos opcionais.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo master do formato 2, na raiz do plano (Frente 1)")
struct MasterDoPlanoTests {
    @Test("o catálogo do formato 2 tem master na raiz, honrado pela F-MASTER-ESTUDIO")
    func noCatalogo() throws {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb", "loops", "timbres"])
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "master" })
        #expect(campo.nome == "master" && campo.flag == "F-MASTER-ESTUDIO" && campo.nivel == .raiz)
    }
}
