import Foundation
import Testing
@testable import RemixCore

// Tarefa 36.1 (Componente 12, Requisitos 36.3 e 49.3): a F-ESTICAR-CONTINUO estica cada região de compassos consecutivos numa passada só do
// Rubber Band, no lugar do compasso a compasso, para não afundar o envelope nas emendas. Sintoma 4 (artefatos na voz): o render atual estica
// cada compasso sozinho e os emenda com rampas de 6 ms, e as bordas afundam o envelope (queda mediana medida de -8,3 dB nas emendas com voz,
// contra -2,1 dB esticando a seção inteira). Buses `vocal`, `bateria`, `harmonia`, `chops` e master; os chops e as regiões com corte seguem o
// compasso a compasso. O render estica duas vezes: a passada sem a flag dá os ganhos de `sintes`, `fx` e `baixo` (Propriedade 28), e a passada
// contínua vai à saída e ao master.

private let flag: Set<FlagDoMotor.ID> = ["F-ESTICAR-CONTINUO"]

@Suite("F-ESTICAR-CONTINUO (tarefa 36.1)", .serialized)
struct EsticarContinuoTests {
    @Test("a F-ESTICAR-CONTINUO está no catálogo do motor: sintoma 4, buses vocal, bateria, harmonia, chops e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-ESTICAR-CONTINUO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-ESTICAR-CONTINUO", sintomas: [4], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }
}
