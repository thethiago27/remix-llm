import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.12 (Componente 12, Modelo 9, Requisitos 36.3, 37.3 e 49.3): a F-BREQUE-COM-CAUDA deixa, no breque, a cauda de um reverb do último
// tempo antes do corte soando em médios e agudos (acima de `L-BREQUE-CAUDA-CORTE-HZ`), no bus `fx`, ou segue `secoes[].breque`. O sintoma é o 5
// da triagem, o drop que não bate; a base é a dos manuais: o corte atua antes do fader, e a cauda do efeito depois dele sobrevive. Que a flag
// sozinha só muda o fx, a voz e o master é a Propriedade 28; que sem ela o campo é ignorado, com o aviso, é a 27.

@Suite("F-BREQUE-COM-CAUDA e o campo secoes[].breque (tarefa 34.12)", .serialized)
struct BrequeComCaudaTests {
    @Test("a F-BREQUE-COM-CAUDA está no catálogo do motor (sintoma 5, buses fx, vocal e master, fixa) e honra o campo breque")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let doMotor = try #require(flags.first { $0["id"] as? String == "F-BREQUE-COM-CAUDA" }, "a flag não está no catálogo")
        #expect(doMotor["campos"] as? [String] == ["breque"])
        #expect(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BREQUE-COM-CAUDA" }
                == FlagDoMotor(id: "F-BREQUE-COM-CAUDA", sintomas: [5], busesAlterados: ["fx", "vocal", "master"], estado: .padraoDoV2))
    }
}
