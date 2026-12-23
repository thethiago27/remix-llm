import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.5 (Componente 12, Requisitos 36.3 e 49.3): a F-CHOPS-LIMITE limita a transposição de cada chop a `L-CHOPS-LIMITE-SEMITONS` (em vez
// dos 12 semitons do pedalboard) e escolhe cada chop entre todas as sílabas da seção, a mais próxima do alvo, para afinar o mínimo. Os sintomas
// são o 4 e o 2 da triagem: chops afinados até ±12 semitons a partir de uma nota medida com erro soam artificiais. Buses `chops` e master. Que
// a flag sozinha não muda a bateria, o baixo, a harmonia, os sintes, a voz nem o fx é a Propriedade 28; aqui também
// se confere, porque é a prova de que a música dos ganhos do fx e da voz vem dos chops sem a flag.

private let flag: Set<FlagDoMotor.ID> = ["F-CHOPS-LIMITE"]

@Suite("F-CHOPS-LIMITE (tarefa 36.5)", .serialized)
struct ChopsLimiteTests {
    @Test("a F-CHOPS-LIMITE está no catálogo do motor: sintomas 4 e 2, buses chops e master, fixa e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-CHOPS-LIMITE" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-CHOPS-LIMITE", sintomas: [4, 2], busesAlterados: ["chops", "master"], estado: .padraoDoV2))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a transposição de cada chop: o teto limita o ajuste, e entre mais sílabas o chop escolhe a mais próxima e afina menos")
    func transposicaoDeCadaChop() throws {
        // uma sílaba só em 60; alvos a +12, -12 e +6 dela. Com o teto 12, o ajuste vai ao alvo; com 7, para no teto.
        let doze = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72, 48, 66], "limite": 12}"#)
        #expect(valores(doze, "ajustes") == [12, -12, 6], "\(valores(doze, "ajustes"))")
        let sete = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72, 48, 66], "limite": 7}"#)
        #expect(valores(sete, "ajustes") == [7, -7, 6], "\(valores(sete, "ajustes"))")
        // com uma sílaba só, o alvo 72 pede +12; com uma sílaba em 70 também disponível, o chop escolhe a mais próxima e afina só +2
        let uma = try diagnosticar(#"chops_limite"#, #"{"silabas": [60], "alvos": [72], "limite": 12}"#)
        #expect(valores(uma, "escolhidas") == [60] && valores(uma, "ajustes") == [12])
        let duas = try diagnosticar(#"chops_limite"#, #"{"silabas": [60, 70], "alvos": [72], "limite": 12}"#)
        #expect(valores(duas, "escolhidas") == [70] && valores(duas, "ajustes") == [2], "\(valores(duas, "escolhidas")) \(valores(duas, "ajustes"))")
    }
}
