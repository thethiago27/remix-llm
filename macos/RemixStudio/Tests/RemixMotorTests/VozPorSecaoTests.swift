import Foundation
import Testing
@testable import RemixCore

// Tarefa 34.8 (Componente 12, Requisitos 36.3 e 49.3): a F-VOZ-POR-SECAO dá à voz um ganho por seção, em Short-term contra a música da seção
// (`L-VOZ-POR-SECAO-ALVO-FUNK-LU` e `L-VOZ-POR-SECAO-ALVO-HOUSE-LU`), e abaixa a faixa de presença (1,6–4 kHz) das camadas novas em
// `L-VOZ-DESMASCARAR-DB` quando a voz está ativa. O sintoma é o 6 da triagem: um ganho só para a voz do remix inteiro (o bus vocal em −7,7 LUFS no
// build e −9,6 no drop de "Guess") e a voz só 2,8 a 4,3 dB acima do resto na presença. Que a flag sozinha não muda a bateria nem o baixo é a
// Propriedade 28.

private let flag: Set<FlagDoMotor.ID> = ["F-VOZ-POR-SECAO"]

@Suite("F-VOZ-POR-SECAO (tarefa 34.8)", .serialized)
struct VozPorSecaoTests {
    @Test("a F-VOZ-POR-SECAO está no catálogo do motor: sintoma 6, buses vocal, sintes, harmonia, chops, fx e master, fixa e com o campo volumes")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-VOZ-POR-SECAO" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-VOZ-POR-SECAO", sintomas: [6], busesAlterados: ["vocal", "sintes", "harmonia", "chops", "fx", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.filter { $0.flag == doMotor.id }.map(\.nome) == ["volumes"])
    }
}
