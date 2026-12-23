import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 47.4 (design de 09/12/2026, Frente C1, decisões do usuário): a F-HARMONIA-VITERBI toca os acordes de meio compasso dos detalhes nas
// camadas de sinte com `seguir_original` (a segunda metade a partir do passo 8) e preenche com eles só as lacunas do baixo da análise. O tom
// do render não muda. Sem os detalhes, ou sem a harmonia deles, a flag é desligada com o aviso.

private let flag: Set<FlagDoMotor.ID> = ["F-HARMONIA-VITERBI"]

@Suite("F-HARMONIA-VITERBI no render, no MIDI e na inspeção (tarefa 47.4)", .serialized)
struct HarmoniaViterbiRenderTests {
    @Test("a flag está no catálogo: sintoma 2, o baixo, os sintes, o midi e o master, fixa, sem alteraAnalise e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-HARMONIA-VITERBI" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-HARMONIA-VITERBI", sintomas: [2], busesAlterados: ["baixo", "sintes", "midi", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }
}
