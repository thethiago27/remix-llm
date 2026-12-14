import Foundation
import Testing
@testable import RemixCore

// Tarefa 46.8c (design de 08/12/2026, seção 5.3, D23): a paleta 2 no núcleo, as listas de valores novos atrás da `F-PALETA-2`.

private let comAPaleta: Set<FlagDoMotor.ID> = [LimitesDoPlano.flagDaPaleta2]

@Suite("Paleta 2 no núcleo (46.8c)")
struct Paleta2NucleoTests {
    @Test("as listas: a paleta 2 no fim de cada enum do Swift, nas mesmas ordens das listas da validação; as listas de sempre não mudam")
    func listas() {
        #expect(Instrumento.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.instrumentosDaPaleta2)
        #expect(Kit.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.kitsDaPaleta2)
        #expect(TimbreDoBaixo.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.timbresDoBaixoDaPaleta2)
        #expect(Efeito.allCases.filter(\.daPaleta2).map(\.rawValue) == LimitesDoPlano.efeitosDaPaleta2)
        #expect(LimitesDoPlano.instrumentos == ["supersaw", "pluck", "piano", "orgao"] && LimitesDoPlano.timbresDoBaixo == ["sintetizado", "808", "slap"])
        #expect(LimitesDoPlano.kits == ["house", "funk"] && LimitesDoPlano.kitsDisponiveis(flags: []) == LimitesDoPlano.kits
               && LimitesDoPlano.kitsDisponiveis(flags: comAPaleta) == ["house", "funk", "rock"])
        #expect(LimitesDoPlano.efeitos.count == 9 && !LimitesDoPlano.efeitos.contains("downlifter"))
        #expect(LimitesDoPlano.instrumentos(flags: []) == LimitesDoPlano.instrumentos)
        #expect(LimitesDoPlano.instrumentos(flags: comAPaleta) == LimitesDoPlano.instrumentos + LimitesDoPlano.instrumentosDaPaleta2)
    }
}
