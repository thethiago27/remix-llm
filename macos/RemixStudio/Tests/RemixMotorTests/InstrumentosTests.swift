import Foundation
import RemixMotor
import Testing

// Tarefa 14.4: as entradas degeneradas de `tocar` (supersaw, pluck, piano e órgão).

@Suite("Instrumentos")
struct InstrumentosTests {
    @Test("sem notas ou com n <= 0 o resultado é silêncio de max(n, 0) amostras, e instrumento desconhecido é erro de entrada")
    func entradasDegeneradas() throws {
        let semNotas = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "piano", "notas": [], "n": 100}"#)
        #expect(semNotas.count == 2 && semNotas.allSatisfy { $0.count == 100 && $0.allSatisfy { $0 == 0 } })
        for n in [0, -5] {
            let vazio = try diagnosticarAudio("sintese_tocar", #"{"instrumento": "pluck", "notas": [60], "n": \#(n)}"#)
            #expect(vazio.count == 2 && vazio.allSatisfy(\.isEmpty), "n = \(n)")
        }
        // O instrumento só é procurado quando há o que tocar.
        #expect(try diagnosticarAudio("sintese_tocar", #"{"instrumento": "flauta", "notas": [], "n": 10}"#).count == 2)
        let erro = #expect(throws: ErroDeDiagnostico.self) {
            try diagnosticarAudio("sintese_tocar", #"{"instrumento": "flauta", "notas": [60], "n": 10}"#)
        }
        #expect(erro?.status == RM_ERRO_ENTRADA)
        #expect(erro?.mensagem.contains("'flauta'") == true)
        #expect(try diagnosticarAudio("sintese_slap", #"{"midi": 36, "n": 0}"#) == [[]])
        let impactoVazio = try diagnosticarAudio("sintese_impacto", #"{"n": -1}"#)
        #expect(impactoVazio.count == 2 && impactoVazio.allSatisfy(\.isEmpty))
    }
}
