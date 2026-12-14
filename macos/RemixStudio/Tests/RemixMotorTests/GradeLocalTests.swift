import Foundation
import RemixMotor
import Testing
@testable import RemixCore

// Tarefa 36.9 (Componente 12, Requisitos 36.6, 49.3 e 49.4): a F-GRADE-LOCAL põe a fase da grade da análise por bloco de 8 compassos, a partir
// dos detalhes: num bloco travado (contraste de pelo menos `L-GRADE-LOCAL-CONTRASTE-MIN`), o atraso medido; onde a trava cai, o da reta dos
// atrasos dos blocos travados. O sintoma é o 1 da triagem (vocal fora do tempo): a grade deriva cerca de 18 ms em "Hot & Sexy" e perde a trava
// nos compassos 80–97, onde está S6, a fonte do drop_3. `alteraAnalise` é verdadeiro, então a flag fica fora da Propriedade 28; sem os
// detalhes, ela é desligada com o aviso.

private let flag: Set<FlagDoMotor.ID> = ["F-GRADE-LOCAL"]

/// A primitiva `grade_local`: a análise e os detalhes entram, e saem os inícios dos compassos refinados e a fase de cada bloco.
private func gradeLocal(_ analise: Analise, _ detalhes: DetalhesDaAnalise) throws -> (inicios: [Double], fases: [[String: Any]]) {
    let parametros = EscritorJSON.escrever(.objeto(ObjetoJSON([("analise", analise.paraDict()), ("detalhes", .objeto(detalhes.objeto))])), indentacao: nil)
    let saida = try diagnosticar("grade_local", parametros)
    return (valores(saida, "inicios_compasso"), try #require(saida["fases"] as? [[String: Any]]))
}

/// Uma análise de `n` compassos de 2 s que começa em 0,5 s.
private func analise(compassos n: Int) throws -> Analise {
    try Analise(json: [
        "bpm": 120.0, "tonalidade": ["tonica": 0, "modo": "maior"], "inicios_compasso": .lista((0...n).map { .real(0.5 + Double($0) * 2) }),
        "secoes": [["id": "S1", "rotulo": "a", "compasso_inicio": 0, "compassos": .inteiro(Int64(n)), "energia": 0.5, "vocal": 0.5]],
        "duracao": .real(1 + Double(n) * 2), "notas_baixo": .lista((0..<n).map { _ in 0 }), "acordes": .lista((0..<n).map { _ in .lista([0, "maior"]) }),
    ])
}

@Suite("F-GRADE-LOCAL (tarefa 36.9)", .serialized)
struct GradeLocalTests {
    @Test("a F-GRADE-LOCAL está no catálogo do motor: sintoma 1, altera a análise, buses da grade da fonte e master, experimental e sem campo do plano")
    func catalogo() throws {
        let doMotor = try #require(try MotorNativo.catalogoDeFlags().first { $0.id == "F-GRADE-LOCAL" }, "a flag não está no catálogo")
        #expect(doMotor == FlagDoMotor(id: "F-GRADE-LOCAL", sintomas: [1], busesAlterados: ["vocal", "bateria", "harmonia", "chops", "sintes", "fx", "master"],
                                       alteraAnalise: true))
        #expect(CampoDoFormato2.catalogo.allSatisfy { $0.flag != doMotor.id })
    }

    @Test("a fase por bloco: o bloco travado anda o atraso medido, o bloco sem trava anda o da reta dos travados (não o medido nele), e cada início de compasso anda a fase do bloco dele")
    func fasePorBloco() throws {
        let a = try analise(compassos: 24)
        var d = DetalhesDeTeste()
        d.bloco = { primeiro in primeiro == 0 ? (8.0, -6.0) : (primeiro == 8 ? (1.2, 30.0) : (6.0, 4.0)) }
        let (inicios, fases) = try gradeLocal(a, try d.detalhes(para: a))
        // a reta pelos blocos travados: (3,5; -6) e (19,5; 4), 0,625 ms por compasso; no meio do bloco sem trava (11,5), -1 ms
        let esperadas: [(Double, String)] = [(-6, "medida"), (-1, "reta"), (4, "medida")]
        #expect(fases.count == 3)
        for (fase, (atraso, origem)) in zip(fases, esperadas) {
            #expect(abs(numero(fase["atraso_ms"] as Any) - atraso) < 1e-9 && fase["origem"] as? String == origem, "\(fase)")
        }
        #expect(inicios.count == 25)
        for k in 0...24 {
            let fase = esperadas[min(k, 23) / 8].0
            #expect(abs(inicios[k] - (a.iniciosCompasso[k] + fase / 1000)) < 1e-12, "compasso \(k): \(inicios[k])")
        }
    }

    @Test("sem bloco travado a grade fica, com um só travado todos andam o atraso dele, e blocos que não cobrem a análise são erro de entrada")
    func casosDeBorda() throws {
        let a = try analise(compassos: 16)
        var semTrava = DetalhesDeTeste()
        semTrava.bloco = { _ in (1.1, 25.0) }
        let (inicios, fases) = try gradeLocal(a, try semTrava.detalhes(para: a))
        #expect(inicios == a.iniciosCompasso && fases.allSatisfy { $0["origem"] as? String == "sem trava" }, "\(fases)")
        var umTravado = DetalhesDeTeste()
        umTravado.bloco = { primeiro in primeiro == 0 ? (1.1, 25.0) : (5.0, 7.0) }
        let (todos, _) = try gradeLocal(a, try umTravado.detalhes(para: a))
        #expect(zip(todos, a.iniciosCompasso).allSatisfy { abs($0 - $1 - 0.007) < 1e-12 }, "\(todos)")
        let outra = try analise(compassos: 24)
        #expect(throws: ErroDeDiagnostico.self) { _ = try gradeLocal(outra, try umTravado.detalhes(para: a)) }
    }
}

