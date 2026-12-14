import Foundation
import Testing
@testable import RemixCore

// Testes do campo `reverb` na raiz do plano (`F-REVERB-ESTUDIO`) e da extensão `bypass_below_hz` em `saturacao` (`F-SAT-NEURAL`).

@Suite("O campo reverb do formato 2, na raiz do plano (F-REVERB-ESTUDIO)")
struct ReverbDoPlanoTests {
    @Test("o catálogo do formato 2 tem reverb na raiz, honrado pela F-REVERB-ESTUDIO")
    func noCatalogo() throws {
        let campo = try #require(CampoDoFormato2.catalogo.first { $0.nome == "reverb" })
        #expect(campo.flag == "F-REVERB-ESTUDIO" && campo.nivel == .raiz)
        #expect(CampoDoFormato2.salasDeReverb == ["vocal_hall", "chamber", "room", "dense_room", "airy"])
    }
}
