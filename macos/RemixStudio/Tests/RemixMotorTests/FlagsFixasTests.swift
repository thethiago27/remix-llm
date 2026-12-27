import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Decisão do usuário em 22/12/2026: as flags do motor são julgadas pela utilidade. Quatro saíram, substituídas por outras melhores: a
// F-GRADE-LOCAL e a F-SMART-TEMPO (a F-GRADE-NEURAL já tinha precedência sobre as duas), a F-ESTICAR-OPCOES (o motor R2 não ganhou nada) e a
// F-GRAVE-SAT-MULTIBANDA (a F-SAT-NEURAL satura o grave do funk com o sub limpo). As outras são fixas: o app liga todas em todo job. Em
// 24/12/2026 saíram mais quatro, com os instrumentos programados que elas mudavam: F-GRAVE-DUCK, F-GROOVE-SIMBOLICO, F-BAIXO-ROBUSTO e
// F-HARMONIA-VITERBI.

private let removidas: Set<FlagDoMotor.ID> = ["F-GRADE-LOCAL", "F-SMART-TEMPO", "F-ESTICAR-OPCOES", "F-GRAVE-SAT-MULTIBANDA",
                                               "F-GRAVE-DUCK", "F-GROOVE-SIMBOLICO", "F-BAIXO-ROBUSTO", "F-HARMONIA-VITERBI"]

private let fixasEsperadas: Set<FlagDoMotor.ID> = [
    "F-PALETA-2", "F-SONS-DO-CATALOGO", "F-BATERIA-PECAS",
    "F-GRADE-NEURAL", "F-CHOPS-PITCH-NEURAL", "F-TOM-CONFIANCA", "F-AFINACAO-REFERENCIA",
    "F-REVERB-ESTUDIO", "F-COMP-ESTUDIO", "F-MASTER-ESTUDIO", "F-MASTER-DINAMICO", "F-VOZ-ESTUDIO", "F-SAT-NEURAL",
    "F-SWING-VOCAL", "F-VOZ-POR-SECAO", "F-FX-SEM-SUB",
    "F-BREQUE-COM-CAUDA", "F-ESTICAR-CONTINUO", "F-CHOPS-LIMITE",
    "F-INSTRUMENTOS",  // fixa desde o primeiro dia, por decisão do usuário (26/12/2026)
]

/// O app não as liga nos jobs: a F-ESTICAR-NA-GRADE e a F-SAT-NEURAL-V3 ainda não passaram pelo A/B, e a F-VOZ-MICRO-QUANT deixou de ser fixa em
/// 25/12/2026, porque desfazia o fraseado do cantor.
private let experimentais: Set<FlagDoMotor.ID> = ["F-ESTICAR-NA-GRADE", "F-SAT-NEURAL-V3", "F-VOZ-MICRO-QUANT"]

@Suite("Flags fixas do motor (22/12/2026)")
struct FlagsFixasTests {
    @Test("o catálogo tem as 20 flags fixas no estado padrão do v2, as três experimentais e nenhuma das que saíram")
    func catalogo() throws {
        let catalogo = try MotorNativo.catalogoDeFlags()
        #expect(Set(catalogo.map(\.id)) == fixasEsperadas.union(experimentais))
        #expect(Set(catalogo.filter { $0.estado == .experimental }.map(\.id)) == experimentais)
        #expect(catalogo.allSatisfy { $0.estado != .aprovada })
        #expect(FlagDoMotor.fixas(catalogo: catalogo) == fixasEsperadas)
        #expect(Set(catalogo.map(\.id)).isDisjoint(with: removidas))
    }

    @Test("as fixas são só as do estado padrão do v2: uma experimental ou aprovada fica de fora")
    func soAsDoPadrao() {
        let catalogo = [
            FlagDoMotor(id: "F-A", sintomas: [1], busesAlterados: ["master"], estado: .experimental),
            FlagDoMotor(id: "F-B", sintomas: [2], busesAlterados: ["master"], estado: .aprovada),
            FlagDoMotor(id: "F-C", sintomas: [3], busesAlterados: ["master"], estado: .padraoDoV2),
        ]
        #expect(FlagDoMotor.fixas(catalogo: catalogo) == ["F-C"])
        #expect(FlagDoMotor.fixas(catalogo: []).isEmpty)
    }

    @Test("uma flag que saiu do catálogo é recusada pelo nome, com a mensagem do motor")
    func removidaERecusada() throws {
        let catalogo = try MotorNativo.catalogoDeFlags()
        for id in removidas {
            #expect(throws: ErroDoMotor.entrada("Flag desconhecida: \(id).")) { try FlagDoMotor.efetivas([id], catalogo: catalogo) }
        }
    }

    @Test("F-SAT-NEURAL no funk: sem o campo, satura também o baixo, com o sub limpo abaixo do L-GRAVE-SAT-CROSSOVER-HZ; fora do funk, o padrão de sempre")
    func saturacaoDoFunk() throws {
        let funk = try diagnosticar("ler_saturacao", #"{"plano": {}, "funk": true}"#)
        #expect(funk["buses"] as? [String] == ["bateria", "baixo", "master"])
        #expect((funk["bypass_below_hz"] as? NSNumber)?.doubleValue == 120)
        #expect(funk["perfil"] as? String == "fita")
        #expect((funk["drive"] as? NSNumber)?.doubleValue == 0.35)

        let house = try diagnosticar("ler_saturacao", #"{"plano": {}}"#)
        #expect(house["buses"] as? [String] == ["bateria", "master"])
        #expect((house["bypass_below_hz"] as? NSNumber)?.doubleValue == 0)
    }

    @Test("F-SAT-NEURAL no funk: os buses e o bypass_below_hz do plano mandam sobre o padrão")
    func planoMandaNoFunk() throws {
        let soBateria = try diagnosticar("ler_saturacao",
                                         #"{"plano": {"saturacao": {"buses": ["bateria"], "bypass_below_hz": 0}}, "funk": true}"#)
        #expect(soBateria["buses"] as? [String] == ["bateria"])
        #expect((soBateria["bypass_below_hz"] as? NSNumber)?.doubleValue == 0)

        let outroCorte = try diagnosticar("ler_saturacao", #"{"plano": {"saturacao": {"bypass_below_hz": 90}}, "funk": true}"#)
        #expect(outroCorte["buses"] as? [String] == ["bateria", "baixo", "master"])
        #expect((outroCorte["bypass_below_hz"] as? NSNumber)?.doubleValue == 90)
    }

    @Test("os limiares do motor que as flags removidas usavam continuam: o crossover vira o corte do sub da F-SAT-NEURAL e o contraste fica no lint")
    func limiaresQueFicam() throws {
        let limiares = try Limiares.doBundle()
        #expect(limiares.entrada("L-GRAVE-SAT-CROSSOVER-HZ")?.valor == 120)
        #expect(limiares.entrada("L-GRADE-LOCAL-CONTRASTE-MIN")?.valor == 2)
        #expect(limiares.entrada("L-ESTICAR-OPCOES-MOTOR-R2") == nil)
    }
}
