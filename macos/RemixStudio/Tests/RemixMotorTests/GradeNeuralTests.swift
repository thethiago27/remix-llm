import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.8 (design de 09/12/2026, Frente C2, decisão do usuário): a F-GRADE-NEURAL põe no render os inícios dos compassos do modelo de beat
// e downbeat, que o núcleo grava nos detalhes em `grade_neural`, sem mudar a contagem dos compassos. Ela tem precedência sobre a
// F-GRADE-LOCAL; sem o campo, com a confiança baixa ou com os inícios de outra análise, é desligada com o aviso, e a local vale se ligada.

private let flag: Set<FlagDoMotor.ID> = ["F-GRADE-NEURAL"]

@Suite("F-GRADE-NEURAL (tarefa 47.8)", .serialized)
struct GradeNeuralTests {
    @Test("a F-GRADE-NEURAL está no catálogo do motor: sintoma 1, altera a análise, os buses da grade da fonte e o master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GRADE-NEURAL" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-GRADE-NEURAL", sintomas: [1], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"],
                                       alteraAnalise: true))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }
}
