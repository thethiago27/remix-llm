import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.15 (Componente 12, Requisitos 36.3 e 49.3): com a F-AFINACAO-REFERENCIA, o alvo de cada chop sobe `afinacao_cents` / 100 semitons
// quando a afinação medida passa de `L-AFINACAO-REFERENCIA-CENTS`. Buses `chops` e master.

@Suite("F-AFINACAO-REFERENCIA (tarefa 36.15)", .serialized)
struct AfinacaoReferenciaTests {
    @Test("a F-AFINACAO-REFERENCIA está no catálogo do motor: sintoma 2, buses chops e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-AFINACAO-REFERENCIA" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-AFINACAO-REFERENCIA", sintomas: [2], busesAlterados: ["chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }
}
