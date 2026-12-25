import Foundation
import Testing
@testable import RemixCore

// Tarefa 46.8c (design de 08/12/2026, seção 5.3, D23): a paleta 2 no núcleo, as listas de valores novos atrás da `F-PALETA-2`.

private let comAPaleta: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDaPaleta2]

@Suite("Paleta 2 no núcleo (46.8c)")
struct Paleta2NucleoTests {
    @Test("as listas: a paleta 2 no fim de cada enum do Swift, nas mesmas ordens das listas da validação; as listas de sempre não mudam")
    func listas() {
        #expect(Kit.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.kitsDaPaleta2)
        #expect(Efeito.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.efeitosDaPaleta2)
        #expect(LimitesDoPlano.kits == ["house", "funk"] && LimitesDoPlano.kitsDisponiveis(flags: []) == LimitesDoPlano.kits
               && LimitesDoPlano.kitsDisponiveis(flags: comAPaleta) == ["house", "funk", "rock"])
        #expect(LimitesDoPlano.efeitos == ["filtro_abrindo", "filtro_fechando", "pausa_antes_do_drop", "reverb_no_vocal"])
    }
}
