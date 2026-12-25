import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 46.8: a F-PALETA-2 libera a segunda paleta do motor. Os instrumentos e os efeitos sintetizados dela saíram em 24/12/2026; ficam o kit
// rock (só o perfil da mix) e os efeitos que tratam o áudio que já toca: a parada de fita, o eco no vocal e o gate rítmico.

@Suite("F-PALETA-2 (tarefa 46.8)", .serialized)
struct Paleta2Tests {
    @Test("a F-PALETA-2 está no catálogo do motor: sintoma 5, os buses onde os valores novos agem, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-PALETA-2" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-PALETA-2", sintomas: [5],
                                       busesAlterados: ["sintes", "baixo", "harmonia", "fx", "vocal", "bateria", "chops", "master"], estado: .padraoDoV2))
        #expect(Efeito.allCases.filter(\.daPaleta2).map(\.rawValue) == ["parada_de_fita", "eco_no_vocal", "gate_ritmico"])
        #expect(Efeito.paleta1.map(\.rawValue) == LimitesDoPlano.efeitos)
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }
}
