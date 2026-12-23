import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 34.1 (Componente 12, Modelo 9, Requisitos 36.3, 37.3 e 49.3): a F-GRAVE-DUCK abaixa o 808 sob o kick também no kit funk, com a
// profundidade e a recuperação de `L-GRAVE-DUCK-PROFUNDIDADE` e `L-GRAVE-DUCK-RECUPERACAO-S`, ou segue `secoes[].grave`. O sintoma é o da
// triagem: kick e 808 no mesmo padrão, e no funk o 808 sem o sidechain, então os dois somam sub no mesmo instante. Que a flag sozinha só muda
// o baixo e o master é a Propriedade 28; que sem a flag o campo `grave` é ignorado, com o aviso, é a 27.

@Suite("F-GRAVE-DUCK e o campo secoes[].grave (tarefa 34.1)", .serialized)
struct GraveDuckTests {
    @Test("a F-GRAVE-DUCK está no catálogo do motor (sintoma 3, buses baixo e master, fixa) e honra o campo grave, o mesmo do CampoDoFormato2.catalogo do Swift")
    func catalogo() throws {
        var texto: OpaquePointer?, erro: OpaquePointer?
        #expect(rm_catalogo_de_flags(&texto, &erro) == RM_OK, Comment(rawValue: consumir(erro)))
        let json = try JSONDecoder().decode(JSONExato.self, from: Data(consumir(texto).utf8)).comoAny as? [String: Any]
        let flags = try #require(json?["flags"] as? [[String: Any]])
        let flag = try #require(flags.first { $0["id"] as? String == "F-GRAVE-DUCK" }, "a F-GRAVE-DUCK não está no catálogo")
        #expect(flag["sintomas"] as? [Int] == [3])
        #expect(flag["buses"] as? [String] == ["baixo", "master"])
        #expect(flag["altera_analise"] as? Bool == false)
        #expect(flag["estado"] as? String == "padrao_do_v2")  // fixa desde 22/12/2026
        #expect(flag["campos"] as? [String] == ["grave"])
        // os dois catálogos de campos do formato 2 dizem o mesmo: cada campo do Swift aponta a flag do motor que o declara, e vice-versa
        var doMotor: [String: String] = [:]
        for f in flags { for campo in f["campos"] as? [String] ?? [] { doMotor[campo] = f["id"] as? String } }
        let doSwift = Dictionary(uniqueKeysWithValues: CampoDoFormato2.catalogo.map { ($0.nome, $0.flag) })
        #expect(doSwift == doMotor, "Swift \(doSwift), motor \(doMotor)")
        let catalogoNoSwift = try MotorNativo.catalogoDeFlags()
        #expect(catalogoNoSwift.first { $0.id == "F-GRAVE-DUCK" } == FlagDoMotor(id: "F-GRAVE-DUCK", sintomas: [3], busesAlterados: ["baixo", "master"], estado: .padraoDoV2))
    }
}
