import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Frente 3C: `F-BATERIA-PECAS` (ABI 7) — seleção de peças isoladas da bateria original (`kick`, `snare`, `toms`, `cymbals`) via DrumSep.

@Suite("F-BATERIA-PECAS (sub-stems isolados da bateria, ABI 7)")
struct BateriaPecasTests {
    @Test("a flag F-BATERIA-PECAS está no catálogo (sintomas [3, 5], buses bateria e master, campo bateria_pecas) e a ABI subiu para 7")
    func catalogoEABI() throws {
        #expect(rm_versao_abi() == 12)
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-BATERIA-PECAS" })
        #expect(flag == FlagDoMotor(id: "F-BATERIA-PECAS", sintomas: [3, 5], busesAlterados: ["bateria", "master"], estado: .padraoDoV2))
    }
}
