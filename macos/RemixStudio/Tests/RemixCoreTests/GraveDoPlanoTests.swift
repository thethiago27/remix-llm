import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.1 (Modelo 9, Requisitos 37.2 e 37.3): o campo `secoes[].grave` do formato 2, que só a F-GRAVE-DUCK honra, entra no
// `CampoDoFormato2.catalogo`. `grave.dono` é kick, 808, baixo ou compartilhado (o padrão, que é o render sem a flag); `grave.ducking` fica em
// [0, 1] e só vale com um dono definido (kick, 808 ou baixo). O leitor guarda o campo e o escritor o devolve, com "formato": 2 na frente.

private func objeto(_ pares: (String, JSONValor)...) -> JSONValor { .objeto(ObjetoJSON(pares)) }

@Suite("O campo grave do formato 2 (tarefa 34.1)")
struct GraveDoPlanoTests {
    @Test("o catálogo do formato 2 tem o grave, honrado pela F-GRAVE-DUCK (e, desde a 34.12, o breque depois dele)")
    func noCatalogo() {
        #expect(CampoDoFormato2.catalogo.map(\.nome) == ["grave", "breque", "groove", "saturacao", "master", "bateria_pecas", "reverb", "loops", "timbres"])
        #expect(CampoDoFormato2.catalogo.first?.flag == "F-GRAVE-DUCK")
    }
}
