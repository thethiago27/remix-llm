import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Testes do Smart Tempo (`F-SMART-TEMPO` / `smart_tempo_pos_processar`) e `KeyAccumulator` multi-janela (35 classes enarmônicas).

@Suite("Smart Tempo (F-SMART-TEMPO) e KeyAccumulator (35 classes)", .serialized)
struct SmartTempoEKeyTests {
    @Test("a flag F-SMART-TEMPO está no catálogo com alteraAnalise = true e pré-requisito de detalhes.smart_tempo")
    func catalogo() throws {
        let flag = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-SMART-TEMPO" })
        #expect(flag.sintomas == [1])
        #expect(flag.alteraAnalise)
        #expect(flag.busesAlterados.contains("master") && flag.busesAlterados.contains("vocal"))
    }

    @Test("KeyAccumulator multi-janela agrega janelas deslizantes, calcula estabilidade e devolve grafia enarmônica das 35 classes")
    func keyAccumulator35Classes() throws {
        // 1200 quadros em Mib maior (pitch classes: Eb=3, G=7, Bb=10, mais escala Eb maior: 3,5,7,8,10,0,2)
        var quadro = Array(repeating: 0.05, count: 12)
        for p in [3, 5, 7, 8, 10, 0, 2] { quadro[p] = 0.5 }
        quadro[3] = 1.0; quadro[7] = 0.9; quadro[10] = 0.9
        let croma = Array(repeating: quadro, count: 1200)
        let r = try diagnosticar("key_accumulator", #"{"croma": \#(croma), "janela": 400, "hop": 200}"#)
        #expect((r["janelas_acumuladas"] as? Int ?? 0) >= 4)
        #expect(((r["estabilidade"] as? NSNumber)?.doubleValue ?? 0) > 0.9)
        #expect((r["tom_enarmonico"] as? String) == "Eb", "esperado grafia enarmônica Eb, veio \(String(describing: r["tom_enarmonico"]))")
        #expect((r["indice_classe_35"] as? Int) == 6)
        let candidatos = (r["candidatos_ranqueados"] as? [[String: Any]]) ?? []
        #expect(candidatos.count == 5)

        // Silêncio -> classe 0 ("No Key")
        let silencio = Array(repeating: Array(repeating: 0.0, count: 12), count: 100)
        let rSil = try diagnosticar("key_accumulator", #"{"croma": \#(silencio)}"#)
        #expect((rSil["tom_enarmonico"] as? String) == "No Key" && (rSil["indice_classe_35"] as? Int) == 0)
    }
}
