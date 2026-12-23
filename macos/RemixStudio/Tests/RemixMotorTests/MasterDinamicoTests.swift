import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.6 (Componente 12, Requisitos 36.3 e 49.3): a F-MASTER-DINAMICO limita a redução de ganho do limiter do master a
// `L-MASTER-DINAMICO-REDUCAO-MAX-DB`, tira a segunda passada de compensação e põe o alvo de LUFS do funk em `L-MASTER-DINAMICO-LUFS-FUNK`. Os
// sintomas são o 5, o 6 e o 3 da triagem: o master espreme tudo (até 7,5 dB de redução no limiter, PLR de 8,1 dB). A redução é medida como nas
// métricas v2 (`limiter_reducao_db`, janelas de 10 ms entre a entrada do limiter e o master). Que a flag só muda o master é a Propriedade 28.

@Suite("F-MASTER-DINAMICO (tarefa 34.6)", .serialized)
struct MasterDinamicoTests {
    @Test("a F-MASTER-DINAMICO está no catálogo do motor: sintomas 5, 6 e 3, só o bus master, fixa e sem campo do plano")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-MASTER-DINAMICO" }, "a flag não está no catálogo")
        #expect(flag == FlagDoMotor(id: "F-MASTER-DINAMICO", sintomas: [5, 6, 3], busesAlterados: ["master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != flag.id })
    }
}
